import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../data/records_page.dart';
import '../../media/cue_media.dart';
import '../../shoot/compare_clock.dart';
import '../common/widgets.dart';
import 'take_menu.dart';

/// Shares orientation and system bar settings across the video screens.
class Landscape extends StatefulWidget {
  const Landscape({super.key, required this.child, this.allowPortrait = false, this.showBars = false});
  final Widget child;
  final bool allowPortrait;
  /// Keeps the status and navigation bars, so the page sits inside them.
  final bool showBars;
  @override
  State<Landscape> createState() => _LandscapeState();
}

class _LandscapeState extends State<Landscape> {
  // pushReplacement between two landscape screens runs the new initState
  // before the old dispose, so only the last one out restores portrait.
  static final _active = <_LandscapeState>[];

  void _setOrientation() {
    SystemChrome.setPreferredOrientations([
      if (widget.allowPortrait) DeviceOrientation.portraitUp,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(widget.showBars ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky);
  }

  @override
  void initState() {
    super.initState();
    _active.add(this);
    _setOrientation();
  }

  @override
  void dispose() {
    _active.remove(this);
    if (_active.isEmpty) {
      SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    } else {
      _active.last._setOrientation();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// A frame of the take's video. Kept once loaded, so scrolling back is instant.
final videoThumbProvider = FutureProvider.autoDispose.family<Uint8List?, String>((ref, uri) async {
  final frame = await videoThumb(uri);
  if (frame != null && ref.mounted) ref.keepAlive();
  return frame;
});

/// `.thumb`: 96×54 frame of the video with its length, and a star on the best
/// take. The whole frame shows, so a portrait video keeps the face. Without a
/// frame, a dark tile with a play mark.
class TakeThumb extends ConsumerWidget {
  const TakeThumb(this.uri, this.durationMs, {super.key, this.best = false, this.exists = true});
  final String uri;
  final int durationMs;
  final bool best;
  final bool exists;

  static const _shade = Color(0xCC171917);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final frame = exists ? ref.watch(videoThumbProvider(uri)).value : null;
    const mark = Center(child: CueIcon('play', size: 18, filled: true, color: Color(0xFFE4EDDB)));
    return Container(
      width: 96,
      height: 54,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: CueColors.thumb, borderRadius: BorderRadius.circular(CueRadius.sm)),
      // Keeps the edge of a bright frame on the bright page.
      foregroundDecoration: BoxDecoration(border: Border.all(color: const Color(0x1420221F)), borderRadius: BorderRadius.circular(CueRadius.sm)),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (frame == null && exists)
            mark
          else if (frame != null)
            Image.memory(frame, fit: BoxFit.contain, gaplessPlayback: true, excludeFromSemantics: true, errorBuilder: (_, _, _) => mark),
          if (best)
            Positioned(
              left: 4,
              top: 4,
              child: Semantics(
                label: '베스트',
                child: Container(
                  width: 20,
                  height: 20,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: _shade, borderRadius: BorderRadius.circular(5)),
                  child: CueIcon('star', size: 13, filled: true, color: CueColors.lime),
                ),
              ),
            ),
          Positioned(
            right: 4,
            bottom: 4,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
              decoration: BoxDecoration(color: _shade, borderRadius: BorderRadius.circular(4)),
              child: Text(clockLabel(durationMs), style: cue(12, weight: FontWeight.w500, color: Colors.white)),
            ),
          ),
        ],
      ),
    );
  }
}

