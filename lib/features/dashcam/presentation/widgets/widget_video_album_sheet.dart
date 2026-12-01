import 'dart:io';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import '../services/thumbnail_service.dart';

enum SortOrder { newestFirst, oldestFirst }

class WidgetVideoAlbumSheet extends StatefulWidget {
  final bool isExpanded;
  final VoidCallback onToggleExpand;
  final int quarterTurns;
  final List<FileSystemEntity> videoFiles;
  final Function(File videoFile) onVideoTap;
  final VoidCallback? onVideosChanged;

  const WidgetVideoAlbumSheet({
    super.key,
    required this.isExpanded,
    required this.onToggleExpand,
    required this.quarterTurns,
    required this.videoFiles,
    required this.onVideoTap,
    this.onVideosChanged,
  });

  @override
  State<WidgetVideoAlbumSheet> createState() => _WidgetVideoAlbumSheetState();
}

class _WidgetVideoAlbumSheetState extends State<WidgetVideoAlbumSheet> {
  int _crossAxisCount = 5;
  SortOrder _sortOrder = SortOrder.newestFirst;

  bool _isSelectMode = false;
  final Set<String> _selectedPaths = {};

  void _zoomIn() {
    if (_crossAxisCount > 3) setState(() => _crossAxisCount--);
  }

  void _zoomOut() {
    if (_crossAxisCount < 7) setState(() => _crossAxisCount++);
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
    await Share.shareXFiles(xFiles, text: 'Video từ Dashcam');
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
        await ThumbnailService.deleteVideoWithThumbnail(File(path));
      }
      setState(() {
        _selectedPaths.clear();
        _isSelectMode = false;
      });
      widget.onVideosChanged?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final Map<String, List<File>> groupedVideos = {};
    final validFiles = widget.videoFiles
        .whereType<File>()
        .where((f) => f.path.endsWith('.mp4'))
        .toList();

    validFiles.sort((a, b) {
      final tA = a.statSync().modified;
      final tB = b.statSync().modified;
      return _sortOrder == SortOrder.newestFirst ? tB.compareTo(tA) : tA.compareTo(tB);
    });

    for (var file in validFiles) {
      final stat = file.statSync();
      final groupKey = DateFormat('yyyy-MM-dd').format(stat.modified);
      groupedVideos.putIfAbsent(groupKey, () => []).add(file);
    }

    final hasSelection = _selectedPaths.isNotEmpty;

