// File: z_debug/lib/debug_provider.dart

import 'dart:async';
import 'dart:convert';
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

enum LogSummaryType {
  fullLine('z_debug_summary_full_line.dart'), // 2026-12-20T14:54:24.770・main.dart:18 => [DART] Main run!
  onlyTime('z_debug_summary_only_time.dart'), // 14:54:24.770・main.dart:18 => [DART] Main run!
  onlyFile('z_debug_summary_only_file.dart'), // main.dart:18 => [DART] Main run!
  onlyText('z_debug_summary_only_text.dart'); // [DART] Main run!

  const LogSummaryType(this.fileName);
  final String fileName;
}

final class _LogEntry {
  const _LogEntry({
    required this.timestamp,
    required this.sortMicros,
    required this.seq,
    required this.locationAndMessage,
  });

  final String timestamp; // Ví dụ: 2026-12-19T14:10:48.757
  final int? sortMicros;
  final int seq;
  final String locationAndMessage;

  String get timeOnly {
    final tIdx = timestamp.indexOf('T');
    if (tIdx < 0 || tIdx + 1 >= timestamp.length) return '';
    var part = timestamp.substring(tIdx + 1);
    final tzIdx = _indexOfTz(part);
    if (tzIdx >= 0) part = part.substring(0, tzIdx);
    return part;
  }

  String get contentOnly {
    const arrow = '=> ';
    final idx = locationAndMessage.indexOf(arrow);
    if (idx < 0) return locationAndMessage;
    return locationAndMessage.substring(idx + arrow.length);
  }

  static int _indexOfTz(String s) {
    final plus = s.indexOf('+');
    final z = s.indexOf('Z');
    if (plus < 0) return z;
    if (z < 0) return plus;
    return plus < z ? plus : z;
  }
}

final class DebugProvider {
  DebugProvider._();
  static final DebugProvider instance = DebugProvider._();

  static const String _dartLogFileName = 'z_debug_dart.dart';
  static const String _iosLogFileName = 'z_debug_ios.dart';
  static const String _androidLogFileName = 'z_debug_android.dart';
  static const String _separator = '・';

