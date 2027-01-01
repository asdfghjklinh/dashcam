import 'package:flutter/foundation.dart';

/// A ready-written email, as links for the mail apps.
@immutable
class FeedbackMail {
  const FeedbackMail({required this.to, required this.subject, required this.body});

  final String to;
  final String subject;

  /// Lines may end with "\n".
  final String body;

  /// Whatever mail app the system uses.
  Uri get mailtoUri => Uri.parse('mailto:$to?${_query()}');

  /// The Gmail app on iOS. Opening it fails when Gmail is not installed.
  Uri get gmailUri =>
      Uri.parse('googlegmail:///co?to=${Uri.encodeComponent(to)}&${_query()}');

  // Not Uri(queryParameters:): it writes spaces as "+", which mail apps show.
  String _query() => 'subject=${Uri.encodeComponent(subject)}'
      '&body=${Uri.encodeComponent(body.replaceAll('\n', '\r\n'))}';
}
