// File: lib/core_link/z_debug/debug_provider.dart

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Bật/tắt bằng: flutter run --dart-define=DEBUG_LOG_FILE=true
const bool kDebugLogFile = bool.fromEnvironment('DEBUG_LOG_FILE', defaultValue: true);

/// Gọi 1 dòng ở bất kỳ đâu trong Dart:
/// zLog('Nội dung cần log biến a = $a');
void zLog(Object? message) {
  if (!kDebugLogFile) return;
  DebugProvider.instance.logDart(message);
}

class _LogEntry {
  _LogEntry({
    required this.timestampStr,
    required this.parsedTime,
    required this.seq,
    required this.textPart,
  });

  final String timestampStr; // Ví dụ: 2026-12-19T14:10:48.757
  final DateTime? parsedTime; // Dùng để so sánh trước/sau chính xác
  final int seq;
  final String textPart; // Ví dụ: [DAT]main.dart:18 => 18 đã chạy

  /// Dạng: 2026-12-19T14:10:48.757|||[DAT]main.dart:18 => 18 đã chạy
  String toFullLine(String separator) => '$timestampStr$separator$textPart';

  /// Dạng: 14:10:48.757|||[DAT]main.dart:18 => 18 đã chạy
  String toOnlyTimeLine(String separator) {
    final timeOnly = _extractTimeOnly(timestampStr);
    if (timeOnly.isEmpty) return textPart;
    return '$timeOnly$separator$textPart';
  }

  /// Dạng: [DAT]main.dart:18 => 18 đã chạy
  String toOnlyTextLine() => textPart;

  static String _extractTimeOnly(String isoLike) {
    final tIndex = isoLike.indexOf('T');
    if (tIndex == -1 || tIndex + 1 >= isoLike.length) return '';
    var timePart = isoLike.substring(tIndex + 1);
    // Nếu lỡ có offset (+07:00 / Z) thì loại bỏ phần đuôi timezone
    final plusIdx = timePart.indexOf('+');
    if (plusIdx != -1) timePart = timePart.substring(0, plusIdx);
    final zIdx = timePart.indexOf('Z');
    if (zIdx != -1) timePart = timePart.substring(0, zIdx);
    return timePart;
  }
}

class DebugProvider {
  DebugProvider._();
  static final DebugProvider instance = DebugProvider._();

  static const String _dartLogFileName = 'z_debug_dart.log';
  static const String _iosLogFileName = 'z_debug_ios.log';

  // Tên file tổng hợp đúng theo yêu cầu
  static const String _summaryFullLine = 'z_debug_sumary_full_line.log';
  static const String _summaryOnlyTime = 'z_debug_sumary_only_time.log';
  static const String _summaryOnlyText = 'z_debug_sumary_only_text.log';

  static const String _separator = '|||';

  Directory? _docDir;
  Future<void> _writeQueue = Future.value();
  bool _initialized = false;

  Future<void> init() async {
    if (!kDebugLogFile || _initialized) return;
    _initialized = true;
    _docDir = await getApplicationDocumentsDirectory();

    final dartFile = File('${_docDir!.path}/$_dartLogFileName');
    if (!await dartFile.exists()) {
      await dartFile.create(recursive: true);
    }
  }

  Future<Directory> _resolveDocDir() async {
    if (_docDir != null) return _docDir!;
    _docDir = await getApplicationDocumentsDirectory();
    return _docDir!;
  }

  Future<File> _resolveDartLogFile() async {
    final dir = await _resolveDocDir();
    final file = File('${dir.path}/$_dartLogFileName');
    if (!await file.exists()) {
      await file.create(recursive: true);
    }
    return file;
  }

  /// Định dạng không kèm +07:00: 2026-12-19T14:10:48.757
  String _formatLocalIsoNoOffset(DateTime dt) {
    final local = dt.toLocal();
    final y = local.year.toString().padLeft(4, '0');
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    final h = local.hour.toString().padLeft(2, '0');
    final min = local.minute.toString().padLeft(2, '0');
    final s = local.second.toString().padLeft(2, '0');
    final ms = local.millisecond.toString().padLeft(3, '0');
    return '$y-$m-${d}T$h:$min:$s.$ms';
  }

  void logDart(Object? message) {
    if (!kDebugLogFile) return;
    final location = _extractDartLocation(StackTrace.current);
    final rawLine = '[DAT]$location => ${message ?? ''}';

    if (kDebugMode) {
      debugPrint(rawLine);
    }

    final ts = _formatLocalIsoNoOffset(DateTime.now());
    final storedLine = '$ts$_separator$rawLine';
    unawaited(_enqueueAppendDart(storedLine));
  }

