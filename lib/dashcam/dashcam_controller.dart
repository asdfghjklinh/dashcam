import 'dart:async';

import 'package:app_kit/app_kit.dart';
import 'package:flutter/foundation.dart';

import 'alert_player.dart';
import 'camera_bridge.dart';
import 'compute_choice.dart';
import 'dashcam_analytics.dart';
import 'recording_store.dart';
import 'set_sys.dart';

enum DashcamStatus { starting, ready, failed }

/// The only place that talks to native. Widgets just observe it.
class DashcamController extends ChangeNotifier {
  DashcamController({
    required this.bridge,
    required this.alerts,
    required this.recordings,
    required this.setApp,
    required this.setSys,
    Future<SavedCompute?> Function() savedComputeReader = readSavedCompute,
    this.analytics,
  }) : _readSavedCompute = savedComputeReader {
    refreshComputeChoice();
    _events = bridge.events.listen(_onEvent);
    setSys.addListener(_syncSettings);
    setApp.addListener(_syncSettings);
  }

  final CameraBridge bridge;
  final AlertPlayer alerts;
  final RecordingStore recordings;
  final SettingsController<SetApp> setApp;
  final SettingsController<SetSys> setSys;

  /// null in tests that do not care.
  final DashcamAnalytics? analytics;

  DashcamStatus status = DashcamStatus.starting;
  PreviewInfo? preview;
  DashcamErrorCode? error;
  String? lastRecordingPath;

  /// The file native is writing right now, so the Gallery can leave it alone.
  String? activeRecordingPath;
  bool isRecording = false;
  bool isBusy = false;

  /// false when the user declined the microphone: video only.
  bool hasAudio = true;

  /// Separate notifier so the timer does not rebuild the preview.
  final ValueNotifier<Duration> elapsed = ValueNotifier(Duration.zero);

  /// Latest lane detection state, for any widget that wants to show it.
  final ValueNotifier<LaneStatus?> laneStatus = ValueNotifier(null);

  /// The speed alert to show right now, or null.
  final ValueNotifier<SpeedAlert?> speedAlert = ValueNotifier(null);

  /// Progress of the current or last compute measurement in this session.
  final ValueNotifier<ComputeTuneProgress?> computeTune = ValueNotifier(null);

  /// The compute unit native saved earlier, if any.
  SavedCompute? savedCompute;
  bool _tunedThisSession = false;

  bool get computeTuned => _tunedThisSession || savedCompute != null;

  final Future<SavedCompute?> Function() _readSavedCompute;
  Timer? _speedAlertTimer;

  /// How long the red text stays after the latest event.
  static const speedAlertDuration = Duration(seconds: 4);

  late final StreamSubscription<CameraEvent> _events;
  final Stopwatch _stopwatch = Stopwatch();
  Timer? _ticker;
  String _language = 'en';

  /// The camera only needs to run while Home is shown (or while recording).
  bool _homeVisible = true;
  Map<String, Object?> _sentSettings = const {};

  /// Native calls run one at a time, in order.
  Future<void> _queue = Future.value();

  Future<void> _enqueue(Future<void> Function() job, [String stage = 'other']) =>
      _queue = _queue.then((_) => job()).catchError((Object e, StackTrace stack) {
        error = e is DashcamException ? e.code : DashcamErrorCode.unknown;
        analytics?.cameraError(stage, error!.wire);
        FlutterError.reportError(FlutterErrorDetails(exception: e, stack: stack));
        notifyListeners();
      });

  Map<String, Object?> _settingsPayload() => {
        ...setSys.value.toNativeJson(),
        'orientation': setApp.value.orientation.wire,
        'isFontSize': setApp.value.isFontSize.wire,
        'language': _language,
      };

  /// Safe to call again after returning from background.
  Future<void> start() => _enqueue(() async {
        try {
          final settings = _settingsPayload();
          preview = await bridge.initializeCam(settings);
          _sentSettings = settings;
          status = DashcamStatus.ready;
          error = null;
          // The user may have left Home while the camera was opening.
          if (!_homeVisible) await bridge.pausePreview();
        } catch (_) {
          status = DashcamStatus.failed;
          rethrow;
        }
        notifyListeners();
      }, 'init');

