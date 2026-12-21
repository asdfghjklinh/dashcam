import 'dart:io';
import 'package:audioplayers/audioplayers.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum SoundSourceType {
  preset,     // Danh sách âm thanh có sẵn trong app (assets)
  customFile, // File âm thanh người dùng chọn từ bộ nhớ máy
}

class PresetSound {
  final String id;
  final String label;
  final String assetPath;

  const PresetSound({
    required this.id,
    required this.label,
    required this.assetPath,
  });
}

class SoundConfig {
  final SoundSourceType sourceType;
  final String presetId;
  final String? customFilePath;
  final int repeatCount;
  final Duration repeatGap;
  final Duration cooldown;

  const SoundConfig({
    this.sourceType = SoundSourceType.preset,
    this.presetId = 'pip_pip',
    this.customFilePath,
    this.repeatCount = 2,
    this.repeatGap = const Duration(milliseconds: 180),
    this.cooldown = const Duration(milliseconds: 1100),
  });

  SoundConfig copyWith({
    SoundSourceType? sourceType,
    String? presetId,
    String? customFilePath,
    int? repeatCount,
    Duration? repeatGap,
    Duration? cooldown,
  }) {
    return SoundConfig(
      sourceType: sourceType ?? this.sourceType,
      presetId: presetId ?? this.presetId,
      customFilePath: customFilePath ?? this.customFilePath,
      repeatCount: repeatCount ?? this.repeatCount,
      repeatGap: repeatGap ?? this.repeatGap,
      cooldown: cooldown ?? this.cooldown,
    );
  }
}

class SafetyAlertPayload {
  final double distance;
  final String unit;
  final String reason; // 'distance' | 'ttc'
  final double laneConfidence; // 0..100
  final bool soundAlert;

  const SafetyAlertPayload({
    required this.distance,
    required this.unit,
    required this.reason,
    required this.laneConfidence,
    required this.soundAlert,
  });

  factory SafetyAlertPayload.fromMap(Map<dynamic, dynamic> map) {
    return SafetyAlertPayload(
      distance: (map['distance'] as num?)?.toDouble() ?? 0.0,
      unit: map['unit'] as String? ?? 'm',
      reason: map['reason'] as String? ?? 'distance',
      laneConfidence: (map['laneConfidence'] as num?)?.toDouble() ?? 0.0,
      soundAlert: map['soundAlert'] as bool? ?? true,
    );
  }
}

class SoundManager {
  static const String _prefSourceTypeKey = 'sound_manager_source_type';
  static const String _prefPresetIdKey = 'sound_manager_preset_id';
  static const String _prefCustomPathKey = 'sound_manager_custom_file_path';

  static const List<PresetSound> presetSounds = [
    PresetSound(id: 'pip_pip', label: 'Píp píp (lệch làn)', assetPath: 'sounds/pip_pip.wav'),
    PresetSound(id: 'chime', label: 'Chuông nhẹ', assetPath: 'sounds/chime.wav'),
    PresetSound(id: 'radar', label: 'Radar', assetPath: 'sounds/radar.wav'),
  ];

  final AudioPlayer _player = AudioPlayer();
  SharedPreferences? _prefs;
  SoundConfig _config = const SoundConfig();

  DateTime _lastPlayAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _playToken = 0;
  bool _isDisposed = false;

  SoundConfig get config => _config;

  /// Nạp cấu hình từ SharedPreferences; nếu thiếu hoặc file ngoài mất -> fallback về pip_pip
  Future<void> initialize() async {
    await _player.setReleaseMode(ReleaseMode.stop);
    await _player.setPlayerMode(PlayerMode.lowLatency);

    _prefs = await SharedPreferences.getInstance();
    await _loadAndValidateSavedConfig();
  }

