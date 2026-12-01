/// Texts of the 👍 / 👎 under an AI answer and of the "What was wrong?"
/// sheet, in the app's eight languages (the same language codes as
/// AiChatStrings). Native chat only, so they live here and not in the
/// generated ai_chat_strings.dart.
///
/// Every non-English text is a machine translation, pending research-team
/// review (like the rest of the chat's texts).
class AiRatingStrings {
  /// 👍 and 👎 (screen readers and the long-press tooltip).
  final String helpful;
  final String notHelpful;

  /// Under a 👎: opens the sheet again.
  final String tellUsMore;
  final String thanks;
  final String saveError;

  final String sheetTitle;
  final String sheetSubtitle;

  /// Reason code (AgentAnswerRating.reasonCodes) → its label.
  final Map<String, String> reasons;
  final String otherHint;
  final String submit;
  final String skip;

  const AiRatingStrings({
    required this.helpful,
    required this.notHelpful,
    required this.tellUsMore,
    required this.thanks,
    required this.saveError,
    required this.sheetTitle,
    required this.sheetSubtitle,
    required this.reasons,
    required this.otherHint,
    required this.submit,
    required this.skip,
  });

  /// Texts for an app language code (en, es, vi, ko, zh-Hans, zh-Hant, fa, ar); else English.
  static AiRatingStrings of(String code) => _byLanguage[code] ?? _en;

  String reason(String code) => reasons[code] ?? _en.reasons[code] ?? code;
}

const _en = AiRatingStrings(
  helpful: 'Helpful',
  notHelpful: 'Not helpful',
  tellUsMore: 'Tell us more',
  thanks: 'Thanks for your feedback',
  saveError: 'Could not save. Please try again.',
  sheetTitle: 'What was wrong with this answer?',
  sheetSubtitle: 'Choose all that apply.',
  reasons: {
    'incorrect': 'Wrong or out of date',
    'unhelpful': 'Did not answer my question',
    'unclear': 'Hard to understand',
    'not_relevant': 'Not about my situation',
    'unsafe': 'Seems unsafe or worrying',
    'other': 'Other',
  },
  otherHint: 'Tell us what was wrong (optional)',
  submit: 'Submit',
  skip: 'Skip',
);

