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
    required this.timestamp,
    required this.seq,
    required this.displayLine,
  });

  final String timestamp;
  final int seq;
  final String displayLine;
}

class DebugProvider {
  DebugProvider._();
  static final DebugProvider instance = DebugProvider._();

  static const String _dartLogFileName = 'z_debug_dart.log';
  static const String _iosLogFileName = 'z_debug_ios.log';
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

  void logDart(Object? message) {
    if (!kDebugLogFile) return;
    final location = _extractDartLocation(StackTrace.current);
    final rawLine = '[DAT]$location => ${message ?? ''}';
    if (kDebugMode) {
      debugPrint(rawLine);
    }
    final nowIso = DateTime.now().toIso8601String();
    final storedLine = '$nowIso$_separator$rawLine';
    unawaited(_enqueueAppendDart(storedLine));
  }

  Future<void> _enqueueAppendDart(String storedLine) {
    _writeQueue = _writeQueue.then((_) async {
      try {
        final file = await _resolveDartLogFile();
        await file.writeAsString('$storedLine\n', mode: FileMode.append, flush: true);
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[DAT]debug_provider.dart:0 => Ghi log lỗi: $e');
        }
      }
    });
    return _writeQueue;
  }

  Future<String> readLogs() async {
    if (!kDebugLogFile) {
      return 'DEBUG_LOG_FILE đang tắt.';
    }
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

    // Sắp xếp đúng thứ tự thời gian; nếu trùng timestamp thì giữ thứ tự ghi tương đối
    entries.sort((a, b) {
      final cmp = a.timestamp.compareTo(b.timestamp);
      if (cmp != 0) return cmp;
      return a.seq.compareTo(b.seq);
    });

    // Trả về chuỗi đã bỏ timestamp để hiển thị đúng format [DAT]... / [iOS]...
    return entries.map((e) => e.displayLine).join('\n');
  }

  void _collectEntriesFromContent({
    required String content,
    required List<_LogEntry> target,
    required int Function() nextSeq,
  }) {
    if (content.isEmpty) return;
    final rawLines = content.split('\n');
    for (final line in rawLines) {
      if (line.trim().isEmpty) continue;
      final sepIndex = line.indexOf(_separator);
      if (sepIndex > 0) {
        final ts = line.substring(0, sepIndex);
        final display = line.substring(sepIndex + _separator.length);
        target.add(
          _LogEntry(
            timestamp: ts,
            seq: nextSeq(),
            displayLine: display,
          ),
        );
      } else {
        // Fallback nếu có dòng cũ không có separator
        target.add(
          _LogEntry(
            timestamp: '',
            seq: nextSeq(),
            displayLine: line,
          ),
        );
      }
    }
  }

  Future<void> deleteLogs() async {
    if (!kDebugLogFile) return;
    await _writeQueue;

    final dir = await _resolveDocDir();
    for (final name in [_dartLogFileName, _iosLogFileName]) {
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
      if (frame.contains('debug_provider.dart') || frame.contains('package:flutter/')) {
        continue;
      }
      final match = RegExp(r'([^/\\\s:]+\.dart):(\d+)(?::\d+)?').firstMatch(frame);
      if (match != null) {
        final fileName = match.group(1)!;
        final lineNum = match.group(2)!;
        return '$fileName:$lineNum';
      }
    }
    return 'unknown.dart:0';
  }
}