  Future<void> _loadAndValidateSavedConfig() async {
    final prefs = _prefs;
    if (prefs == null) return;

    final rawType = prefs.getString(_prefSourceTypeKey);
    final savedPresetId = prefs.getString(_prefPresetIdKey) ?? 'pip_pip';
    final validPresetId = presetSounds.any((s) => s.id == savedPresetId)
        ? savedPresetId
        : 'pip_pip';
    final savedCustomPath = prefs.getString(_prefCustomPathKey);

    if (rawType == SoundSourceType.customFile.name) {
      final path = savedCustomPath?.trim();
      if (path != null && path.isNotEmpty && await File(path).exists()) {
        _config = _config.copyWith(
          sourceType: SoundSourceType.customFile,
          presetId: validPresetId,
          customFilePath: path,
        );
        return;
      }

      // File bộ nhớ ngoài không còn tồn tại -> fallback về píp píp mặc định và cập nhật prefs
      await resetToDefaultPipPip();
      return;
    }

    _config = _config.copyWith(
      sourceType: SoundSourceType.preset,
      presetId: validPresetId,
      customFilePath: savedCustomPath,
    );

    if (rawType == null) {
      await _persistConfig();
    }
  }

  Future<void> selectPreset(String presetId) async {
    final exists = presetSounds.any((item) => item.id == presetId);
    final resolvedId = exists ? presetId : 'pip_pip';

    _config = _config.copyWith(
      sourceType: SoundSourceType.preset,
      presetId: resolvedId,
    );
    await _persistConfig();
  }

  Future<bool> selectCustomFile(String filePath) async {
    final trimmed = filePath.trim();
    if (trimmed.isEmpty || !await File(trimmed).exists()) {
      return false;
    }

    _config = _config.copyWith(
      sourceType: SoundSourceType.customFile,
      customFilePath: trimmed,
    );
    await _persistConfig();
    return true;
  }

  Future<void> resetToDefaultPipPip() async {
    _config = _config.copyWith(
      sourceType: SoundSourceType.preset,
      presetId: 'pip_pip',
      customFilePath: null,
    );
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    _prefs = prefs;
    await prefs.setString(_prefSourceTypeKey, SoundSourceType.preset.name);
    await prefs.setString(_prefPresetIdKey, 'pip_pip');
    await prefs.remove(_prefCustomPathKey);
  }

  Future<void> _persistConfig() async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    _prefs = prefs;

    await prefs.setString(_prefSourceTypeKey, _config.sourceType.name);
    await prefs.setString(_prefPresetIdKey, _config.presetId);

    final customPath = _config.customFilePath;
    if (customPath != null && customPath.isNotEmpty) {
      await prefs.setString(_prefCustomPathKey, customPath);
    } else {
      await prefs.remove(_prefCustomPathKey);
    }
  }

  /// Phát âm thanh cấu hình hiện tại (mặc định píp píp 2 nhịp, có chống spam)
  Future<void> play() async {
    if (_isDisposed) return;

    final now = DateTime.now();
    if (now.difference(_lastPlayAt) < _config.cooldown) {
      return;
    }
    _lastPlayAt = now;

    final token = ++_playToken;
    final count = _config.repeatCount.clamp(1, 5);

    try {
      for (int i = 0; i < count; i++) {
        if (_isDisposed || token != _playToken) return;
        await _playOnce();
        if (i < count - 1) {
          await Future.delayed(_config.repeatGap);
        }
      }
    } catch (_) {}
  }

  /// Nghe thử ở màn hình Cài đặt (bỏ qua cooldown)
  Future<void> preview() async {
    if (_isDisposed) return;
    final token = ++_playToken;
    try {
      await _playOnce();
      if (_isDisposed || token != _playToken) return;
      final isDefaultPipPip =
          _config.sourceType == SoundSourceType.preset && _config.presetId == 'pip_pip';
      if (isDefaultPipPip) {
        await Future.delayed(_config.repeatGap);
        if (_isDisposed || token != _playToken) return;
        await _playOnce();
      }
    } catch (_) {}
  }

  Future<void> _playOnce() async {
    await _player.stop();

    if (_config.sourceType == SoundSourceType.customFile) {
      final path = _config.customFilePath;
      if (path != null && path.isNotEmpty && File(path).existsSync()) {
        await _player.play(DeviceFileSource(path));
        return;
      }
      // Nếu file bị xóa giữa chừng khi đang chạy app -> tự fallback về píp píp
      await resetToDefaultPipPip();
    }

    final preset = presetSounds.firstWhere(
          (item) => item.id == _config.presetId,
      orElse: () => presetSounds.first,
    );
    await _player.play(AssetSource(preset.assetPath));
  }

  Future<void> dispose() async {
    _isDisposed = true;
    _playToken++;
    await _player.stop();
    await _player.dispose();
  }
}