const Map<String, AiRatingStrings> _byLanguage = {
  'en': _en,
  'es': AiRatingStrings(
    helpful: 'Útil',
    notHelpful: 'No fue útil',
    tellUsMore: 'Cuéntenos más',
    thanks: 'Gracias por sus comentarios',
    saveError: 'No se pudo guardar. Inténtelo de nuevo.',
    sheetTitle: '¿Qué estuvo mal en esta respuesta?',
    sheetSubtitle: 'Elija todas las que correspondan.',
    reasons: {
      'incorrect': 'Incorrecta o desactualizada',
      'unhelpful': 'No respondió mi pregunta',
      'unclear': 'Difícil de entender',
      'not_relevant': 'No tiene que ver con mi situación',
      'unsafe': 'Parece peligrosa o preocupante',
      'other': 'Otro',
    },
    otherHint: 'Cuéntenos qué estuvo mal (opcional)',
    submit: 'Enviar',
    skip: 'Omitir',
  ),
  'vi': AiRatingStrings(
    helpful: 'Hữu ích',
    notHelpful: 'Không hữu ích',
    tellUsMore: 'Cho chúng tôi biết thêm',
    thanks: 'Cảm ơn bạn đã góp ý',
    saveError: 'Không thể lưu. Vui lòng thử lại.',
    sheetTitle: 'Câu trả lời này có vấn đề gì?',
    sheetSubtitle: 'Chọn tất cả các mục phù hợp.',
    reasons: {
      'incorrect': 'Sai hoặc đã lỗi thời',
      'unhelpful': 'Không trả lời câu hỏi của tôi',
      'unclear': 'Khó hiểu',
      'not_relevant': 'Không liên quan đến tình trạng của tôi',
      'unsafe': 'Có vẻ không an toàn hoặc đáng lo ngại',
      'other': 'Khác',
    },
    otherHint: 'Cho chúng tôi biết vấn đề là gì (không bắt buộc)',
    submit: 'Gửi',
    skip: 'Bỏ qua',
  ),
  'ko': AiRatingStrings(
    helpful: '도움이 됨',
    notHelpful: '도움이 되지 않음',
    tellUsMore: '자세히 알려 주기',
    thanks: '의견을 보내 주셔서 감사합니다',
    saveError: '저장하지 못했습니다. 다시 시도해 주세요.',
    sheetTitle: '이 답변의 어떤 점이 문제였나요?',
    sheetSubtitle: '해당하는 항목을 모두 선택하세요.',
    reasons: {
      'incorrect': '틀렸거나 오래된 내용',
      'unhelpful': '질문에 답하지 않음',
      'unclear': '이해하기 어려움',
      'not_relevant': '내 상황과 관련 없음',
      'unsafe': '안전하지 않거나 걱정스러워 보임',
      'other': '기타',
    },
    otherHint: '무엇이 문제였는지 알려 주세요(선택 사항)',
    submit: '보내기',
    skip: '건너뛰기',
  ),
  'zh-Hans': AiRatingStrings(
    helpful: '有帮助',
    notHelpful: '没有帮助',
    tellUsMore: '告诉我们更多',
    thanks: '感谢您的反馈',
    saveError: '无法保存，请重试。',
    sheetTitle: '这个回答有什么问题？',
    sheetSubtitle: '可以多选。',
    reasons: {
      'incorrect': '内容不对或已过时',
      'unhelpful': '没有回答我的问题',
      'unclear': '看不懂',
      'not_relevant': '和我的情况无关',
      'unsafe': '看起来不安全或让人担心',
      'other': '其他',
    },
    otherHint: '告诉我们哪里有问题（选填）',
    submit: '提交',
    skip: '跳过',
  ),
  'zh-Hant': AiRatingStrings(
    helpful: '有幫助',
    notHelpful: '沒有幫助',
    tellUsMore: '告訴我們更多',
    thanks: '感謝您的意見回饋',
    saveError: '無法儲存，請再試一次。',
    sheetTitle: '這個回答有什麼問題？',
    sheetSubtitle: '可以複選。',
    reasons: {
      'incorrect': '內容不對或已過時',
      'unhelpful': '沒有回答我的問題',
      'unclear': '看不懂',
      'not_relevant': '和我的情況無關',
      'unsafe': '看起來不安全或令人擔心',
      'other': '其他',
    },
    otherHint: '告訴我們哪裡有問題（選填）',
    submit: '送出',
    skip: '略過',
  ),
  'fa': AiRatingStrings(
    helpful: 'مفید بود',
    notHelpful: 'مفید نبود',
    tellUsMore: 'بیشتر بگویید',
    thanks: 'از بازخورد شما متشکریم',
    saveError: 'ذخیره نشد. لطفاً دوباره امتحان کنید.',
    sheetTitle: 'این پاسخ چه مشکلی داشت؟',
    sheetSubtitle: 'همه موارد مربوط را انتخاب کنید.',
    reasons: {
      'incorrect': 'نادرست یا قدیمی',
      'unhelpful': 'به سؤال من پاسخ نداد',
      'unclear': 'فهمیدنش سخت بود',
      'not_relevant': 'به وضعیت من ربطی نداشت',
      'unsafe': 'ناامن یا نگران‌کننده به نظر می‌رسید',
      'other': 'سایر',
    },
    otherHint: 'بگویید چه مشکلی داشت (اختیاری)',
    submit: 'ارسال',
    skip: 'رد شدن',
  ),
  'ar': AiRatingStrings(
    helpful: 'مفيدة',
    notHelpful: 'غير مفيدة',
    tellUsMore: 'أخبرنا بالمزيد',
    thanks: 'شكرًا على ملاحظاتك',
    saveError: 'تعذّر الحفظ. يُرجى المحاولة مرة أخرى.',
    sheetTitle: 'ما المشكلة في هذه الإجابة؟',
    sheetSubtitle: 'يمكن اختيار أكثر من خيار.',
    reasons: {
      'incorrect': 'غير صحيحة أو قديمة',
      'unhelpful': 'لم تُجب عن سؤالي',
      'unclear': 'صعبة الفهم',
      'not_relevant': 'لا تتعلق بحالتي',
      'unsafe': 'تبدو غير آمنة أو مثيرة للقلق',
      'other': 'غير ذلك',
    },
    otherHint: 'أخبرنا بما كانت المشكلة (اختياري)',
    submit: 'إرسال',
    skip: 'تخطّي',
  ),
};
