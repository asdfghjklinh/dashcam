import 'package:app_kit/app_kit.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('mail links keep spaces, line breaks and Vietnamese', () {
    const mail = FeedbackMail(to: 'a@b.com', subject: 'Báo lỗi & góp ý', body: 'x y\nz');
    for (final uri in [mail.mailtoUri, mail.gmailUri]) {
      final text = uri.toString();
      expect(text, contains('body=x%20y%0D%0Az'));
      expect(text, isNot(contains('+')));
      expect(uri.queryParameters['subject'], 'Báo lỗi & góp ý');
    }
    expect(mail.gmailUri.queryParameters['to'], 'a@b.com');
  });
}
