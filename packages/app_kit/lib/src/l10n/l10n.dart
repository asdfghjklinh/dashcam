import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// languageCode -> key -> text
typedef StringTables = Map<String, Map<String, String>>;

/// Strings used by app_kit's own widgets. Apps add theirs on top.
const StringTables kitStrings = {
  'en': {
    'general.title': 'General',
    'general.theme': 'Appearance',
    'general.language': 'Language',
    'general.orientation': 'Screen orientation',
    'general.fontSize': 'Change font size',
    'font.small': 'Small',
    'font.medium': 'Medium',
    'font.large': 'Large',
    'opt.system': 'System',
    'opt.light': 'Light',
    'opt.dark': 'Dark',
    'opt.en': 'English',
    'opt.vi': 'Tiếng Việt',
    'opt.portrait': 'Portrait',
    'opt.landscape': 'Landscape',
    'opt.auto': 'Automatic',
    'common.cancel': 'Cancel',
    'common.back': 'Back',
    'common.done': 'Done',
    'update.forceTitle': 'Update required',
    'update.optionalTitle': 'A new version is available',
    'update.versions': 'Version {current} → {latest}',
    'update.defaultMessage':
        'Update to get the latest features, improvements and fixes.',
    'update.now': 'Update now',
    'update.later': 'Later',
    'support.feedback': 'Feedback & bug report',
    'support.version': 'App version',
    'support.update': 'Update app',
    'support.subject': 'Feedback & bug report',
    'support.body': 'Your feedback or a description of the problem:',
    'support.noMailTitle': 'Cannot open a mail app',
    'support.noMailMessage': 'Please send your email to:',
    'support.copy': 'Copy address',
  },
  'vi': {
    'general.title': 'Cài đặt chung',
    'general.theme': 'Giao diện',
    'general.language': 'Ngôn ngữ',
    'general.orientation': 'Hướng màn hình',
    'general.fontSize': 'Thay đổi cỡ chữ',
    'font.small': 'Nhỏ',
    'font.medium': 'Trung bình',
    'font.large': 'Lớn',
    'opt.system': 'Hệ thống',
    'opt.light': 'Sáng',
    'opt.dark': 'Tối',
    'opt.en': 'English',
    'opt.vi': 'Tiếng Việt',
    'opt.portrait': 'Dọc',
    'opt.landscape': 'Ngang',
    'opt.auto': 'Tự động',
    'common.cancel': 'Huỷ',
    'common.back': 'Quay lại',
    'common.done': 'Xong',
    'update.forceTitle': 'Cần cập nhật ứng dụng',
    'update.optionalTitle': 'Đã có phiên bản mới',
    'update.versions': 'Phiên bản {current} → {latest}',
    'update.defaultMessage':
        'Vui lòng cập nhật để có các tính năng, cải tiến và bản sửa lỗi mới nhất.',
    'update.now': 'Cập nhật ngay',
    'update.later': 'Để sau',
    'support.feedback': 'Phản hồi & Báo cáo lỗi',
    'support.version': 'Phiên bản ứng dụng',
    'support.update': 'Cập nhật ứng dụng',
    'support.subject': 'Phản hồi & Báo cáo lỗi',
    'support.body': 'Nội dung phản hồi hoặc mô tả lỗi của bạn:',
    'support.noMailTitle': 'Không mở được ứng dụng thư',
    'support.noMailMessage': 'Vui lòng gửi thư tới:',
    'support.copy': 'Sao chép địa chỉ',
  },
};

class L10n {
  const L10n(this._table, this._fallback);

  final Map<String, String> _table;
  final Map<String, String> _fallback;

  static L10n of(BuildContext context) => Localizations.of<L10n>(context, L10n)!;

  String text(String key) => _table[key] ?? _fallback[key] ?? key;
}

class L10nDelegate extends LocalizationsDelegate<L10n> {
  const L10nDelegate(this.appStrings);

  final StringTables appStrings;

  static const supportedLocales = [Locale('en'), Locale('vi')];

  @override
  bool isSupported(Locale locale) =>
      supportedLocales.any((l) => l.languageCode == locale.languageCode);

  @override
  Future<L10n> load(Locale locale) {
    Map<String, String> merge(String code) => {...?kitStrings[code], ...?appStrings[code]};
    return SynchronousFuture(L10n(merge(locale.languageCode), merge('en')));
  }

  @override
  bool shouldReload(L10nDelegate old) => old.appStrings != appStrings;
}

extension L10nContext on BuildContext {
  String tr(String key) => L10n.of(this).text(key);
}
