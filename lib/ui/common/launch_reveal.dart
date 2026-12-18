import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';

import '../../app/theme.dart';
import 'widgets.dart' show CueWordmark;

/// Lives above the router, so navigation and returning from the background do
/// not replay the wordmark. The app can load underneath the short reveal.
class LaunchReveal extends StatefulWidget {
  const LaunchReveal({super.key, required this.child});

  final Widget child;

  @override
  State<LaunchReveal> createState() => _LaunchRevealState();
}

class _LaunchRevealState extends State<LaunchReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _started = false;
  // Static: a theme switch remounts the app, and that must not replay the reveal.
  static bool _played = false;
  bool _finished = _played;

  @override
  void initState() {
    super.initState();
    _controller =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 1500),
        )..addStatusListener((status) {
          if (status == AnimationStatus.completed && mounted) {
            setState(() => _finished = _played = true);
          }
        });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _finished = true;
      _controller.stop();
    }
    if (_started || _finished) return;
    _started = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // Initial font and renderer setup can delay the first visible frame.
      // Start after rasterization so the reveal does not finish offscreen.
      await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
      // Android can still be showing its launch window after rasterization.
      // Wait for the native Flutter surface before advancing the wordmark.
      try {
        await const MethodChannel('cue/launch')
            .invokeMethod<void>('waitUntilVisible')
            .timeout(const Duration(seconds: 2), onTimeout: () {});
      } on MissingPluginException {
        // Other platforms do not have an Android launch window.
      }
      await CueWordmark.load();
      if (mounted && !_finished) _controller.forward();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeFocus(
          excluding: !_finished,
          child: ExcludeSemantics(
            excluding: !_finished,
            child: IgnorePointer(ignoring: !_finished, child: widget.child),
          ),
        ),
        if (!_finished)
          AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final t = _controller.value;
              final fade =
                  1 -
                  const Interval(.86, 1, curve: Curves.easeOut).transform(t);
              return AnnotatedRegion<SystemUiOverlayStyle>(
                value: CueColors.night ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
                child: Opacity(
                  opacity: fade,
                  child: ColoredBox(
                    color: CueColors.paper,
                    child: Center(
                      child: Semantics(
                        label: 'Cue',
                        child: ExcludeSemantics(
                          child: CueWordmark(
                            width: 200,
                            ink: const Interval(
                              0,
                              .24,
                              curve: Curves.easeOut,
                            ).transform(t),
                            brush: const Interval(
                              .22,
                              .7,
                              curve: Curves.easeInOutCubic,
                            ).transform(t),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}