  static final RegExp _dartFrameRegex = RegExp(
    r'([^/\\\s:]+\.dart):(\d+)(?::\d+)?',
  );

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
    return _docDir ??= await getApplicationDocumentsDirectory();
  }

  String _formatLocalIsoNoOffset(DateTime dt) {
    final l = dt.toLocal();
    return '${_pad4(l.year)}-${_pad2(l.month)}-${_pad2(l.day)}'
        'T${_pad2(l.hour)}:${_pad2(l.minute)}:${_pad2(l.second)}.${_pad3(l.millisecond)}';
  }

  static String _pad2(int v) => v < 10 ? '0$v' : '$v';
  static String _pad3(int v) => v < 10 ? '00$v' : (v < 100 ? '0$v' : '$v');
  static String _pad4(int v) => v.toString().padLeft(4, '0');

  void logDart(Object? message) {
    if (!kDebugLogFile) return;
    final location = _extractDartLocation(StackTrace.current);
    final rawLine = '$location => ${message ?? ''}';

    if (kDebugMode) {
      debugPrint(rawLine);
    }

    final ts = _formatLocalIsoNoOffset(DateTime.now());
    final storedLine = '$ts$_separator$rawLine\n';
    unawaited(_enqueueAppendDart(storedLine));
  }

  Future<void> _enqueueAppendDart(String storedLine) {
    _writeQueue = _writeQueue.then((_) async {
      try {
        final dir = await _resolveDocDir();
        final file = File('${dir.path}/$_dartLogFileName');
        await file.writeAsString(storedLine, mode: FileMode.append, flush: true);
      } catch (e) {
        if (kDebugMode) {
          debugPrint('debug_provider.dart:0 => Ghi log lỗi: $e');
        }
      }
    });
    return _writeQueue;
  }

  Future<String> readLogFullLine() => _generateSummary(LogSummaryType.fullLine);
  Future<String> readLogOnlyTime() => _generateSummary(LogSummaryType.onlyTime);
  Future<String> readLogOnlyFile() => _generateSummary(LogSummaryType.onlyFile);
  Future<String> readLogOnlyText() => _generateSummary(LogSummaryType.onlyText);

  Future<String> _generateSummary(LogSummaryType type) async {
    if (!kDebugLogFile) return 'DEBUG_LOG_FILE đang tắt.';

    final entries = await _loadSortedEntries();
    final buffer = StringBuffer();

    for (var i = 0; i < entries.length; i++) {
      if (i > 0) buffer.write('\n');
      final e = entries[i];
      switch (type) {
        case LogSummaryType.fullLine:
          buffer.write('${e.timestamp}$_separator${e.locationAndMessage}');
        case LogSummaryType.onlyTime:
          final t = e.timeOnly;
          buffer.write(t.isEmpty ? e.locationAndMessage : '$t$_separator${e.locationAndMessage}');
        case LogSummaryType.onlyFile:
          buffer.write(e.locationAndMessage);
        case LogSummaryType.onlyText:
          buffer.write(e.contentOnly);
      }
    }

    final result = buffer.toString();
    final dir = await _resolveDocDir();
    final outFile = File('${dir.path}/${type.fileName}');
    await outFile.writeAsString(
      result.isEmpty ? '' : '$result\n',
      flush: true,
    );
    return result;
  }

  String? get _nativeLogFileName {
    if (Platform.isIOS) return _iosLogFileName;
    if (Platform.isAndroid) return _androidLogFileName;
    return null;
  }


  Future<List<_LogEntry>> _loadSortedEntries() async {
    await _writeQueue;

    final dir = await _resolveDocDir();
    final dartFile = File('${dir.path}/$_dartLogFileName');
    final nativeName = _nativeLogFileName;
    final nativeFile = nativeName != null ? File('${dir.path}/$nativeName') : null;

    // final iosFile = File('${dir.path}/$_iosLogFileName');

    final results = await Future.wait([
      _readLinesIfExists(dartFile),
      nativeFile != null
          ? _readLinesIfExists(nativeFile)
          : Future.value(const <String>[]),
    ]);

    final entries = <_LogEntry>[];
    var seq = 0;

    void collect(List<String> lines) {
      for (final raw in lines) {
        final line = raw.endsWith('\r') ? raw.substring(0, raw.length - 1) : raw;
        if (line.trim().isEmpty) continue;

        final sepIdx = line.indexOf(_separator);
        if (sepIdx > 0) {
          final ts = line.substring(0, sepIdx).trim();
          final rest = line.substring(sepIdx + _separator.length);
          final dt = DateTime.tryParse(ts);
          entries.add(
            _LogEntry(
              timestamp: ts,
              sortMicros: dt?.microsecondsSinceEpoch,
              seq: seq++,
              locationAndMessage: rest,
            ),
          );
        } else {
          entries.add(
            _LogEntry(
              timestamp: '',
              sortMicros: null,
              seq: seq++,
              locationAndMessage: line,
            ),
          );
        }
      }
    }

    collect(results[0]);
    collect(results[1]);

    entries.sort((a, b) {
      final ka = a.sortMicros;
      final kb = b.sortMicros;
      if (ka != null && kb != null) {
        final cmp = ka.compareTo(kb);
        if (cmp != 0) return cmp;
      } else if (ka != null) {
        return -1;
      } else if (kb != null) {
        return 1;
      } else {
        final tsCmp = a.timestamp.compareTo(b.timestamp);
        if (tsCmp != 0) return tsCmp;
      }
      return a.seq.compareTo(b.seq);
    });

    return entries;
  }

  Future<List<String>> _readLinesIfExists(File file) async {
    if (!await file.exists()) return const <String>[];
    return file
        .openRead()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .toList();
  }

  Future<void> deleteLogs() async {
    if (!kDebugLogFile) return;
    await _writeQueue;

    final dir = await _resolveDocDir();
    final names = <String>[
      _dartLogFileName,
      _iosLogFileName,
      _androidLogFileName,
      for (final t in LogSummaryType.values) t.fileName,
    ];

    await Future.wait(
      names.map((name) async {
        final file = File('${dir.path}/$name');
        if (await file.exists()) {
          await file.writeAsString('', flush: false);
        }
      }),
    );
  }

  String _extractDartLocation(StackTrace trace) {
    final frames = trace.toString().split('\n');
    for (final frame in frames) {
      if (frame.contains('debug_provider.dart') ||
          frame.contains('package:flutter/')) {
        continue;
      }
      final match = _dartFrameRegex.firstMatch(frame);
      if (match != null) {
        return '${match.group(1)}:${match.group(2)}';
      }
    }
    return 'unknown.dart:0';
  }
}
