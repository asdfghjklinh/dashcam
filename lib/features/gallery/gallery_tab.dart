import 'package:app_kit/app_kit.dart';
import 'package:cupertino_ui/cupertino_ui.dart';

import '../../dashcam/dashcam_controller.dart';
import '../../media/gallery_prefs.dart';
import '../../media/video_item.dart';
import '../../media/video_library.dart';
import 'format.dart';
import 'gallery_actions.dart';
import 'tile_grid.dart';
import 'video_tile.dart';
import 'video_viewer.dart';

/// Recorded videos grouped by day. The shell already rotates this content.
class GalleryTab extends StatefulWidget {
  const GalleryTab({
    super.key,
    required this.library,
    required this.prefs,
    required this.orientation,
    required this.dashcam,
  });

  final VideoLibrary library;
  final SettingsController<GalleryPrefs> prefs;
  final ValueNotifier<ViewOrientation> orientation;
  final DashcamController dashcam;

  @override
  State<GalleryTab> createState() => _GalleryTabState();
}

class _GalleryTabState extends State<GalleryTab> {
  bool _selecting = false;
  final Set<String> _selected = {};
  late bool _wasRecording = widget.dashcam.isRecording;

  /// Fingers on the grid, for pinch zoom. A Listener is used because a scale
  /// recognizer would fight the scroll view for the gesture.
  final Map<int, Offset> _pointers = {};
  double? _pinchStart;
  int _pinchStartSize = GalleryPrefs.defaultTileSize;

  late final GalleryActions _actions = GalleryActions(
    library: widget.library,
    prefs: widget.prefs,
    orientation: widget.orientation,
  );

  @override
  void initState() {
    super.initState();
    widget.dashcam.addListener(_onDashcam);
    widget.library.refresh();
  }

  @override
  void dispose() {
    widget.dashcam.removeListener(_onDashcam);
    super.dispose();
  }

  /// A finished recording must show up without leaving the tab.
  void _onDashcam() {
    if (widget.dashcam.isRecording == _wasRecording) return;
    _wasRecording = widget.dashcam.isRecording;
    widget.library.refresh();
  }

  void _setTileSize(int size) {
    if (GalleryPrefs.snap(size) == widget.prefs.value.tileSize) return;
    widget.prefs.update((p) => p.copyWith(tileSize: size));
  }

  void _zoom(int steps) =>
      _setTileSize(widget.prefs.value.tileSize + steps * GalleryPrefs.tileStep);

  void _setSelecting(bool value) => setState(() {
        _selecting = value;
        _selected.clear();
      });

  List<VideoItem> get _selectedItems =>
      widget.library.items.where((i) => _selected.contains(i.name)).toList();

  Future<void> _deleteSelected() async {
    final deleted = await _actions.delete(context, _selectedItems);
    if (deleted && mounted) _setSelecting(false);
  }

  Future<void> _pickSort(BuildContext anchor) async {
    final picked = await showPopupMenu<bool>(
      context: anchor,
      orientation: widget.orientation,
      options: const [true, false],
      selected: widget.prefs.value.newestFirst,
      labelOf: (newest) => context.tr(newest ? 'gallery.newest' : 'gallery.oldest'),
    );
    if (picked != null) await widget.prefs.update((p) => p.copyWith(newestFirst: picked));
  }

  void _open(List<VideoItem> ordered, VideoItem item) {
    openVideoViewer(
      context,
      actions: _actions,
      items: ordered,
      initialIndex: ordered.indexWhere((i) => i.name == item.name),
      // While recording, playback would be picked up by the microphone.
      startMuted: widget.dashcam.isRecording,
    );
  }

  void _pointerDown(PointerDownEvent e) {
    setState(() {
      _pointers[e.pointer] = e.localPosition;
      _pinchStart = null;
    });
  }

  void _pointerMove(PointerMoveEvent e) {
    _pointers[e.pointer] = e.localPosition;
    if (_pointers.length != 2) return;
    final points = _pointers.values.toList();
    final distance = (points[0] - points[1]).distance;
    if (distance <= 0) return;
    if (_pinchStart == null) {
      _pinchStart = distance;
      _pinchStartSize = widget.prefs.value.tileSize;
      return;
    }
    // Tiles follow the fingers, snapped to the step.
    _setTileSize(GalleryPrefs.snap(_pinchStartSize * distance / _pinchStart!));
  }

  void _pointerEnd(PointerEvent e) {
    setState(() {
      _pointers.remove(e.pointer);
      _pinchStart = null;
    });
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        bottom: false,
        child: ListenableBuilder(
          listenable: Listenable.merge([widget.library, widget.prefs]),
          builder: (context, _) {
            _selected.retainAll(widget.library.items.map((i) => i.name).toSet());
            final groups = groupByDay(
              widget.library.items,
              newestFirst: widget.prefs.value.newestFirst,
            );
            return Column(
              children: [
                _toolbar(context),
                Expanded(child: _grid(context, groups)),
              ],
            );
          },
        ),
      );

