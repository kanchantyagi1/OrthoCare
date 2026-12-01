import { HttpException, HttpStatus, Injectable, Logger, NotFoundException } from '@nestjs/common';
import { InjectRepository } from '@nestjs/typeorm';
import { Repository } from 'typeorm';
import { ConfigService } from '@nestjs/config';
import { ChatSession } from './entities/chat-session.entity';
import { ChatMessage } from './entities/chat-message.entity';
import { KnowledgeService } from '../knowledge/knowledge.service';
import { AiProviderService } from '../ai/ai-provider.service';
import { RedFlagRulesService } from '../red-flag-rules/red-flag-rules.service';
import { EscalationsService } from '../escalations/escalations.service';
import { PatientsService } from '../patients/patients.service';
import { AuditService } from '../audit/audit.service';
import { AuditEvent } from '../../common/enums/audit-event.enum';
import { AiConfidence, EscalationPriority } from '../../common/enums/escalation.enum';
import { SAFE_ESCALATION_MESSAGE } from '../ai/system-prompt';
import { toChatSessionListItem } from './chat.mapper';
import { greetingReply } from './greeting';
import { RetrievedChunk, StructuredAiAnswer } from '../ai/interfaces/ai-response.interface';
import { DEFAULT_CLINIC_TIMEZONE, clinicStartOfDay } from '../../common/util/clinic-time';

const PRIORITY_RANK: Record<EscalationPriority, number> = {
  [EscalationPriority.NORMAL]: 0,
  [EscalationPriority.HIGH]: 1,
  [EscalationPriority.URGENT]: 2,
};

@Injectable()
export class ChatService {
  private readonly logger = new Logger(ChatService.name);

  constructor(
    @InjectRepository(ChatSession) private readonly sessionRepo: Repository<ChatSession>,
    @InjectRepository(ChatMessage) private readonly messageRepo: Repository<ChatMessage>,
    private readonly knowledge: KnowledgeService,
    private readonly ai: AiProviderService,
    private readonly redFlags: RedFlagRulesService,
    private readonly escalations: EscalationsService,
    private readonly patients: PatientsService,
    private readonly audit: AuditService,
    private readonly config: ConfigService,
  ) {}

  async createSession(patientId: string) {
    return this.sessionRepo.save(this.sessionRepo.create({ patientId, status: 'OPEN' }));
  }

  /**
   * Resolves a session id to its session. This is the only credential an
   * account-less patient has, so every public endpoint goes through here and then
   * works strictly from the returned session's patientId - never from anything the
   * caller supplied.
   */
  async getSessionOrThrowById(sessionId: string) {
    const session = await this.sessionRepo.findOne({ where: { id: sessionId } });
    if (!session) throw new NotFoundException('Chat session not found');
    return session;
  }

  /** Messages of one session, oldest first - what the chat screen replays on open. */
  async messagesForSession(sessionId: string) {
    await this.getSessionOrThrowById(sessionId);
    return this.messageRepo.find({ where: { sessionId }, order: { createdAt: 'ASC' } });
  }

  async history(patientId: string) {
    const sessions = await this.sessionRepo.find({
      where: { patientId },
      order: { createdAt: 'DESC' },
    });

    const items = await Promise.all(
      sessions.map(async (session) => {
        const lastMessage = await this.messageRepo.findOne({
          where: { sessionId: session.id },
          order: { createdAt: 'DESC' },
        });
        return lastMessage ? toChatSessionListItem(session, lastMessage) : null;
      }),
    );
    // A session is created as soon as the patient enters their phone number, so
    // one that never got a message is just a login, not a conversation.
    return items.filter((item) => item !== null);
  }

