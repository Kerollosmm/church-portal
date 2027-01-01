import 'package:church_portal/domain/assistant_conversation.dart';
import 'package:church_portal/domain/assistant_quota.dart';
import 'package:church_portal/domain/assistant_settings.dart';
import 'package:flutter_test/flutter_test.dart';

class _EchoModel implements AssistantModel {
  final List<String> prompts = [];

  @override
  Future<void> warmUp() async {}

  @override
  Future<void> refreshToken() async {}

  @override
  Future<String?> generate({
    required String model,
    required String instruction,
    required List<AssistantTurn> history,
    required String prompt,
  }) async {
    prompts.add(prompt);
    return 'ok';
  }
}

AssistantConversation _makeConversation(_EchoModel model) {
  final conversation = AssistantConversation(model, defaultModel: 'd');
  conversation.limiter.usage = MemoryUsageStore();
  return conversation;
}

final _t0 = DateTime(2026, 11, 3, 12);
final _limit50 = AssistantSettings.fromMap({'maxChars': 50, 'perMinute': 10, 'perDay': 10});
final _limit500 = AssistantSettings.fromMap({'maxChars': 500, 'perMinute': 10, 'perDay': 10});
const _cairoStamp = '[Current Cairo time: 2026-11-04 12:00 (Wednesday)]';

void main() {
  group('AssistantConversation.precheck grapheme cluster counting', () {
    test('accepts vocalized Arabic with tashkeel within maxChars graphemes even when UTF-16 length exceeds maxChars',
        () async {
      final model = _EchoModel();
      final conversation = _makeConversation(model);
      // Each "بَ" (beh + fatha) is 1 grapheme cluster but 2 UTF-16 code units.
      final vocalized48 = 'بَ' * 48; // 48 graphemes, 96 UTF-16 code units
      final vocalized50 = 'بَ' * 50; // 50 graphemes, 100 UTF-16 code units
      final vocalized51 = 'بَ' * 51; // 51 graphemes, 102 UTF-16 code units

      expect(vocalized48.length, greaterThan(_limit50.maxChars));
      expect(conversation.precheck(vocalized48, _limit50, _t0), isNull);
      expect(conversation.precheck(vocalized50, _limit50, _t0), isNull);
      expect(conversation.precheck(vocalized51, _limit50, _t0), AssistantOutcome.invalid);

      final reply = await conversation.ask(
        vocalized48,
        settings: _limit50,
        instruction: 'inst',
        historyKey: 'k',
        now: _t0,
      );
      expect(reply.ok, isTrue);
      expect(model.prompts, [vocalized48]);
    });

    test('counts multi-code-unit emojis and ZWJ clusters as single grapheme clusters', () {
      final conversation = _makeConversation(_EchoModel());
      // Surrogate pair (2 UTF-16 units) and ZWJ family emoji (11 UTF-16 units).
      final prayer50 = '🙏' * 50;
      final family50 = '👨‍👩‍👧‍👦' * 50;
      final prayer51 = '🙏' * 51;
      final family51 = '👨‍👩‍👧‍👦' * 51;

      expect(prayer50.length, 100);
      expect(family50.length, 550);
      expect(conversation.precheck(prayer50, _limit50, _t0), isNull);
      expect(conversation.precheck(family50, _limit50, _t0), isNull);
      expect(conversation.precheck(prayer51, _limit50, _t0), AssistantOutcome.invalid);
      expect(conversation.precheck(family51, _limit50, _t0), AssistantOutcome.invalid);
    });

    test('trims leading/trailing whitespace before counting and still rejects whitespace-only input', () {
      final conversation = _makeConversation(_EchoModel());
      final paddedVocalized50 = '   ${'بَ' * 50}   ';

      expect(conversation.precheck('   \n\t  ', _limit50, _t0), AssistantOutcome.invalid);
      expect(conversation.precheck(paddedVocalized50, _limit50, _t0), isNull);
      expect(conversation.precheck('   ${'بَ' * 51}   ', _limit50, _t0), AssistantOutcome.invalid);
    });

    test('rejects vocalized question within maxChars graphemes when UTF-16 length exceeds Worker 1200 limit',
        () async {
      final model = _EchoModel();
      final conversation = _makeConversation(model);
      // Each "بَّ" (beh + shadda + fatha) is 1 grapheme cluster and 3 UTF-16 code units.
      final vocalized450 = 'بَّ' * 450; // 450 graphemes <= 500, 1350 UTF-16 units > 1200

      expect((vocalized450.length, conversation.precheck(vocalized450, _limit500, _t0)),
          (1350, AssistantOutcome.invalid));
      final reply = await conversation.ask(
        vocalized450,
        settings: _limit500,
        instruction: 'inst',
        historyKey: 'k',
        now: _t0,
        stamp: _cairoStamp,
      );
      expect((reply.outcome, model.prompts.isEmpty), (AssistantOutcome.invalid, true));
    });

    test('accounts for timestamp prefix at the 1200 UTF-16 code-unit prompt boundary', () async {
      final model = _EchoModel();
      final conversation = _makeConversation(model);
      final budget = assistantClientMaxPromptChars - _cairoStamp.length - 1; // 1149 UTF-16 units
      // 383 * 3 = 1149 UTF-16 units (383 graphemes <= 500); + stamp + '\n' = 1200.
      final exact = 'بَّ' * (budget ~/ 3);
      final overByOne = '${exact}a'; // 384 graphemes <= 500, 1150 UTF-16 units -> prompt 1201

      expect(
        (
          exact.length + _cairoStamp.length + 1,
          conversation.precheck(exact, _limit500, _t0, stamp: _cairoStamp),
          conversation.precheck(overByOne, _limit500, _t0, stamp: _cairoStamp),
        ),
        (assistantClientMaxPromptChars, null, AssistantOutcome.invalid),
      );
      // Without a stamp, overByOne (1150 UTF-16 units) still fits within 1200.
      expect(conversation.precheck(overByOne, _limit500, _t0), isNull);

      final reply = await conversation.ask(
        exact,
        settings: _limit500,
        instruction: 'inst',
        historyKey: 'k',
        now: _t0,
        stamp: _cairoStamp,
      );
      expect((reply.ok, model.prompts.single.length), (true, assistantClientMaxPromptChars));
    });
  });
}
