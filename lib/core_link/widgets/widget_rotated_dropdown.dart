// File: lib/core_link/widgets/widget_rotated_dropdown.dart

import 'package:dashcam/core_link/services/service_mng_orientation.dart';
import 'package:flutter/material.dart';

class WidgetRotatedDropdown<T> extends StatelessWidget {
  final T value;
  final List<T> items;
  final String Function(T) labelBuilder;
  final ValueChanged<T> onChanged;

  const WidgetRotatedDropdown({
    super.key,
    required this.value,
    required this.items,
    required this.labelBuilder,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final quarterTurns = OrientationScope.of(context).quarterTurns;
    return PopupMenuButton<T>(
      initialValue: value,
      onSelected: onChanged,
      color: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      // Khi xoay ngang, PopupMenuButton mặc định xếp item từ trên xuống theo Overlay gốc.
      // Dùng 1 PopupMenuItem duy nhất chứa danh sách xoay đồng bộ giúp toàn bộ menu xoay đúng trục nhìn.
      itemBuilder: (menuContext) => [
        PopupMenuItem<T>(
          enabled: false,
          padding: EdgeInsets.zero,
          child: RotatedBox(
            quarterTurns: quarterTurns,
            child: IntrinsicWidth(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: items.map((item) {
                  final isSelected = item == value;
                  return InkWell(
                    onTap: () => Navigator.pop(menuContext, item),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            labelBuilder(item),
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                              color: isSelected ? Colors.deepPurple : Colors.black87,
                            ),
                          ),
                          if (isSelected) ...[
                            const SizedBox(width: 12),
                            const Icon(Icons.check, size: 18, color: Colors.deepPurple),
                          ],
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
        ),
      ],
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            labelBuilder(value),
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: Colors.black87,
            ),
          ),
          const SizedBox(width: 4),
          const Icon(Icons.arrow_drop_down, color: Colors.black54),
        ],
      ),
    );
  }
}