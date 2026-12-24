import 'dart:io';

import 'package:app_kit/app_kit.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:video_player/video_player.dart';

import '../../media/video_item.dart';
import 'format.dart';
import 'gallery_actions.dart';
import 'video_tile.dart';

/// Full screen, over the app bar and tab bar, rotated like the rest of the UI.
Future<void> openVideoViewer(
  BuildContext context, {
  required GalleryActions actions,
  required List<VideoItem> items,
  required int initialIndex,
  required bool startMuted,
}) =>
    Navigator.of(context, rootNavigator: true).push(PageRouteBuilder<void>(
      opaque: false, // the gallery shows through while swiping down
      transitionDuration: const Duration(milliseconds: 220),
      reverseTransitionDuration: const Duration(milliseconds: 180),
      transitionsBuilder: (_, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
      pageBuilder: (context, _, _) => CupertinoTheme(
        data: CupertinoTheme.of(context).copyWith(brightness: Brightness.dark),
        child: OrientedBox(
          orientation: actions.orientation,
          child: VideoViewer(
            actions: actions,
            items: items,
            initialIndex: initialIndex,
            startMuted: startMuted,
          ),
        ),
      ),
    ));

class VideoViewer extends StatefulWidget {
  const VideoViewer({
    super.key,
    required this.actions,
    required this.items,
    required this.initialIndex,
    required this.startMuted,
  });

  final GalleryActions actions;
  final List<VideoItem> items;
  final int initialIndex;
  final bool startMuted;

  @override
  State<VideoViewer> createState() => _VideoViewerState();
}

class _VideoViewerState extends State<VideoViewer> {
  late final List<VideoItem> _items = [...widget.items];
  late int _index = widget.initialIndex.clamp(0, _items.length - 1);
  late final PageController _pages = PageController(initialPage: _index);
  late bool _muted = widget.startMuted;

  /// Only the visible video owns a player (decoders are a limited resource).
  VideoPlayerController? _player;
  bool _failed = false;
  bool _chrome = true;
  bool _resumeAfterScrub = false;
  double _drag = 0;

  VideoItem get _item => _items[_index];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _player?.dispose();
    _pages.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final old = _player;
    final player = VideoPlayerController.file(
      File(_item.path),
      // Do not stop music from other apps or take over the audio session.
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
    );
    setState(() {
      _player = player;
      _failed = false;
    });
    await old?.dispose();
    try {
      await player.initialize();
      // The user may have swiped on while this one was opening.
      if (!mounted || _player != player) return;
      await player.setVolume(_muted ? 0 : 1);
      await player.play();
      setState(() {});
    } catch (error, stack) {
      FlutterError.reportError(FlutterErrorDetails(exception: error, stack: stack));
      if (mounted && _player == player) setState(() => _failed = true);
    }
  }

  void _onPageChanged(int index) {
    if (index == _index) return;
    _index = index;
    _load();
  }

  void _togglePlay(VideoPlayerController player) {
    final value = player.value;
    if (!value.isInitialized) return;
    if (value.isPlaying) {
      player.pause();
      return;
    }
    if (value.position >= value.duration) player.seekTo(Duration.zero);
    player.play();
  }

  void _toggleMute() {
    setState(() => _muted = !_muted);
    _player?.setVolume(_muted ? 0 : 1);
  }

  Future<void> _delete() async {
    final item = _item;
    final player = _player;
    await player?.pause();
    if (!mounted) return;
    final deleted = await widget.actions.delete(context, [item]);
    if (!mounted || !deleted) return;
    if (_items.length == 1) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _items.removeAt(_index);
      if (_index >= _items.length) _index = _items.length - 1;
    });
    _pages.jumpToPage(_index);
    await _load();
  }

  void _onDragEnd(DragEndDetails details) {
    if (_drag > 120 || (details.primaryVelocity ?? 0) > 700) {
      Navigator.of(context).pop();
    } else {
      setState(() => _drag = 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fade = (1 - _drag / 400).clamp(0.0, 1.0);

    return DefaultTextStyle(
      style: CupertinoTheme.of(context).textTheme.textStyle.copyWith(color: CupertinoColors.white),
      child: ColoredBox(
        color: CupertinoColors.black.withValues(alpha: fade),
        child: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _chrome = !_chrome),
              onVerticalDragUpdate: (d) =>
                  setState(() => _drag = (_drag + d.delta.dy).clamp(0.0, double.infinity)),
              onVerticalDragEnd: _onDragEnd,
              onVerticalDragCancel: () => setState(() => _drag = 0),
              child: Transform.translate(
                offset: Offset(0, _drag),
                child: PageView.builder(
                  controller: _pages,
                  itemCount: _items.length,
                  onPageChanged: _onPageChanged,
                  itemBuilder: (context, i) => _page(i),
                ),
              ),
            ),
            if (_chrome && _drag == 0) ...[
              Positioned(left: 0, right: 0, top: 0, child: _topBar(context)),
              Positioned(left: 0, right: 0, bottom: 0, child: _bottomBar(context)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _page(int i) {
    final item = _items[i];
    final poster = VideoThumbnail(path: item.thumbnailPath, fit: BoxFit.contain);
    final player = _player;
    if (i != _index || player == null) return poster;
    if (_failed) {
      return Center(child: Text(context.tr('gallery.cannotPlay')));
    }
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: player,
      builder: (context, value, _) => value.isInitialized
          ? Center(
              child: AspectRatio(aspectRatio: value.aspectRatio, child: VideoPlayer(player)),
            )
          : poster,
    );
  }

  Widget _topBar(BuildContext context) {
    final item = _item;
    final duration = item.info?.duration;

    return _Bar(
      fromTop: true,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 16, 16),
          child: Row(
            children: [
              CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size.square(44),
                onPressed: () => Navigator.of(context).pop(),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(CupertinoIcons.chevron_left, color: CupertinoColors.white),
                    Text(context.tr('common.back'),
                        style: const TextStyle(color: CupertinoColors.white)),
                  ],
                ),
              ),
              const Spacer(),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    formatDay(context, item.recordedAt),
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  Text(
                    [
                      formatTime(item.recordedAt),
                      if (duration != null) formatDuration(duration),
                    ].join(' · '),
                    style: const TextStyle(fontSize: 13),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bottomBar(BuildContext context) {
    final player = _player;
    // Unknown (not read yet) counts as having sound.
    final silent = _item.info?.hasAudio == false;

    return _Bar(
      fromTop: false,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 16, 12, 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (player != null)
                ValueListenableBuilder<VideoPlayerValue>(
                  valueListenable: player,
                  builder: (context, value, _) => _transport(context, player, value, silent),
                ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Builder(
                    builder: (anchor) => _button(
                      context.tr('gallery.share'),
                      CupertinoIcons.share,
                      () => widget.actions.share(anchor, [_item]),
                    ),
                  ),
                  _button(context.tr('gallery.delete'), CupertinoIcons.delete, _delete),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Play/pause and mute, with the scrubber under them.
  Widget _transport(BuildContext context, VideoPlayerController player,
      VideoPlayerValue value, bool silent) {
    final total = value.duration.inMilliseconds.toDouble();
    final position = value.position.inMilliseconds.toDouble().clamp(0.0, total);
    final ready = value.isInitialized && total > 0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _button(
              context.tr(value.isPlaying ? 'gallery.pause' : 'gallery.play'),
              value.isPlaying ? CupertinoIcons.pause_fill : CupertinoIcons.play_fill,
              ready ? () => _togglePlay(player) : null,
            ),
            if (silent)
              _button(context.tr('gallery.noAudio'), CupertinoIcons.mic_slash_fill, null)
            else
              _button(
                context.tr(_muted ? 'gallery.unmute' : 'gallery.mute'),
                _muted ? CupertinoIcons.speaker_slash_fill : CupertinoIcons.speaker_2_fill,
                _toggleMute,
              ),
          ],
        ),
        Row(
          children: [
            Text(formatDuration(value.position), style: const TextStyle(fontSize: 12)),
            const SizedBox(width: 8),
            Expanded(
              child: CupertinoSlider(
                value: ready ? position : 0,
                max: ready ? total : 1,
                onChangeStart: ready
                    ? (_) {
                        _resumeAfterScrub = player.value.isPlaying;
                        player.pause();
                      }
                    : null,
                onChanged:
                    ready ? (v) => player.seekTo(Duration(milliseconds: v.round())) : null,
                onChangeEnd: ready
                    ? (_) {
                        if (_resumeAfterScrub) player.play();
                      }
                    : null,
              ),
            ),
            const SizedBox(width: 8),
            Text(formatDuration(value.duration), style: const TextStyle(fontSize: 12)),
          ],
        ),
      ],
    );
  }

  Widget _button(String label, IconData icon, VoidCallback? onPressed) => Semantics(
        label: label,
        child: CupertinoButton(
          padding: EdgeInsets.zero,
          minimumSize: const Size.square(44),
          onPressed: onPressed,
          child: Icon(
            icon,
            size: 26,
            color: onPressed == null ? CupertinoColors.systemGrey : CupertinoColors.white,
          ),
        ),
      );
}

/// Dark gradient that keeps white controls readable over bright video.
class _Bar extends StatelessWidget {
  const _Bar({required this.fromTop, required this.child});

  final bool fromTop;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: fromTop ? Alignment.topCenter : Alignment.bottomCenter,
            end: fromTop ? Alignment.bottomCenter : Alignment.topCenter,
            colors: const [Color(0xB3000000), Color(0x00000000)],
          ),
        ),
        child: child,
      );
}