  /**
   * Rejects a patient who has already burned the day's message allowance. Lives
   * outside sendMessage() so it is an explicit controller-level admission check on
   * the public endpoint, rather than something buried in the answer pipeline.
   */
  async assertDailyQuotaRemaining(patientId: string) {
    const cap = this.config.get<number>('patientLimits.dailyMessageCap', 40);
    // The cap resets at the clinic's midnight, not the server's - otherwise an
    // IST clinic's allowance would roll over at 05:30 local.
    const startOfDay = clinicStartOfDay(
      this.config.get<string>('clinic.timeZone') || DEFAULT_CLINIC_TIMEZONE,
    );

    const used = await this.messageRepo
      .createQueryBuilder('m')
      .innerJoin(ChatSession, 's', 's.id = m.session_id')
      .where('s.patient_id = :patientId', { patientId })
      .andWhere('m.role = :role', { role: 'patient' })
      .andWhere('m.created_at >= :startOfDay', { startOfDay })
      .getCount();

    if (used >= cap) {
      throw new HttpException(
        'You have reached the daily limit for questions. Please contact the clinic directly if you need help today.',
        HttpStatus.TOO_MANY_REQUESTS,
      );
    }
  }

  private async getSessionOrThrow(sessionId: string, patientId: string) {
    const session = await this.sessionRepo.findOne({ where: { id: sessionId, patientId } });
    if (!session) throw new NotFoundException('Chat session not found');
    return session;
  }

  async sendMessage(patientId: string, sessionId: string, messageText: string) {
    const session = await this.getSessionOrThrow(sessionId, patientId);

    // Idempotency guard (section 58): same patient re-submitting the identical text within
    // a few seconds returns the already-computed answer instead of double-processing.
    const recentDuplicate = await this.messageRepo.findOne({
      where: { sessionId, role: 'patient', message: messageText },
      order: { createdAt: 'DESC' },
    });
    if (recentDuplicate && Date.now() - recentDuplicate.createdAt.getTime() < 5000) {
      const existingAnswer = await this.messageRepo.findOne({
        where: { sessionId, role: 'assistant' },
        order: { createdAt: 'DESC' },
      });
      if (existingAnswer) return { patientMessage: recentDuplicate, assistantMessage: existingAnswer, duplicate: true };
    }

    const patient = await this.patients.findOne(patientId);

    const patientMessage = await this.messageRepo.save(
      this.messageRepo.create({ sessionId, role: 'patient', message: messageText }),
    );

    // A bare greeting ("Hi", "Namaste") has nothing to look up: answering it here
    // skips retrieval and the model, which would otherwise find no approved
    // context and escalate a "Hi" to the clinic team. Anything more than a
    // greeting still takes the full pipeline below.
    const greeting = greetingReply(messageText);
    let retrievedChunks: RetrievedChunk[] = [];
    let redFlagPriority: EscalationPriority | null = null;
    let aiAnswer: StructuredAiAnswer;

    if (greeting) {
      aiAnswer = greeting;
    } else {
      // Newest first; the patient message just saved is passed separately as the
      // question, so it is left out here rather than sent to the model twice.
      const history = (
        await this.messageRepo.find({
          where: { sessionId },
          order: { createdAt: 'DESC' },
          take: 13,
        })
      ).filter((m) => m.id !== patientMessage.id);

      // Triage is multi-turn: a reply like "No" or "only slight swelling" retrieves
      // nothing on its own and would be escalated for lack of context. Searching
      // with the patient's last few turns keeps it anchored to the surgery and the
      // symptom being discussed.
      const recentPatientTurns = history
        .filter((m) => m.role === 'patient')
        .slice(0, 2)
        .reverse()
        .map((m) => m.message);
      const retrievalQuery = [...recentPatientTurns, messageText].join('\n');

      const queryEmbedding = await this.ai.embed(retrievalQuery);
      retrievedChunks = await this.knowledge.retrieveRelevantChunks({
        queryEmbedding,
        topK: this.config.get<number>('rag.topK', 5),
        similarityThreshold: this.config.get<number>('rag.similarityThreshold', 0.72),
        surgeryType: patient?.surgeryType,
      });

      redFlagPriority = await this.redFlags.matchPriority(messageText);

      aiAnswer = await this.ai.answerQuestion({
        question: messageText,
        retrievedChunks,
        conversationHistory: history
          .reverse()
          .map((m) => ({ role: m.role, message: m.message })),
        surgeryType: patient?.surgeryType,
      });
    }

    const supported = aiAnswer.confidence === AiConfidence.SUPPORTED;
    let finalPriority = aiAnswer.priority;
    // An unsupported answer is replaced below with a message suggesting the patient
    // raise it with a doctor, so it is always flagged as needing a human.
    let needsHuman = aiAnswer.needsHuman || !supported;
    // The app hides "Was this helpful? / talk to a doctor" under a question back to
    // the patient - tapping it there only created needless escalations.
    let reason =
      aiAnswer.awaitingReply && supported && !aiAnswer.needsHuman
        ? `awaiting_patient_reply: ${aiAnswer.reason}`.trim()
        : aiAnswer.reason;

    if (redFlagPriority && PRIORITY_RANK[redFlagPriority] > PRIORITY_RANK[finalPriority]) {
      finalPriority = redFlagPriority;
      needsHuman = true;
      reason = `${reason} | red_flag_rule_matched`.trim();
    }

    const assistantMessage = await this.messageRepo.save(
      this.messageRepo.create({
        sessionId,
        role: 'assistant',
        message: supported ? aiAnswer.answer : SAFE_ESCALATION_MESSAGE,
        confidence: aiAnswer.confidence,
        needsHuman,
        priority: finalPriority,
        reason,
        sourceChunkIds: aiAnswer.sourceChunkIds,
        similarityScores: retrievedChunks.map((c) => c.similarity),
        model: greeting
          ? 'greeting'
          : this.config.get<boolean>('openai.mockMode')
            ? 'mock'
            : this.config.get<string>('openai.model'),
      }),
    );

    session.lastMessageAt = new Date();
    await this.sessionRepo.save(session);

    await this.audit.record(AuditEvent.AI_RESPONSE, undefined, {
      sessionId,
      messageId: assistantMessage.id,
      confidence: assistantMessage.confidence,
      needsHuman,
      priority: finalPriority,
    });

    // No escalation is created here, even when needsHuman is true: the patient
    // decides whether to raise the concern with a doctor, using the "Raise with
    // doctor" button at the end of the chat (POST /escalations). needsHuman and
    // priority stay on the message so the app can recommend raising it, and the
    // escalation picks up that priority when the patient does.
    return { patientMessage, assistantMessage, duplicate: false };
  }

