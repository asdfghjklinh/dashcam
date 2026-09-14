import 'dart:io';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class WidgetVideoAlbumSheet extends StatelessWidget {
  final bool isExpanded;
  final VoidCallback onToggleExpand;
  final int quarterTurns;
  final List<FileSystemEntity> videoFiles;
  final Function(File videoFile) onVideoTap;

  const WidgetVideoAlbumSheet({
    super.key,
    required this.isExpanded,
    required this.onToggleExpand,
    required this.quarterTurns,
    required this.videoFiles,
    required this.onVideoTap,
  });

  @override
  Widget build(BuildContext context) {
    final Map<String, List<File>> groupedVideos = {};
    for (var entity in videoFiles) {
      if (entity is File && entity.path.endsWith('.mp4')) {
        final stat = entity.statSync();
        final groupKey = DateFormat('yyyy-MM-dd').format(stat.modified);
        groupedVideos.putIfAbsent(groupKey, () => []).add(entity);
      }
    }

    final isLandscape = quarterTurns != 0;
    final crossAxisCount = isLandscape ? 3 : 5;

    return Container(
      color: Colors.white,
      width: double.infinity,
      child: Column(
        children: [
          // Nút mũi tên CỐ ĐỊNH ở cạnh ranh giới, không bị xoay theo RotatedBox
          InkWell(
            onTap: onToggleExpand,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 6),
              alignment: Alignment.center,
              child: Icon(
                isExpanded ? Icons.keyboard_arrow_down : Icons.keyboard_arrow_up,
                color: Colors.black54,
                size: 22,
              ),
            ),
          ),

          // Chỉ xoay danh sách Video & Text ngày tháng
          Expanded(
            child: RotatedBox(
              quarterTurns: quarterTurns,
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
                          crossAxisCount: crossAxisCount,
                          crossAxisSpacing: 8,
                          mainAxisSpacing: 8,
                          childAspectRatio: 1.1,
                        ),
                        itemCount: entry.value.length,
                        itemBuilder: (context, index) {
                          final file = entry.value[index];
                          final timeStr = DateFormat('HH:mm').format(file.statSync().modified);

                          return GestureDetector(
                            onTap: () => onVideoTap(file),
                            child: Container(
                              decoration: BoxDecoration(
                                color: Colors.grey[200],
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Icon(Icons.play_circle_fill, color: Colors.black54, size: 20),
                                  const SizedBox(height: 2),
                                  Text(
                                    timeStr,
                                    style: const TextStyle(color: Colors.black87, fontSize: 10),
                                  ),
                                ],
                              ),
                            ),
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