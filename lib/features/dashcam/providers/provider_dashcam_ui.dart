// File: lib/features/dashcam/providers/provider_dashcam_ui.dart

import 'package:flutter/material.dart';

class ProviderDashcamUI extends ChangeNotifier {
  bool _isAlbumExpanded = false;
  bool _isRecording = false;
  int? _textureId;

  bool get isAlbumExpanded => _isAlbumExpanded;
  bool get isRecording => _isRecording;
  int? get textureId => _textureId;

  void setTextureId(int? id) {
    _textureId = id;
    notifyListeners();
  }

  void toggleAlbumExpand() {
    _isAlbumExpanded = !_isAlbumExpanded;
    notifyListeners();
  }

  void setRecording(bool recording) {
    _isRecording = recording;
    notifyListeners();
  }
}