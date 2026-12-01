import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/chat_message.dart';
import '../../models/escalation.dart';
import '../auth/auth_controller.dart';
import 'patient_session_controller.dart';

// Patient requests carry the chat session id explicitly: patients are
// account-less, so there is no JWT to identify them by.
final chatHistoryProvider = FutureProvider.autoDispose<List<ChatSession>>((ref) async {
  final api = ref.watch(apiClientProvider);
  final sessionId = ref.watch(patientSessionProvider).sessionId;
  if (sessionId == null) return [];
  final data = await api.get('/chat/history', query: {'sessionId': sessionId});
  final items = data['items'] as List<dynamic>? ?? (data['data'] as List<dynamic>? ?? []);
  // Entering a phone number creates a session; one with no messages is a login,
  // not a conversation. (The server leaves these out too - this covers older servers.)
  return items
      .map((e) => ChatSession.fromJson(e as Map<String, dynamic>))
      .where((s) => (s.lastMessagePreview ?? '').isNotEmpty)
      .toList();
});

final patientEscalationsProvider = FutureProvider.autoDispose<List<Escalation>>((ref) async {
  final api = ref.watch(apiClientProvider);
  final sessionId = ref.watch(patientSessionProvider).sessionId;
  if (sessionId == null) return [];
  final data = await api.get('/escalations', query: {'sessionId': sessionId});
  final items = data['items'] as List<dynamic>? ?? (data['data'] as List<dynamic>? ?? []);
  return items.map((e) => Escalation.fromJson(e as Map<String, dynamic>)).toList();
});

class ChatState {
  final String? sessionId;
  final List<ChatMessage> messages;
  final bool sending;
  final String? error;

  /// A "Raise with doctor" request is in flight.
  final bool raising;

  /// How many messages the conversation had when the patient last raised it with
  /// a doctor (null = not raised in this chat). Messages before this index are
  /// covered by that request; anything newer can be raised again.
  final int? raisedUpTo;

  const ChatState({
    this.sessionId,
    this.messages = const [],
    this.sending = false,
    this.error,
    this.raising = false,
    this.raisedUpTo,
  });

  ChatState copyWith({
    String? sessionId,
    List<ChatMessage>? messages,
    bool? sending,
    String? error,
    bool? raising,
    int? raisedUpTo,
  }) =>
      ChatState(
        sessionId: sessionId ?? this.sessionId,
        messages: messages ?? this.messages,
        sending: sending ?? this.sending,
        error: error,
        raising: raising ?? this.raising,
        raisedUpTo: raisedUpTo ?? this.raisedUpTo,
      );

  /// Everything said so far has already been raised with a doctor.
  bool get fullyRaised => raisedUpTo != null && raisedUpTo! >= messages.length;

  /// "Raise with doctor" is shown once the assistant has replied at least once
  /// and there is something not yet raised...
  bool get showRaise => !fullyRaised && messages.any((m) => m.sender == MessageSender.assistant);

  /// ...and can be tapped when no reply or earlier request is in flight.
  bool get canRaise => showRaise && !sending && !raising;

  /// The latest assistant reply asks for a doctor's review (red/yellow flag, or a
  /// question the assistant could not answer) and has not been raised yet.
  bool get doctorRecommended {
    if (!showRaise) return false;
    for (var i = messages.length - 1; i >= (raisedUpTo ?? 0); i--) {
      if (messages[i].sender == MessageSender.assistant) return messages[i].needsHumanFollowUp;
    }
    return false;
  }
}

final chatControllerProvider = StateNotifierProvider.autoDispose<ChatController, ChatState>((ref) {
  return ChatController(ref);
});

class ChatController extends StateNotifier<ChatState> {
  final Ref _ref;
  ChatController(this._ref) : super(const ChatState());

  /// `/chat/history` lists *sessions*; the messages of one thread come from
  /// `/chat/messages`. Pointing this at history parsed session rows as messages.
  Future<void> loadSession(String sessionId) async {
    final api = _ref.read(apiClientProvider);
    final data = await api.get('/chat/messages', query: {'sessionId': sessionId});
    final items = data['items'] as List<dynamic>? ?? (data['messages'] as List<dynamic>? ?? []);
    state = state.copyWith(
      sessionId: sessionId,
      messages: items.map((e) => ChatMessage.fromJson(e as Map<String, dynamic>)).toList(),
    );
  }