  Future<void> _enqueueAppendDart(String storedLine) {
    _writeQueue = _writeQueue.then((_) async {
      try {
        final file = await _resolveDartLogFile();
        await file.writeAsString(
          '$storedLine\n',
          mode: FileMode.append,
          flush: true,
        );
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[DAT]debug_provider.dart:0 => Ghi log lỗi: $e');
        }
      }
    });
    return _writeQueue;
  }

  /// Đọc, parse thời gian và sắp xếp toàn bộ log từ Dart và iOS
  Future<List<_LogEntry>> _loadSortedEntries() async {
    await _writeQueue;

    final dir = await _resolveDocDir();
    final dartFile = File('${dir.path}/$_dartLogFileName');
    final iosFile = File('${dir.path}/$_iosLogFileName');

    final entries = <_LogEntry>[];
    int seqCounter = 0;

    if (await dartFile.exists()) {
      final dartContent = await dartFile.readAsString();
      _collectEntriesFromContent(
        content: dartContent,
        target: entries,
        nextSeq: () => seqCounter++,
      );
    }

    if (Platform.isIOS && await iosFile.exists()) {
      final iosContent = await iosFile.readAsString();
      _collectEntriesFromContent(
        content: iosContent,
        target: entries,
        nextSeq: () => seqCounter++,
      );
    }

    entries.sort((a, b) {
      final ta = a.parsedTime;
      final tb = b.parsedTime;
      if (ta != null && tb != null) {
        final cmp = ta.compareTo(tb);
        if (cmp != 0) return cmp;
      } else if (ta != null) {
        return -1;
      } else if (tb != null) {
        return 1;
      } else {
        final strCmp = a.timestampStr.compareTo(b.timestampStr);
        if (strCmp != 0) return strCmp;
      }
      return a.seq.compareTo(b.seq);
    });

    return entries;
  }

  Future<String> _writeSummaryFile({
    required String fileName,
    required String content,
  }) async {
    final dir = await _resolveDocDir();
    final outFile = File('${dir.path}/$fileName');
    final filePayload = content.isEmpty ? '' : '$content\n';
    await outFile.writeAsString(filePayload, flush: true);
    return content;
  }

  /// 1. Nối 2 file thành debug_sumary_full_line.log và trả về chuỗi
  Future<String> readLogFullLine() async {
    if (!kDebugLogFile) return 'DEBUG_LOG_FILE đang tắt.';
    final entries = await _loadSortedEntries();
    final result = entries.map((e) => e.toFullLine(_separator)).join('\n');
    return _writeSummaryFile(fileName: _summaryFullLine, content: result);
  }

  /// 2. Nối 2 file thành debug_sumary_only_time.log và trả về chuỗi
  Future<String> readLogOnlyTime() async {
    if (!kDebugLogFile) return 'DEBUG_LOG_FILE đang tắt.';
    final entries = await _loadSortedEntries();
    final result = entries.map((e) => e.toOnlyTimeLine(_separator)).join('\n');
    return _writeSummaryFile(fileName: _summaryOnlyTime, content: result);
  }

  /// 3. Nối 2 file thành debug_sumary_only_text.log và trả về chuỗi
  Future<String> readLogOnlyText() async {
    if (!kDebugLogFile) return 'DEBUG_LOG_FILE đang tắt.';
    final entries = await _loadSortedEntries();
    final result = entries.map((e) => e.toOnlyTextLine()).join('\n');
    return _writeSummaryFile(fileName: _summaryOnlyText, content: result);
  }

  void _collectEntriesFromContent({
    required String content,
    required List<_LogEntry> target,
    required int Function() nextSeq,
  }) {
    if (content.isEmpty) return;
    final rawLines = content.split('\n');
    for (final line in rawLines) {
      final cleanLine = line.replaceAll('\r', '');
      if (cleanLine.trim().isEmpty) continue;

      final sepIndex = cleanLine.indexOf(_separator);
      if (sepIndex > 0) {
        final ts = cleanLine.substring(0, sepIndex).trim();
        final text = cleanLine.substring(sepIndex + _separator.length);
        target.add(
          _LogEntry(
            timestampStr: ts,
            parsedTime: DateTime.tryParse(ts),
            seq: nextSeq(),
            textPart: text,
          ),
        );
      } else {
        target.add(
          _LogEntry(
            timestampStr: '',
            parsedTime: null,
            seq: nextSeq(),
            textPart: cleanLine,
          ),
        );
      }
    }
  }

  Future<void> deleteLogs() async {
    if (!kDebugLogFile) return;
    await _writeQueue;

    final dir = await _resolveDocDir();
    for (final name in [
      _dartLogFileName,
      _iosLogFileName,
      _summaryFullLine,
      _summaryOnlyTime,
      _summaryOnlyText,
    ]) {
      final file = File('${dir.path}/$name');
      if (await file.exists()) {
        await file.writeAsString('', flush: true);
      }
    }
  }

  /// Tách `file_name:line` từ StackTrace của Dart
  String _extractDartLocation(StackTrace trace) {
    final frames = trace.toString().split('\n');
    for (final frame in frames) {
      if (frame.contains('debug_provider.dart') ||
          frame.contains('package:flutter/')) {
        continue;
      }
      final match =
      RegExp(r'([^/\\\s:]+\.dart):(\d+)(?::\d+)?').firstMatch(frame);
      if (match != null) {
        final fileName = match.group(1)!;
        final lineNum = match.group(2)!;
        return '$fileName:$lineNum';
      }
    }
    return 'unknown.dart:0';
  }
}