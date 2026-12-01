/// What the assistant is doing, shown in the patient's chat as the status line
/// while it searches the HappyHearts library (searchKnowledge) or the trusted
/// websites (webSearch). Only the kind of search: what it searched for and
/// what it found are not shown to patients. Native chat only.
///
/// Every non-English text is a machine translation, pending research-team
/// review (like the rest of the chat's texts).
class AiToolStrings {
  final String searchingLibrary;
  final String searchingWeb;

  const AiToolStrings({
    required this.searchingLibrary,
    required this.searchingWeb,
  });

  /// Texts for an app language code (en, es, vi, ko, zh-Hans, zh-Hant, fa, ar); else English.
  static AiToolStrings of(String code) => _byLanguage[code] ?? _en;
}

const _en = AiToolStrings(
  searchingLibrary: 'Searching the HappyHearts library…',
  searchingWeb: 'Searching trusted websites…',
);

const Map<String, AiToolStrings> _byLanguage = {
  'en': _en,
  'es': AiToolStrings(
    searchingLibrary: 'Buscando en la biblioteca de HappyHearts…',
    searchingWeb: 'Buscando en sitios web confiables…',
  ),
  'vi': AiToolStrings(
    searchingLibrary: 'Đang tìm trong thư viện HappyHearts…',
    searchingWeb: 'Đang tìm trên các trang web đáng tin cậy…',
  ),
  'ko': AiToolStrings(
    searchingLibrary: 'HappyHearts 자료실에서 찾는 중…',
    searchingWeb: '신뢰할 수 있는 웹사이트에서 찾는 중…',
  ),
  'zh-Hans': AiToolStrings(
    searchingLibrary: '正在查找 HappyHearts 资料库…',
    searchingWeb: '正在查找可信网站…',
  ),
  'zh-Hant': AiToolStrings(
    searchingLibrary: '正在查找 HappyHearts 資料庫…',
    searchingWeb: '正在查找可信網站…',
  ),
  'fa': AiToolStrings(
    searchingLibrary: 'در حال جست‌وجو در کتابخانه HappyHearts…',
    searchingWeb: 'در حال جست‌وجو در وب‌سایت‌های معتبر…',
  ),
  'ar': AiToolStrings(
    searchingLibrary: 'جارٍ البحث في مكتبة HappyHearts…',
    searchingWeb: 'جارٍ البحث في مواقع إلكترونية موثوقة…',
  ),
};