  /// Call when the app is no longer on screen.
  void appHidden() => analytics?.appHidden();

  /// Call when the user leaves or returns to the Home tab.
  Future<void> setHomeVisible(bool visible) {
    if (_homeVisible == visible) return Future.value();
    _homeVisible = visible;
    if (!visible && !isRecording) _clearLiveData();
    return _syncPreviewState();
  }

  /// Reads the latest state when its turn comes, so fast tab switching ends
  /// up right.
  Future<void> _syncPreviewState() => _enqueue(() async {
        if (status != DashcamStatus.ready) return; // start() takes care of it
        if (_homeVisible) {
          await bridge.resumePreview();
        } else {
          await bridge.pausePreview(); // ignored by native while recording
        }
      });

  /// Removes what would be stale once the sensors stop.
  void _clearLiveData() {
    _speedAlertTimer?.cancel();
    speedAlert.value = null;
    laneStatus.value = null;
  }

  void setLanguage(String code) {
    _language = code;
    _syncSettings();
  }

  void _syncSettings() {
    if (!setSys.value.speedAlert) {
      _speedAlertTimer?.cancel();
      speedAlert.value = null;
    }
    _enqueue(() async {
      if (status != DashcamStatus.ready) return; // initializeCam() sends everything
      final settings = _settingsPayload();
      if (mapEquals(settings, _sentSettings)) return;
      await bridge.applySettings(settings);
      _sentSettings = settings;
    });
  }

  Future<void> toggleRecording() async {
    if (isBusy || status != DashcamStatus.ready) return;
    isBusy = true;
    error = null;
    notifyListeners();
    await _enqueue(() async {
      if (isRecording) {
        try {
          lastRecordingPath = await bridge.stopRecording();
          analytics?.recordingEnded(EndReason.user);
        } on DashcamException catch (e) {
          // notRecording: native stopped by itself and its event will say why.
          if (e.code != DashcamErrorCode.notRecording) {
            analytics?.recordingEnded(EndReason.stopFailed);
          }
          rethrow;
        } finally {
          // Whatever native answered, this file is no longer being written.
          _setRecording(false);
        }
      } else {
        final path = await recordings.newPath(setSys.value.appName);
        activeRecordingPath = path;
        try {
          hasAudio = await bridge.startRecording(path);
        } catch (_) {
          activeRecordingPath = null;
          rethrow;
        }
        analytics?.recordingStarted(path, setSys.value, hasAudio: hasAudio);
        _setRecording(true);
      }
    }, isRecording ? 'stop' : 'start');
    isBusy = false;
    notifyListeners();
  }

  /// Handles the cabin audio switch. Returns false when only the system
  /// Settings can grant the microphone, so the UI should offer to open them.
  Future<bool> setRecordAudio(bool enabled) async {
    if (!enabled) {
      await _saveRecordAudio(false);
      return true;
    }
    try {
      var permission = await bridge.microphonePermission();
      if (permission == MicrophonePermission.denied) return false;
      if (permission == MicrophonePermission.notDetermined) {
        permission = await bridge.requestMicrophonePermission();
      }
      analytics?.microphonePermission(permission.name);
      await _saveRecordAudio(permission == MicrophonePermission.granted);
    } on DashcamException catch (e) {
      error = e.code;
      notifyListeners();
    }
    return true;
  }

  /// Keeps the user's intent: iOS may restart the app when the permission
  /// changes. If it is still denied, the next initializeCam turns this off.
  Future<void> openMicrophoneSettings() async {
    await _saveRecordAudio(true);
    try {
      await bridge.openAppSettings();
    } on DashcamException catch (e) {
      error = e.code;
      await _saveRecordAudio(false);
      notifyListeners();
    }
  }

  Future<void> _saveRecordAudio(bool value) =>
      setSys.update((s) => s.copyWith(recordAudio: value));