  /// The patient's session is created when they enter their phone number
  /// (see PatientSessionController) - there is nothing to create here, we just
  /// adopt it. Chat is unreachable without one, enforced by the router.
  Future<void> _ensureSession() async {
    if (state.sessionId != null) return;
    final sessionId = _ref.read(patientSessionProvider).sessionId;
    if (sessionId == null) {
      throw Exception('No patient session - enter a phone number to start chatting');
    }
    state = state.copyWith(sessionId: sessionId);
  }

  Future<void> sendMessage(String text) async {
    if (text.trim().isEmpty) return;
    state = state.copyWith(sending: true, error: null);
    final optimisticUserMessage = ChatMessage(
      id: 'local-${DateTime.now().microsecondsSinceEpoch}',
      sender: MessageSender.patient,
      text: text.trim(),
      createdAt: DateTime.now(),
    );
    state = state.copyWith(messages: [...state.messages, optimisticUserMessage]);

    try {
      await _ensureSession();
      final api = _ref.read(apiClientProvider);
      final response = await api.post('/chat/message', data: {
        'sessionId': state.sessionId,
        'message': text.trim(),
      });
      // The reply is `{patientMessage, assistantMessage, duplicate}` - reading
      // the envelope for an `answer` key yielded a blank assistant bubble.
      final assistant = response['assistantMessage'] as Map<String, dynamic>?;
      final assistantReply = assistant != null
          ? ChatMessage.fromJson(assistant)
          : ChatMessage(
              id: 'ai-${DateTime.now().microsecondsSinceEpoch}',
              sender: MessageSender.assistant,
              text: response['answer'] as String? ?? '',
              createdAt: DateTime.now(),
              needsHumanFollowUp: response['needsHuman'] as bool? ?? false,
            );
      // A quick re-send of the same text makes the backend return the reply it
      // already gave (`duplicate: true`) rather than a new one. Appending it
      // again showed the same answer twice and counted it as two responses.
      final alreadyShown = state.messages.any((m) => m.id == assistantReply.id);
      state = state.copyWith(
        messages: alreadyShown ? state.messages : [...state.messages, assistantReply],
        sending: false,
      );
    } catch (e) {
      state = state.copyWith(sending: false, error: e.toString());
    }
  }

  void setHelpful(String messageId, bool helpful) {
    state = state.copyWith(
      messages: state.messages.map((m) => m.id == messageId ? m.copyWith(helpful: helpful) : m).toList(),
    );
  }

  /// The patient tapped "Raise with doctor" (or "No, talk to a doctor"). Nothing
  /// is escalated automatically any more - this is the only way a concern from
  /// the chat reaches a doctor.
  ///
  /// Sends what has not been raised yet: the patient's recent turns as the
  /// question, and the latest assistant reply. The server takes the priority from
  /// that stored reply and keeps one open request per conversation, so raising
  /// again adds to it rather than filing a duplicate.
  Future<void> raiseWithDoctor({String reason = 'patient_raised'}) async {
    if (state.raising || state.fullyRaised) return;
    final messages = state.messages;
    if (!messages.any((m) => m.sender == MessageSender.assistant)) return;
    final from = state.raisedUpTo ?? 0;
    final pending = messages.sublist(from > messages.length ? messages.length : from);

    final patientTurns = pending
        .where((m) => m.sender == MessageSender.patient)
        .map((m) => m.text.trim())
        .where((t) => t.isNotEmpty)
        .toList();
    final question = patientTurns.length > 3 ? patientTurns.sublist(patientTurns.length - 3) : patientTurns;
    final lastReply = pending.lastWhere(
      (m) => m.sender == MessageSender.assistant,
      orElse: () => messages.lastWhere((m) => m.sender == MessageSender.assistant),
    );

    state = state.copyWith(raising: true, error: null);
    try {
      await _ensureSession();
      final api = _ref.read(apiClientProvider);
      await api.post('/escalations', data: {
        // The session identifies the (account-less) patient and carries the phone
        // number the doctor will call back on.
        'sessionId': state.sessionId,
        // Locally-created ids (optimistic messages) are not server ids.
        if (!lastReply.id.startsWith('local-') && !lastReply.id.startsWith('ai-')) 'chatMessageId': lastReply.id,
        'question': question.isEmpty ? 'Patient asked to speak to a doctor' : question.join('\n'),
        'aiResponse': lastReply.text,
        'reason': reason,
      });
      state = state.copyWith(raising: false, raisedUpTo: messages.length);
      _ref.invalidate(patientEscalationsProvider);
    } catch (e) {
      state = state.copyWith(raising: false);
      rethrow;
    }
  }
}