  Widget _toolbar(BuildContext context) {
    final prefs = widget.prefs.value;
    final any = _selected.isNotEmpty;

    return SizedBox(
      height: 44,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            _ToolButton(
              icon: CupertinoIcons.zoom_out,
              label: context.tr('gallery.zoomOut'),
              onPressed: prefs.canZoomOut ? () => _zoom(-1) : null,
            ),
            _ToolButton(
              icon: CupertinoIcons.zoom_in,
              label: context.tr('gallery.zoomIn'),
              onPressed: prefs.canZoomIn ? () => _zoom(1) : null,
            ),
            const Spacer(),
            // Three equal gaps: zoom | share | delete | cancel.
            if (_selecting) ...[
              Builder(
                builder: (anchor) => _ToolButton(
                  icon: CupertinoIcons.share,
                  label: context.tr('gallery.share'),
                  onPressed: any ? () => _actions.share(anchor, _selectedItems) : null,
                ),
              ),
              const Spacer(),
              _ToolButton(
                icon: CupertinoIcons.delete,
                label: context.tr('gallery.delete'),
                color: CupertinoColors.systemRed,
                onPressed: any ? _deleteSelected : null,
              ),
              const Spacer(),
              _TextToolButton(
                text: context.tr('common.cancel'),
                color: CupertinoColors.systemRed,
                onPressed: () => _setSelecting(false),
              ),
            ] else
              _TextToolButton(
                text: context.tr('gallery.select'),
                onPressed: widget.library.items.isEmpty ? null : () => _setSelecting(true),
              ),
            Builder(
              builder: (anchor) => _ToolButton(
                icon: CupertinoIcons.arrow_up_arrow_down,
                label: context.tr('gallery.sort'),
                onPressed: () => _pickSort(anchor),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _grid(BuildContext context, List<DayGroup> groups) {
    if (!widget.library.loaded) return const Center(child: CupertinoActivityIndicator());
    if (groups.isEmpty) return Center(child: Text(context.tr('gallery.empty')));

    final ordered = [for (final g in groups) ...g.items];
    final theme = CupertinoTheme.of(context);

    return Listener(
      onPointerDown: _pointerDown,
      onPointerMove: _pointerMove,
      onPointerUp: _pointerEnd,
      onPointerCancel: _pointerEnd,
      child: CustomScrollView(
        physics: _pointers.length > 1
            ? const NeverScrollableScrollPhysics()
            : const AlwaysScrollableScrollPhysics(),
        slivers: [
          CupertinoSliverRefreshControl(onRefresh: widget.library.refresh),
          for (final group in groups) ...[
            SliverToBoxAdapter(
              key: ValueKey(group.day),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 14, 12, 8),
                child: Text(
                  formatDay(context, group.day),
                  style: theme.textTheme.textStyle.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            ),
            SliverGrid.builder(
              gridDelegate: FixedTileGrid(widget.prefs.value.tileSize.toDouble()),
              itemCount: group.items.length,
              itemBuilder: (context, i) {
                final item = group.items[i];
                return VideoTile(
                  key: ValueKey(item.name),
                  item: item,
                  selecting: _selecting,
                  selected: _selected.contains(item.name),
                  onTap: _selecting
                      ? () => setState(() {
                            if (!_selected.remove(item.name)) _selected.add(item.name);
                          })
                      : () => _open(ordered, item),
                );
              },
            ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 16)),
        ],
      ),
    );
  }
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.color,
  });

  final IconData icon;
  final String label;
  final Color? color;

  /// null shows the button greyed out.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
        label: label,
        child: CupertinoButton(
          padding: EdgeInsets.zero,
          minimumSize: const Size.square(44),
          onPressed: onPressed,
          child: Icon(
            icon,
            size: 23,
            color: CupertinoDynamicColor.resolve(
              onPressed == null
                  ? CupertinoColors.tertiaryLabel
                  : color ?? CupertinoTheme.of(context).primaryColor,
              context,
            ),
          ),
        ),
      );
}

class _TextToolButton extends StatelessWidget {
  const _TextToolButton({required this.text, required this.onPressed, this.color});

  final String text;
  final Color? color;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => CupertinoButton(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minimumSize: const Size.square(44),
        onPressed: onPressed,
        child: Text(
          text,
          style: onPressed == null || color == null
              ? null
              : TextStyle(color: CupertinoDynamicColor.resolve(color!, context)),
        ),
      );
}
