import 'package:church_portal/domain/assistant_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AssistantSettings multiline FAQ codec', () {
    test('round-trips multiline Arabic bulleted steps losslessly', () {
      const answer = '- الخطوة الأولى: افتح صفحة التواصل.\n'
          '- الخطوة الثانية: اختر نوع الحجز.\n'
          '- الخطوة الثالثة: أرسل الطلب وانتظر التأكيد.';
      const faqs = [AssistantFaq(question: 'كيف أحجز قاعة؟', answer: answer)];

      final packed = formatAssistantInstructions(persona: 'كن لطيفًا.', faqs: faqs);
      final parsed = parseAssistantInstructions(packed);

      expect(packed, contains('  ج: - الخطوة الأولى: افتح صفحة التواصل.\n    - الخطوة الثانية: اختر نوع الحجز.'));
      expect(parsed.persona, 'كن لطيفًا.');
      expect(parsed.faqs, faqs);
      expect(formatAssistantInstructions(persona: parsed.persona, faqs: parsed.faqs), packed);
    });

    test('normalizes CRLF and collapses leading, trailing, and internal blank lines', () {
      const faqs = [
        AssistantFaq(
          question: '  عنوان\r\nالكنيسة  ',
          answer: '\r\n  السطر الأول  \r\n\r\n  السطر الثاني  \n\n',
        ),
      ];

      final packed = formatAssistantInstructions(persona: '', faqs: faqs);
      final parsed = parseAssistantInstructions(packed);

      expect(parsed.faqs, const [
        AssistantFaq(question: 'عنوان الكنيسة', answer: 'السطر الأول\nالسطر الثاني'),
      ]);
    });

    test('preserves continuation lines starting with - س:, س:, or ج: inside the current answer', () {
      const answer = 'أمثلة داخل الإجابة:\n- س: متى القداس؟\nس: أين الكنيسة؟\nج: راجع صفحة المواعيد.';
      const faqs = [
        AssistantFaq(question: 'كيف أستخدم المساعد؟', answer: answer),
        AssistantFaq(question: 'سؤال تالٍ', answer: 'إجابة تالية'),
      ];

      final packed = formatAssistantInstructions(persona: '', faqs: faqs);
      final parsed = parseAssistantInstructions(packed);

      expect(parsed.faqs, faqs);
    });

    test('remains backward compatible with legacy single-line FAQ docs and blank lines between rows', () {
      const legacy = 'Persona line\n\n## الأسئلة الشائعة\n'
          '- س: مواعيد القداس\n'
          '  ج: يوميًا الساعة ٧ صباحًا.\n\n'
          'س: العنوان\n'
          'ج: العصافرة قبلي.\n';

      final parsed = parseAssistantInstructions(legacy);

      expect(parsed.persona, 'Persona line');
      expect(parsed.faqs, const [
        AssistantFaq(question: 'مواعيد القداس', answer: 'يوميًا الساعة ٧ صباحًا.'),
        AssistantFaq(question: 'العنوان', answer: 'العصافرة قبلي.'),
      ]);
    });

    test('handles empty answer or empty question rows predictably', () {
      const faqs = [
        AssistantFaq(question: 'سؤال بلا إجابة', answer: '   \n  '),
        AssistantFaq(question: '', answer: 'سطر ١\nسطر ٢'),
      ];

      final packed = formatAssistantInstructions(persona: '', faqs: faqs);
      final parsed = parseAssistantInstructions(packed);

      expect(parsed.faqs, const [
        AssistantFaq(question: 'سؤال بلا إجابة', answer: ''),
        AssistantFaq(question: '', answer: 'سطر ١\nسطر ٢'),
      ]);
    });
  });
}
