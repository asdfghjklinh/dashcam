import 'dart:convert';
import 'dart:io';

import 'package:app_kit/app_kit.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../media/mp4_info.dart';
import 'set_sys.dart';

/// Why a recording ended. Native may also send its own values.
abstract final class EndReason {
  static const user = 'user';

  /// The app left the screen: home button, app switcher, screen lock.
  static const background = 'background';

  /// A call, another app taking the camera, ...
  static const interrupted = 'interrupted';
  static const cameraError = 'camera_error';
  static const stopFailed = 'stop_failed';

  /// Never reported as finished: the app was closed or crashed, or the
  /// battery died. Sent on the next launch.
  static const appClosed = 'app_closed';
}

/// The recording in progress, kept on disk in case the app never hears its end.
abstract interface class PendingRecordingStore {
  Future<String?> read();
  Future<void> write(String? value);
}

class PrefsPendingRecordingStore implements PendingRecordingStore {
  static const _key = 'analytics_pending_recording';

  @override
  Future<String?> read() => SharedPreferencesAsync().getString(_key);

  @override
  Future<void> write(String? value) => value == null
      ? SharedPreferencesAsync().remove(_key)
      : SharedPreferencesAsync().setString(_key, value);
}

class _Session {
  _Session(this.file, this.settings);

  final String file;
  final Map<String, Object?> settings;
  int distanceAlerts = 0;
  int speedAlerts = 0;
  bool backgrounded = false;
  bool cameraFailed = false;
}

/// Every dashcam event and parameter, in one place.
///
/// Calls return at once; the work runs in order behind the caller and can
/// never fail a recording.
class DashcamAnalytics {
  DashcamAnalytics({
    required this.analytics,
    required this.recordingsFolder,
    PendingRecordingStore? pending,
    this.readInfo = readMp4Info,
  }) : pending = pending ?? PrefsPendingRecordingStore();

  final Analytics analytics;
  final PendingRecordingStore pending;
  final Future<String> Function() recordingsFolder;
  final Future<VideoInfo?> Function(String path) readInfo;

  _Session? _session;
  Future<void> _queue = Future.value();

  /// Completes when everything asked so far has been sent. For tests.
  Future<void> get idle => _queue;

  void _run(Future<void> Function() job) {
    _queue = _queue.then((_) => job()).catchError((Object error, StackTrace stack) {
      FlutterError.reportError(FlutterErrorDetails(exception: error, stack: stack));
    });
  }

  // Recording

  void recordingStarted(String path, SetSys settings, {required bool hasAudio}) {
    final session = _session = _Session(path.substring(path.lastIndexOf('/') + 1), {
      'resolution': settings.resolution.wire,
      'perf_mode': settings.performanceMode.wire,
      'car_level': settings.aiDetectCar.wire,
      'lane_level': settings.aiDetectLane.wire,
      'audio_requested': settings.recordAudio,
    });
    _run(() async {
      await pending.write(jsonEncode({'file': session.file, 'settings': session.settings}));
      await analytics.logEvent('record_start', {
        ...session.settings,
        'has_audio': hasAudio,
        'road_type': settings.roadType.wire,
        'speed_alert': settings.speedAlert,
      });
    });
  }

  /// Safe to call twice for one recording: only the first counts.
  /// Without a [reason] it is worked out from what happened while recording.
  void recordingEnded([String? reason]) {
    final session = _session;
    if (session == null) return;
    _session = null;
    final why = reason ??
        (session.cameraFailed
            ? EndReason.cameraError
            : session.backgrounded
                ? EndReason.background
                : EndReason.interrupted);
    _run(() async {
      await _report(session.file, why, {
        ...session.settings,
        'distance_alerts': session.distanceAlerts,
        'speed_alerts': session.speedAlerts,
      });
      await pending.write(null);
    });
  }

  /// Call once at launch, before the first recording.
  void recoverPending() => _run(() async {
        final raw = await pending.read();
        if (raw == null) return;
        await pending.write(null); // first, so a bad entry cannot repeat forever
        final data = jsonDecode(raw);
        if (data is! Map) return;
        final file = data['file'];
        final settings = data['settings'];
        if (file is! String || settings is! Map) return;
        await _report(file, EndReason.appClosed, settings.cast<String, Object?>());
      });

  /// What actually ended up in the file, not what was asked for.
  Future<void> _report(String name, String reason, Map<String, Object?> params) async {
    final path = '${await recordingsFolder()}/$name';
    final file = File(path);
    final exists = await file.exists();
    final size = exists ? await file.length() : 0;
    final info = exists ? await readInfo(path) : null;

    await analytics.logEvent('record_end', {
      'end_reason': reason,
      'file_ok': info != null,
      'duration_s': info?.duration.inSeconds,
      'size_mb': double.parse((size / (1024 * 1024)).toStringAsFixed(1)),
      'width': info?.width,
      'height': info?.height,
      'fps': info?.frameRate?.round(),
      'has_audio': info?.hasAudio,
      ...params,
    });
    if (info == null) {
      await analytics.logEvent('record_error', {
        'stage': 'file',
        'code': !exists ? 'missing' : (size == 0 ? 'empty' : 'unreadable'),
      });
    }
  }

  // Things noticed while recording

  void distanceAlert() => _session?.distanceAlerts++;
  void speedAlert() => _session?.speedAlerts++;
  void appHidden() => _session?.backgrounded = true;

  // Errors and other features

  /// [stage]: init, start, stop, native or other.
  void cameraError(String stage, String code) {
    if (stage == 'native') _session?.cameraFailed = true;
    _run(() => analytics.logEvent(
        stage == 'start' || stage == 'stop' ? 'record_error' : 'camera_error',
        {'stage': stage, 'code': code}));
  }

  void microphonePermission(String result) =>
      _run(() => analytics.logEvent('mic_permission', {'result': result}));

  void computeTune(String state, String? choice) =>
      _run(() => analytics.logEvent('compute_tune', {'state': state, 'choice': choice}));

  /// The settings worth splitting every report by.
  void settingsChanged(SetSys s) => _run(() async {
        final properties = {
          'resolution': s.resolution.wire,
          'performance_mode': s.performanceMode.wire,
          'road_type': s.roadType.wire,
          'car_level': s.aiDetectCar.wire,
          'lane_level': s.aiDetectLane.wire,
        };
        for (final MapEntry(:key, :value) in properties.entries) {
          await analytics.setUserProperty(key, value);
        }
      });
}