    return Container(
      color: Colors.white,
      width: double.infinity,
      child: Column(
        children: [
          // HEADER BAR CĂN CHỈNH NÚT SORT CHÍNH GIỮA
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Column(
              children: [
                SizedBox(
                  height: 36,
                  child: Row(
                    children: [
                      // 1. CỘT TRÁI (GALLERY --- SORT --- MŨI TÊN)
                      Expanded(
                        flex: 1,
                        child: Row(
                          children: [
                            const Text(
                              'GALLERY',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Colors.black54,
                                letterSpacing: 0.5,
                              ),
                            ),
                            // Đệm trống bên trái nút Sort
                            const Spacer(flex: 1),
                            // Nút Sort nằm CHÍNH GIỮA GALLERY và Mũi Tên
                            PopupMenuButton<SortOrder>(
                              icon: const Icon(Icons.swap_vert, size: 20, color: Colors.blue),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                              onSelected: (order) => setState(() => _sortOrder = order),
                              itemBuilder: (context) => [
                                const PopupMenuItem(
                                  value: SortOrder.newestFirst,
                                  child: Text('NEWEST FIRST', style: TextStyle(fontSize: 12)),
                                ),
                                const PopupMenuItem(
                                  value: SortOrder.oldestFirst,
                                  child: Text('OLDEST FIRST', style: TextStyle(fontSize: 12)),
                                ),
                              ],
                            ),
                            // Đệm trống bên phải nút Sort bằng đúng bên trái
                            const Spacer(flex: 1),
                          ],
                        ),
                      ),

                      // 2. NÚT MŨI TÊN CỐ ĐỊNH CHÍNH GIỮA MÀN HÌNH
                      InkWell(
                        onTap: widget.onToggleExpand,
                        borderRadius: BorderRadius.circular(16),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                          child: Icon(
                            widget.isExpanded
                                ? Icons.keyboard_arrow_down
                                : Icons.keyboard_arrow_up,
                            color: Colors.black54,
                            size: 22,
                          ),
                        ),
                      ),

                      // 3. CỘT PHẢI (MŨI TÊN --- ZOOM-, ZOOM+ --- SELECT)
                      Expanded(
                        flex: 1,
                        child: Row(
                          children: [
                            // 2 nút Zoom tự động căn đều trong khoảng trống
                            Expanded(
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                                children: [
                                  IconButton(
                                    icon: const Icon(Icons.zoom_out, size: 20, color: Colors.blue),
                                    onPressed: _zoomOut,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.zoom_in, size: 20, color: Colors.blue),
                                    onPressed: _zoomIn,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(),
                                  ),
                                ],
                              ),
                            ),
                            // Nút SELECT cố định ngoài cùng góc phải
                            GestureDetector(
                              onTap: _toggleSelectMode,
                              child: Padding(
                                padding: const EdgeInsets.only(left: 4),
                                child: Text(
                                  _isSelectMode ? 'CANCEL' : 'SELECT',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                    color: _isSelectMode ? Colors.red : Colors.blue,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                // Hàng nút Share / Delete khi ở chế độ SELECT
                if (_isSelectMode)
                  Padding(
                    padding: const EdgeInsets.only(top: 4, bottom: 2),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        IconButton(
                          icon: Icon(
                            Icons.share,
                            size: 20,
                            color: hasSelection ? Colors.blue : Colors.grey[400],
                          ),
                          onPressed: hasSelection ? _shareSelectedVideos : null,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          constraints: const BoxConstraints(),
                        ),
                        const SizedBox(width: 12),
                        IconButton(
                          icon: Icon(
                            Icons.delete,
                            size: 20,
                            color: hasSelection ? Colors.red : Colors.grey[400],
                          ),
                          onPressed: hasSelection ? _deleteSelectedVideos : null,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          constraints: const BoxConstraints(),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),

          // LIST ALBUM THUMBNAILS
          Expanded(
            child: RotatedBox(
              quarterTurns: widget.quarterTurns,
              child: groupedVideos.isEmpty
                  ? const Center(
                child: Text(
                  'Chưa có video hành trình',
                  style: TextStyle(color: Colors.black38, fontSize: 13),
                ),
              )
                  : ListView.builder(
                scrollDirection: Axis.vertical,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                itemCount: groupedVideos.entries.length,
                itemBuilder: (context, entryIndex) {
                  final entry = groupedVideos.entries.elementAt(entryIndex);

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        entry.key,
                        style: const TextStyle(
                          color: Colors.black87,
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 6),
                      GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: _crossAxisCount,
                          crossAxisSpacing: 8,
                          mainAxisSpacing: 8,
                          childAspectRatio: 1.1,
                        ),
                        itemCount: entry.value.length,
                        itemBuilder: (context, index) {
                          final file = entry.value[index];
                          final isSelected = _selectedPaths.contains(file.path);

                          return _WidgetVideoTile(
                            file: file,
                            isSelectMode: _isSelectMode,
                            isSelected: isSelected,
                            onTap: () {
                              if (_isSelectMode) {
                                _toggleVideoSelection(file);
                              } else {
                                widget.onVideoTap(file);
                              }
                            },
                          );
                        },
                      ),
                      const SizedBox(height: 12),
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _WidgetVideoTile extends StatelessWidget {
  final File file;
  final bool isSelectMode;
  final bool isSelected;
  final VoidCallback onTap;

  const _WidgetVideoTile({
    required this.file,
    required this.isSelectMode,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final timeStr = DateFormat('HH:mm').format(file.statSync().modified);

    return GestureDetector(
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
              future: ThumbnailService.getOrCreateThumbnail(file),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.done && snapshot.hasData) {
                  return Image.file(snapshot.data!, fit: BoxFit.cover);
                }
                return Container(color: Colors.grey[300]);
              },
            ),
            Container(
              color: isSelected ? Colors.blue.withOpacity(0.3) : Colors.black26,
              padding: const EdgeInsets.all(2),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!isSelectMode)
                        const Icon(Icons.play_circle_fill, color: Colors.white, size: 20),
                      const SizedBox(height: 1),
                      Text(
                        timeStr,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          shadows: [Shadow(color: Colors.black, blurRadius: 4)],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (isSelectMode)
              Positioned(
                top: 4,
                right: 4,
                child: Container(
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white,
                  ),
                  child: Icon(
                    isSelected ? Icons.check_circle : Icons.radio_button_unchecked,
                    color: isSelected ? Colors.blue : Colors.grey,
                    size: 16,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}