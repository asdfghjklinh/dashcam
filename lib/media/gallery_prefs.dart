import 'package:app_kit/app_kit.dart';
import 'package:flutter/foundation.dart';

/// How the user left the Gallery.
@immutable
class GalleryPrefs {
  const GalleryPrefs({
    this.tileSize = defaultTileSize,
    this.newestFirst = true,
    this.confirmDelete = true,
  });

  /// Side of a square thumbnail, in logical pixels.
  static const minTileSize = 30;
  static const maxTileSize = 200;
  static const tileStep = 5;
  static const defaultTileSize = 125;

  /// Nearest allowed size.
  static int snap(num size) =>
      ((size / tileStep).round() * tileStep).clamp(minTileSize, maxTileSize);

  factory GalleryPrefs.fromJson(Map<String, Object?> json) {
    final size = json['tileSize'];
    return GalleryPrefs(
      tileSize: size is num ? snap(size) : defaultTileSize,
      newestFirst: boolFromJson(json['newestFirst'], true),
      confirmDelete: boolFromJson(json['confirmDelete'], true),
    );
  }

  final int tileSize;
  final bool newestFirst;
  final bool confirmDelete;

  bool get canZoomIn => tileSize < maxTileSize;
  bool get canZoomOut => tileSize > minTileSize;

  Map<String, Object?> toJson() => {
        'tileSize': tileSize,
        'newestFirst': newestFirst,
        'confirmDelete': confirmDelete,
      };

  GalleryPrefs copyWith({int? tileSize, bool? newestFirst, bool? confirmDelete}) => GalleryPrefs(
        tileSize: tileSize == null ? this.tileSize : snap(tileSize),
        newestFirst: newestFirst ?? this.newestFirst,
        confirmDelete: confirmDelete ?? this.confirmDelete,
      );

  static SettingsController<GalleryPrefs> controller() => SettingsController<GalleryPrefs>(
        storageKey: 'set_gallery',
        defaults: const GalleryPrefs(),
        fromJson: GalleryPrefs.fromJson,
        toJson: (value) => value.toJson(),
      );
}
