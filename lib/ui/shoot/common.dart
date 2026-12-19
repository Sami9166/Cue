import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../media/cue_media.dart';
import '../../shoot/compare_clock.dart';
import '../common/widgets.dart';

/// Camera, save, review and compare are landscape-only (design 7).
class Landscape extends StatefulWidget {
  const Landscape({super.key, required this.child});
  final Widget child;
  @override
  State<Landscape> createState() => _LandscapeState();
}

class _LandscapeState extends State<Landscape> {
  // pushReplacement between two landscape screens runs the new initState
  // before the old dispose, so only the last one out restores portrait.
  static int _active = 0;

  @override
  void initState() {
    super.initState();
    _active++;
    SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    if (--_active == 0) {
      SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// `.thumb`: dark 92×54 tile with a play mark and the length.
class TakeThumb extends StatelessWidget {
  const TakeThumb(this.durationMs, {super.key, this.width = 92, this.height = 54});
  final int durationMs;
  final double width;
  final double height;
  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(color: CueColors.thumb, borderRadius: BorderRadius.circular(CueRadius.sm)),
    child: Stack(
      children: [
        const Center(child: CueIcon('play', size: 18, filled: true, color: Color(0xFFE4EDDB))),
        Positioned(
          right: 6,
          bottom: 4,
          child: Text(clockLabel(durationMs), style: cue(10.5, color: const Color(0xFFCFD7C7))),
        ),
      ],
    ),
  );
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
    final label = cue(12.5, color: dark ? CueColors.onDark : CueColors.muted);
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

/// Asks to delete one take; returns null when cancelled, else whether to delete the gallery video too.
Future<bool?> confirmDeleteTake(BuildContext context, String label, int notes) {
  var videos = false;
  return showCueSheet<bool>(
    context,
    (c) => StatefulBuilder(
      builder: (c, set) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SheetTitle('$label 삭제'),
          Text('테이크와 메모 $notes개가 지워져요.', style: cue(14, color: CueColors.muted, height: 1.7)),
          const SizedBox(height: 4),
          CueCheck(label: '갤러리 영상도 지우기', value: videos, onChanged: (v) => set(() => videos = v)),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: CueButton('취소', onPressed: () => Navigator.pop(c))),
              const SizedBox(width: 8),
              Expanded(
                child: CueButton('삭제', kind: CueButtonKind.dark, onPressed: () => Navigator.pop(c, videos)),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

Future<void> shareVideo(BuildContext context, WidgetRef ref, String uri) async {
  if (await videoMissing(ref, uri)) {
    if (context.mounted) toast(context, '영상 파일이 없어요.');
    return;
  }
  try {
    await ref.read(cueMediaProvider).share(uri);
  } on MediaException catch (e) {
    if (context.mounted) toast(context, e.message);
  }
}

/// Whether the take's gallery file is still there; null when it can't be
/// checked (no permission, no channel), which is not shown as missing.
final videoExistsProvider = FutureProvider.autoDispose.family<bool?, String>((ref, uri) async {
  try {
    return await ref.watch(cueMediaProvider).exists(uri);
  } catch (_) {
    return null;
  }
});

/// A fresh check right before play, share or compare. Updates the lists too.
Future<bool> videoMissing(WidgetRef ref, String uri) async {
  bool gone;
  try {
    gone = !await ref.read(cueMediaProvider).exists(uri);
  } catch (_) {
    gone = false;
  }
  if (gone) ref.invalidate(videoExistsProvider(uri));
  return gone;
}