  Future<void> refreshComputeChoice() async {
    try {
      final saved = await _readSavedCompute();
      if (saved == savedCompute) return;
      savedCompute = saved;
      notifyListeners();
    } catch (error, stack) {
      FlutterError.reportError(FlutterErrorDetails(exception: error, stack: stack));
    }
  }

  bool get isTuningCompute => computeTune.value?.state == ComputeTuneState.running;

  // Not queued behind other native calls: cancel must never wait for start.
  Future<void> startComputeTune() async {
    if (isTuningCompute) return;
    computeTune.value = const ComputeTuneProgress(state: ComputeTuneState.running);
    try {
      await bridge.startComputeTune();
    } on DashcamException catch (e) {
      computeTune.value = ComputeTuneProgress(
          state: ComputeTuneState.failed, reason: e.detail ?? e.code.wire);
    }
  }

  /// Native answers with an "aborted" progress event.
  Future<void> cancelComputeTune() async {
    try {
      await bridge.cancelComputeTune();
    } on DashcamException catch (e) {
      error = e.code;
      notifyListeners();
    }
  }

  void _showSpeedAlert(SpeedAlert alert) {
    if (!setSys.value.speedAlert) return; // switched off while in flight
    if (!_homeVisible && !isRecording) return; // arrived after pausing
    analytics?.speedAlert();
    speedAlert.value = alert;
    _speedAlertTimer?.cancel();
    _speedAlertTimer = Timer(speedAlertDuration, () => speedAlert.value = null);
    if (alert.soundAlert) {
      alerts.play(alert.kind == SpeedAlertKind.max ? AlertReason.speedMax : AlertReason.speedMin);
    }
  }

  void _setRecording(bool value) {
    if (isRecording == value) return;
    isRecording = value;
    if (!value) activeRecordingPath = null;
    _ticker?.cancel();
    _stopwatch
      ..stop()
      ..reset();
    elapsed.value = Duration.zero;
    if (value) {
      _stopwatch.start();
      _ticker = Timer.periodic(
        const Duration(milliseconds: 200),
        (_) => elapsed.value = Duration(seconds: _stopwatch.elapsed.inSeconds),
      );
    } else if (!_homeVisible) {
      // Recording ended on another tab (e.g. native stopped it): rest now.
      _clearLiveData();
      _syncPreviewState();
    }
    notifyListeners();
  }

  void _onEvent(CameraEvent event) {
    switch (event) {
      case SafetyAlert(:final reason):
        analytics?.distanceAlert();
        alerts.play(reason);
      case SpeedAlert():
        _showSpeedAlert(event);
      case ComputeTuneProgress():
        computeTune.value = event;
        if (event.state != ComputeTuneState.running) {
          analytics?.computeTune(event.state.name, event.choice);
        }
        if (event.state == ComputeTuneState.done) {
          _tunedThisSession = true;
          notifyListeners();
          refreshComputeChoice(); // show what native just saved
        }
      case LaneStatus():
        laneStatus.value = event;
      case PreviewChanged(preview: final next):
        preview = next;
        notifyListeners();
      case RecordingChanged(isRecording: final value, :final path, :final reason):
        if (path != null) lastRecordingPath = path;
        if (!value) analytics?.recordingEnded(reason);
        _setRecording(value);
      case ViewOrientationChanged():
        break; // consumed by OrientationController
      case MicrophonePermissionChanged(:final permission):
        if (permission == MicrophonePermission.denied && setSys.value.recordAudio) {
          _saveRecordAudio(false);
        }
      case CameraFailure(error: final failure):
        analytics?.cameraError('native', failure.code.wire);
        error = failure.code;
        notifyListeners();
    }
  }

  @override
  void dispose() {
    setSys.removeListener(_syncSettings);
    setApp.removeListener(_syncSettings);
    _ticker?.cancel();
    _speedAlertTimer?.cancel();
    speedAlert.dispose();
    computeTune.dispose();
    _events.cancel();
    bridge.dispose();
    elapsed.dispose();
    laneStatus.dispose();
    super.dispose();
  }
}
