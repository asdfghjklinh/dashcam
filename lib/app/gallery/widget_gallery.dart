// File: lib/app/gallery/widget_gallery.dart

import 'dart:io';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import 'package:dashcam/core_link/z_debug/debug_screen.dart';
import 'package:dashcam/core_link/z_debug/debug_provider.dart';
import 'package:dashcam/app/settings/provider_settings.dart';
import 'package:dashcam/core_link/services/service_mng_thumbnail.dart';

class WidgetGallery extends StatefulWidget {
  final List<FileSystemEntity> videoFiles;
  final Function(File videoFile) onVideoTap;
  final VoidCallback? onVideosChanged;

  const WidgetGallery({
    super.key,
    required this.videoFiles,
    required this.onVideoTap,
    this.onVideosChanged,
  });

  @override
  State<WidgetGallery> createState() => _WidgetGalleryState();
}

class _WidgetGalleryState extends State<WidgetGallery> {
  bool _isSelectMode = false;
  final Set<String> _selectedPaths = {};

  final double minThumbSize = ProviderSettings.thumbSizeMin;
  final double maxThumbSize = ProviderSettings.thumbSizeMax;

  void _zoomIn(ProviderSettings settings) {
    if (settings.thumbnailSize < maxThumbSize) {
      settings.increaseThumbnailSize();
    }
  }

  void _zoomOut(ProviderSettings settings) {
    if (settings.thumbnailSize > minThumbSize) {
      settings.decreaseThumbnailSize();
    }
  }

  void _toggleSelectMode() {
    setState(() {
      _isSelectMode = !_isSelectMode;
      _selectedPaths.clear();
    });
  }

  void _toggleVideoSelection(File file) {
    setState(() {
      if (_selectedPaths.contains(file.path)) {
        _selectedPaths.remove(file.path);
      } else {
        _selectedPaths.add(file.path);
      }
    });
  }

  Future<void> _shareSelectedVideos() async {
    if (_selectedPaths.isEmpty) return;
    final xFiles = _selectedPaths.map((path) => XFile(path)).toList();

    await SharePlus.instance.share(
      ShareParams(
        files: xFiles,
        text: 'Video từ Dashcam',
      ),
    );
  }

