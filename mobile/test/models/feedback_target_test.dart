import 'package:flutter_test/flutter_test.dart';
import 'package:orthocare_ai/models/chat_message.dart';

final _t0 = DateTime(2026, 10, 12, 10);
var _n = 0;

ChatMessage patient(String text) =>
    ChatMessage(id: 'p${_n++}', sender: MessageSender.patient, text: text, createdAt: _t0);

ChatMessage answer(String text, {bool needsHuman = false, bool? helpful, String? reason = 'answered'}) => ChatMessage(
      id: 'a${_n++}',
      sender: MessageSender.assistant,
      text: text,
      createdAt: _t0,
      needsHumanFollowUp: needsHuman,
      helpful: helpful,
      reason: reason,
    );

ChatMessage greeting() => answer("Hi! I'm Dr. Shekhar Srivastav's Assistant.", reason: 'greeting');

ChatMessage followUp(String q) => answer(q, reason: 'awaiting_patient_reply: asked_surgery');

void main() {
  test('no feedback in an empty conversation', () {
    expect(feedbackTargetMessageId([]), isNull);
  });

  test('feedback on the very first reply', () {
    final first = answer('Keep the leg elevated.');
    expect(feedbackTargetMessageId([patient('My knee is swollen'), first]), first.id);
  });

  test('feedback on every kind of reply - greeting, question back, answer, needs-doctor', () {
    for (final reply in [
      greeting(),
      followUp('Which surgery did you have?'),
      answer('Ankle pumps help with swelling.'),
      answer('Go to the ER now.', needsHuman: true),
    ]) {
      expect(feedbackTargetMessageId([patient('q'), reply]), reply.id);
    }
  });

  test('only the latest reply carries it - earlier replies lose it', () {
    final a1 = greeting();
    final a2 = followUp('Which surgery did you have?');
    final a3 = answer('Mild swelling is normal after TKR.');
    final convo = [patient('Hi'), a1, patient('Leg swelling'), a2, patient('Knee replacement'), a3];

    expect(feedbackTargetMessageId(convo), a3.id);
    expect(feedbackTargetMessageId(convo.sublist(0, 4)), a2.id);
    expect(feedbackTargetMessageId(convo.sublist(0, 2)), a1.id);
  });

  test('once answered, the prompt goes away', () {
    expect(feedbackTargetMessageId([patient('q'), answer('a', helpful: true)]), isNull);
    expect(feedbackTargetMessageId([patient('q'), answer('a', needsHuman: true, helpful: false)]), isNull);
  });

  test('once the patient sends a new message, the previous prompt goes away', () {
    final convo = [patient('Hi'), greeting(), patient('another question')];
    expect(feedbackTargetMessageId(convo), isNull);
  });

  test('a system message is not a reply', () {
    final system = ChatMessage(id: 's', sender: MessageSender.system, text: 'Session resumed', createdAt: _t0);
    expect(feedbackTargetMessageId([patient('q'), answer('a'), system]), isNull);
  });
}