  /**
   * Public-endpoint wrapper: refuses to rate a message that does not belong to the
   * caller's own conversation, so a leaked/guessed message id cannot be used to
   * poke at someone else's chat.
   */
  async submitFeedbackForSession(
    patientId: string,
    sessionId: string,
    messageId: string,
    helpful: boolean,
  ) {
    const message = await this.messageRepo.findOne({ where: { id: messageId } });
    if (!message || message.sessionId !== sessionId) {
      throw new NotFoundException('Message not found');
    }
    return this.submitFeedback(patientId, messageId, helpful);
  }

  /**
   * "Was this helpful?" - a "No" always creates/confirms a human escalation, even if
   * the AI was confident. Not used by the current app, which raises concerns via
   * POST /escalations; a "No" is an explicit patient request, so it still escalates.
   */
  async submitFeedback(patientId: string, messageId: string, helpful: boolean) {
    const message = await this.messageRepo.findOne({ where: { id: messageId } });
    if (!message) throw new NotFoundException('Message not found');

    message.helpful = helpful;
    await this.messageRepo.save(message);

    // raiseFromChat keeps one open case per conversation, so this never duplicates
    // a concern the patient already raised with "Raise with doctor".
    if (!helpful) {
      const patientMsg = await this.messageRepo.findOne({
        where: { sessionId: message.sessionId, role: 'patient' },
        order: { createdAt: 'DESC' },
      });
      await this.escalations.raiseFromChat({
        patientId,
        chatSessionId: message.sessionId,
        chatMessageId: message.id,
        question: patientMsg?.message || '(unknown question)',
        aiResponse: message.message,
        reason: 'Patient marked the AI answer as not helpful',
      });
    }

    return message;
  }
}