  Future<void> _deleteSelectedVideos() async {
    if (_selectedPaths.isEmpty) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Xác nhận xóa'),
        content: Text('Bạn có muốn xóa ${_selectedPaths.length} video đã chọn?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('HỦY'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('XÓA', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      for (var path in _selectedPaths) {
        await ServiceMngThumbnail.deleteVideoWithThumbnail(File(path));
      }
      setState(() {
        _selectedPaths.clear();
        _isSelectMode = false;
      });
      widget.onVideosChanged?.call();
    }
  }

  int _calculateItemsPerRow({
    required double usableWidth,
    required double thumbSize,
    required double spacing,
  }) {
    if (usableWidth <= thumbSize) return 1;
    int count = ((usableWidth + spacing) / (thumbSize + spacing)).floor();
    if (count < 1) count = 1;
    // Đảm bảo tổng chiều rộng (kể cả spacing giữa các item) không bao giờ vượt usableWidth
    while (count > 1 && (count * thumbSize + (count - 1) * spacing) > usableWidth + 0.01) {
      count--;
    }
    return count;
  }

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.of(context);
    final double thumbSize = settings.thumbnailSize.clamp(
      minThumbSize,
      maxThumbSize,
    );
    const double spacing = 8.0;

    final Map<String, List<File>> groupedVideos = {};
    final validFiles = widget.videoFiles
        .whereType<File>()
        .where((f) => f.path.endsWith('.mp4'))
        .toList();

    validFiles.sort((a, b) {
      final tA = a.statSync().modified;
      final tB = b.statSync().modified;
      return settings.sortOrder == SortOrder.newestFirst ? tB.compareTo(tA) : tA.compareTo(tB);
    });

    for (var file in validFiles) {
      final stat = file.statSync();
      final groupKey = DateFormat('yyyy-MM-dd').format(stat.modified);
      groupedVideos.putIfAbsent(groupKey, () => []).add(file);
    }

    final hasSelection = _selectedPaths.isNotEmpty;

    return Container(
      color: Colors.white,
      // width: double.infinity,
      child: Column(
        children: [
          Row(
            children: [
              IconButton(
                icon: Icon(Icons.zoom_out, size: 20,
                  color: thumbSize > minThumbSize ? Colors.blue : Colors.grey[400],
                ),
                onPressed: thumbSize > minThumbSize ? () => _zoomOut(settings) : null,
              ),
              IconButton(
                icon: Icon(Icons.zoom_in, size: 20,
                  color: thumbSize < maxThumbSize ? Colors.blue : Colors.grey[400],
                ),
                onPressed: thumbSize < maxThumbSize ? () => _zoomIn(settings) : null,
              ),
              const Spacer(),

              GestureDetector(
                onTap: _toggleSelectMode,
                child: Text(
                  _isSelectMode ? 'CANCEL' : 'SELECT',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: _isSelectMode ? Colors.red : Colors.blue,
                  ),
                ),
              ),

              PopupMenuButton<SortOrder>(
                icon: const Icon(Icons.swap_vert, size: 20, color: Colors.blue),
                onSelected: (order) => settings.setSortOrder(order),
                itemBuilder: (context) => [
                  PopupMenuItem(
                    value: SortOrder.newestFirst,
                    child: Text('NEWEST FIRST',
                        style: TextStyle(fontSize: 12,
                            color: settings.sortOrder == SortOrder.newestFirst ? Colors.blue : Colors.grey
                        )
                    ),
                  ),
                  PopupMenuItem(
                    value: SortOrder.oldestFirst,
                    child: Text('OLDEST FIRST',
                        style: TextStyle(fontSize: 12,
                            color: settings.sortOrder == SortOrder.oldestFirst ? Colors.blue : Colors.grey
                        )
                    ),
                  ),
                ],
              ),

            ],
          ),

          // Hàng nút Share / Delete khi ở chế độ SELECT
          if (_isSelectMode)
            Row(
              children: [
                IconButton(
                  icon: Icon(Icons.share, size: 20,
                    color: hasSelection ? Colors.blue : Colors.grey[400],
                  ),
                  onPressed: hasSelection ? _shareSelectedVideos : null,
                ),
                const Spacer(),
                IconButton(
                  icon: Icon(Icons.delete, size: 20,
                    color: hasSelection ? Colors.red : Colors.grey[400],
                  ),
                  onPressed: hasSelection ? _deleteSelectedVideos : null,
                ),
              ],
            ),

          Expanded(
            child: groupedVideos.isEmpty
                ? const Center(
              child: Text('Chưa có video',
                style: TextStyle(color: Colors.black38, fontSize: 13),
              ),
            )
                : LayoutBuilder(
              builder: (context, constraints) {
                const double horizontalPadding = 12.0;
                final double usableWidth = (constraints.maxWidth - horizontalPadding * 2)
                    .clamp(thumbSize, double.infinity);

                final int itemsPerRow = _calculateItemsPerRow(
                  usableWidth: usableWidth,
                  thumbSize: thumbSize,
                  spacing: spacing,
                );

                return ListView.builder(
                  scrollDirection: Axis.vertical,
                  padding: const EdgeInsets.symmetric(
                    horizontal: horizontalPadding,
                    vertical: 4,
                  ),
                  itemCount: groupedVideos.entries.length,
                  itemBuilder: (context, entryIndex) {
                    final entry = groupedVideos.entries.elementAt(entryIndex);
                    final filesInGroup = entry.value;

                    final List<List<File>> rows = [];
                    for (int i = 0; i < filesInGroup.length; i += itemsPerRow) {
                      rows.add(
                        filesInGroup.sublist(
                          i, (i + itemsPerRow).clamp(0, filesInGroup.length),
                        ),
                      );
                    }

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start, // Để tiêu đề ngày tháng ở bên trái
                      children: [
                        Text(
                          entry.key,
                          style: const TextStyle(
                            color: Colors.black87,
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                          ),
                        ),
                        const SizedBox(height: 6), // Để tách ngày tháng và video ra
                        ...rows.map((rowFiles) {
                          return Padding(
                            padding: const EdgeInsets.only(bottom: spacing),
                            child: Row(
                              children: [
                                for (int i = 0; i < rowFiles.length; i++) ...[
                                  if (i > 0) const SizedBox(width: spacing),
                                  _WidgetVideoTile(
                                    file: rowFiles[i],
                                    size: thumbSize,
                                    isSelectMode: _isSelectMode,
                                    isSelected: _selectedPaths.contains(rowFiles[i].path),
                                    onTap: () {
                                      if (_isSelectMode) {
                                        _toggleVideoSelection(rowFiles[i]);
                                      } else {
                                        widget.onVideoTap(rowFiles[i]);
                                      }
                                    },
                                  ),
                                ],
                              ],
                            ),
                          );
                        }),
                        const SizedBox(height: 12), // Để tách 2 ngày ra riêng
                      ],
                    );
                  },
                );
              },
            ),
          ),
          if (kDebugLogFile)
            const Flexible(
              child: SingleChildScrollView(
                child: ZDebugSection(maxHeight: 220),
              ),
            ),
        ],
      ),
    );
  }
}

class _WidgetVideoTile extends StatelessWidget {
  final File file;
  final double size;
  final bool isSelectMode;
  final bool isSelected;
  final VoidCallback onTap;

  const _WidgetVideoTile({
    required this.file,
    required this.size,
    required this.isSelectMode,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final timeStr = DateFormat('HH:mm').format(file.statSync().modified);
    final double iconSize = (size * 0.28).clamp(12.0, 24.0);
    final double fontSize = (size * 0.14).clamp(8.0, 12.0);

    // Kích thước khung cố định (width == height == size) để đồng nhất khi dọc lẫn xoay ngang
    return SizedBox(
      width: size,
      height: size,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            color: Colors.black12,
            borderRadius: BorderRadius.circular(8),
            border: isSelected ? Border.all(color: Colors.blue, width: 2) : null,
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              FutureBuilder<File?>(
                future: ServiceMngThumbnail.getOrCreateThumbnail(file),
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.done && snapshot.hasData) {
                    return Image.file(snapshot.data!, fit: BoxFit.cover);
                  }
                  return Container(color: Colors.grey[300]); // Không tạo được thumbnail?
                },
              ),
              Container(
                color: isSelected ? Colors.blue.withValues(alpha: 0.3) : Colors.black26,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    children: [
                      if (!isSelectMode)
                        Icon(Icons.play_circle,
                          color: Colors.white,
                          size: iconSize,
                        ),
                      const SizedBox(height: 1),
                      Text(
                        timeStr,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: fontSize,
                          fontWeight: FontWeight.bold,
                          shadows: const [Shadow(color: Colors.black, blurRadius: 4)],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (isSelectMode)
                Positioned(
                  bottom: 4,
                  right: 4,
                  child: Icon(
                    isSelected ? Icons.check_circle_sharp : Icons.radio_button_unchecked,
                    color: isSelected ? Colors.blue : Colors.grey,
                    size: 16,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}