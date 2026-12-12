import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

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
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    _controller =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 1500),
        )..addStatusListener((status) {
          if (status == AnimationStatus.completed && mounted) {
            setState(() => _finished = true);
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
    if (_started) return;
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
      await Future.wait([
        for (final f in _Wordmark.files)
          svg.cache.putIfAbsent(
            SvgAssetLoader(f).cacheKey(null),
            () => SvgAssetLoader(f).loadBytes(null),
          ),
      ]);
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
                value: SystemUiOverlayStyle.dark,
                child: Opacity(
                  opacity: fade,
                  child: ColoredBox(
                    color: const Color(0xFFFFFFFF),
                    child: Center(
                      child: Semantics(
                        label: 'Cue',
                        child: ExcludeSemantics(
                          child: _Wordmark(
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

/// The wordmark: letters fade in, then the highlighter is drawn under them
/// left to right. Both layers come from assets/brand/cue-logo.svg.
class _Wordmark extends StatelessWidget {
  const _Wordmark({required this.ink, required this.brush});
  final double ink;
  final double brush;

  static const files = [
    'assets/brand/cue-logo-brush.svg',
    'assets/brand/cue-logo-ink.svg',
  ];
  static const width = 200.0;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: width * 72.4 / 151.0,
    child: Stack(
      children: [
        ClipRect(
          child: Align(
            alignment: Alignment.centerLeft,
            widthFactor: brush,
            child: SvgPicture.asset(files[0], width: width),
          ),
        ),
        Opacity(
          opacity: ink,
          child: SvgPicture.asset(files[1], width: width),
        ),
      ],
    ),
  );
}