/// `.take-item`: one take in the 노트 list and in a scene. [details] are the
/// gray lines under its name.
class TakeTile extends ConsumerWidget {
  const TakeTile(this.entry, {super.key, required this.details, required this.selecting});
  final TakeListEntry entry;
  final List<String> details;
  final bool selecting;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = entry.take;
    final status = ref.watch(videoAvailabilityProvider(t.mediaUri)).value;
    final exists = status == VideoAvailability.available;
    Widget line(String text, Color color) => Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: cue(13, color: color, height: 1.45)),
    );
    return Container(
      constraints: const BoxConstraints(minHeight: 80),
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: CueColors.line)),
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: () => context.push('/take/${t.id}'),
              child: Row(
                children: [
                  TakeThumb(t.mediaUri, t.durationMs, best: t.isBest, exists: exists),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(entry.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: cue(15.5, weight: FontWeight.w600)),
                        if (status != null && !exists) line(status.label, CueColors.error),
                        for (final d in details) line(d, CueColors.muted),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (selecting && exists) const SizedBox(width: 48),
          if (!selecting) ...[
            if (exists) CueIconButton('share', tooltip: '${entry.title} 공유', onPressed: () => shareVideo(context, ref, t.mediaUri)),
            CueIconButton('more', tooltip: '더보기', onPressed: () => showTakeMenu(context, ref, t)),
          ],
        ],
      ),
    );
  }
}

/// `.preview .pl`: round outlined play/pause button on dark video panels.
class PlayDisc extends StatelessWidget {
  const PlayDisc({super.key, required this.playing, this.color = const Color(0xFFE4EDDB)});
  final bool playing;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
    width: 48,
    height: 48,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      border: Border.all(color: const Color(0xFF7F8A75)),
    ),
    child: Center(child: CueIcon(playing ? 'pause' : 'play', size: 18, filled: true, color: color)),
  );
}

/// `.tl`: time, slider, length.
class TimeLine extends StatelessWidget {
  const TimeLine({super.key, required this.positionMs, required this.durationMs, required this.onSeek, this.dark = false});
  final int positionMs;
  final int durationMs;
  final ValueChanged<int>? onSeek;
  final bool dark;
  @override
  Widget build(BuildContext context) {
    final label = cue(dark ? 14 : 12.5, color: dark ? CueColors.onDark : CueColors.muted);
    return SizedBox(
      height: 36,
      child: Row(
        children: [
          Text(clockLabel(positionMs), style: label),
          Expanded(
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 3,
                activeTrackColor: dark ? CueColors.lime : CueColors.ink,
                inactiveTrackColor: dark ? const Color(0x44FFFFFF) : CueColors.switchOff,
                thumbColor: dark ? CueColors.lime : CueColors.ink,
                overlayShape: SliderComponentShape.noOverlay,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Slider(
                  value: positionMs.clamp(0, durationMs <= 0 ? 0 : durationMs).toDouble(),
                  max: durationMs <= 0 ? 1 : durationMs.toDouble(),
                  onChanged: onSeek == null ? null : (x) => onSeek!(x.round()),
                ),
              ),
            ),
          ),
          Text(clockLabel(durationMs), style: label),
        ],
      ),
    );
  }
}

Future<void> shareVideo(BuildContext context, WidgetRef ref, String uri) async {
  final status = await recheckVideoAvailability(ref, uri);
  if (!context.mounted) return;
  if (status != VideoAvailability.available) {
    if (context.mounted) toast(context, status.label);
    return;
  }
  try {
    await ref.read(cueMediaProvider).share(uri);
  } on MediaException catch (e) {
    if (context.mounted) toast(context, e.message);
  }
}

enum VideoAvailability {
  available,
  missing,
  unavailable;

  String get label => switch (this) {
    available => '',
    missing => '원본 영상 없음',
    unavailable => '영상 접근 불가',
  };
}

/// An unreadable original is not necessarily deleted.
Future<VideoAvailability> checkVideoAvailability(CueMedia media, String uri) async {
  try {
    return await media.exists(uri)
        ? VideoAvailability.available
        : VideoAvailability.missing;
  } catch (_) {
    return VideoAvailability.unavailable;
  }
}

final videoAvailabilityProvider = FutureProvider.autoDispose.family<VideoAvailability, String>(
  (ref, uri) => checkVideoAvailability(ref.watch(cueMediaProvider), uri),
);

/// Recheck before media actions; stale results never authorize playback.
Future<VideoAvailability> recheckVideoAvailability(WidgetRef ref, String uri) async {
  final context = ref.context;
  final status = await checkVideoAvailability(ref.read(cueMediaProvider), uri);
  if (context.mounted && status != VideoAvailability.available) {
    ref.invalidate(videoAvailabilityProvider(uri));
  }
  return status;
}
