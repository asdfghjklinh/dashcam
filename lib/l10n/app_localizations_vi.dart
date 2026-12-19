// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Vietnamese (`vi`).
class AppLocalizationsVi extends AppLocalizations {
  AppLocalizationsVi([String locale = 'vi']) : super(locale);

  @override
  String get appTitle => 'Thư viện Media';

  @override
  String get appLanguage => 'Ngôn ngữ ứng dụng';

  @override
  String get darkModeLabel => 'Chế độ tối';

  @override
  String greeting(String userName) {
    return 'Xin chào, $userName!';
  }

  @override
  String itemCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count mục',
      zero: 'Không có mục nào',
    );
    return '$_temp0';
  }

  @override
  String get labelOrientation => 'Hướng màn hình';
}
