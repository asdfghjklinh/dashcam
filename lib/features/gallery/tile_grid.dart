import 'dart:math' as math;

import 'package:flutter/rendering.dart';

/// Square tiles of exactly [size], as many per row as fit, centred.
class FixedTileGrid extends SliverGridDelegate {
  const FixedTileGrid(this.size, {this.spacing = 2});

  final double size;
  final double spacing;

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) {
    final width = constraints.crossAxisExtent;
    final count = math.max(1, (width + spacing) ~/ (size + spacing));
    final side = math.min(size, width);
    final used = count * side + (count - 1) * spacing;
    return _CentredLayout(
      inset: (width - used) / 2,
      crossAxisCount: count,
      mainAxisStride: side + spacing,
      crossAxisStride: side + spacing,
      childMainAxisExtent: side,
      childCrossAxisExtent: side,
      reverseCrossAxis: axisDirectionIsReversed(constraints.crossAxisDirection),
    );
  }

  @override
  bool shouldRelayout(FixedTileGrid old) => old.size != size || old.spacing != spacing;
}

class _CentredLayout extends SliverGridRegularTileLayout {
  const _CentredLayout({
    required this.inset,
    required super.crossAxisCount,
    required super.mainAxisStride,
    required super.crossAxisStride,
    required super.childMainAxisExtent,
    required super.childCrossAxisExtent,
    required super.reverseCrossAxis,
  });

  final double inset;

  @override
  SliverGridGeometry getGeometryForChildIndex(int index) {
    final tile = super.getGeometryForChildIndex(index);
    return SliverGridGeometry(
      scrollOffset: tile.scrollOffset,
      crossAxisOffset: tile.crossAxisOffset + inset,
      mainAxisExtent: tile.mainAxisExtent,
      crossAxisExtent: tile.crossAxisExtent,
    );
  }
}
