import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:z_debug/debug_provider.dart';

import 'camera_bridge.dart';

/// Replace with your existing sound code by implementing this interface.
abstract interface class AlertPlayer {
  Future<void> play(AlertReason reason);
}

class AssetAlertPlayer implements AlertPlayer {
  AssetAlertPlayer({this.cooldown = const Duration(seconds: 2)});

  static const _sounds = {
    AlertReason.distance: 'sounds/V3_01_Distance_Warm_Urgent.wav',
    AlertReason.ttc: 'sounds/V3_02_CutIn_Sharp_Dynamic.wav',
    AlertReason.speedMax: 'sounds/V2_03_Lane_Dual_Harmonic.wav',
    AlertReason.speedMin: 'sounds/V2_04_Speed_Soft_Pulse.wav',
  };
  static const _fallback = 'sounds/alert_default.wav';

  final Duration cooldown;
  final Map<AlertReason, DateTime> _lastPlayed = {};
  AudioPlayer? _player;

  Future<AudioPlayer> _ensurePlayer() async {
    final existing = _player;
    if (existing != null) return existing;
    final player = AudioPlayer();
    // Same category and options as native uses while recording, so playing an
    // alert never cuts off the microphone.
    await player.setAudioContext(AudioContext(
      iOS: AudioContextIOS(
        category: AVAudioSessionCategory.playAndRecord,
        options: {
          AVAudioSessionOptions.mixWithOthers,
          AVAudioSessionOptions.defaultToSpeaker,
          AVAudioSessionOptions.allowBluetoothA2DP,
        },
      ),
      android: AudioContextAndroid(
        contentType: AndroidContentType.sonification,
        usageType: AndroidUsageType.assistanceNavigationGuidance,
        audioFocus: AndroidAudioFocus.gainTransientMayDuck,
      ),
    ));
    return _player = player;
  }

  @override
  Future<void> play(AlertReason reason) async {
    final now = DateTime.now();
    final last = _lastPlayed[reason];
    if (last != null && now.difference(last) < cooldown) return;
    _lastPlayed[reason] = now;

    try {
      final player = await _ensurePlayer();
      await player.stop();
      try {
        await player.play(AssetSource(_sounds[reason] ?? _fallback));
      } catch (_) {
        await player.play(AssetSource(_fallback)); // sound file not added
      }
    } catch (error, stack) {
      FlutterError.reportError(FlutterErrorDetails(exception: error, stack: stack));
    }
  }
}
