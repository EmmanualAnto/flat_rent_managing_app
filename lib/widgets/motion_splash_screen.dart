import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../theme.dart';
import 'brand_logo.dart';

/// Full-screen motion logo splash screen played once per cold launch.
///
/// Matches the `#5040CE` native launch background seamlessly, runs app
/// initialization concurrently, respects reduced-motion accessibility, falls
/// back to the static logo if video playback fails, and never blocks entry
/// indefinitely.
class MotionSplashScreen extends StatefulWidget {
  static const Color backgroundColor = Color(0xFF5040CE);
  static const String videoAsset = 'assets/videos/splash_animation.mp4';

  /// Called once the splash animation (or fallback) finishes.
  final VoidCallback onFinished;

  /// Optional override for reduced-motion detection in tests.
  @visibleForTesting
  final bool? reducedMotionOverride;

  /// Optional controller factory for tests.
  @visibleForTesting
  final VideoPlayerController Function(String asset)? controllerFactory;

  const MotionSplashScreen({
    super.key,
    required this.onFinished,
    this.reducedMotionOverride,
    this.controllerFactory,
  });

  @override
  State<MotionSplashScreen> createState() => _MotionSplashScreenState();
}

class _MotionSplashScreenState extends State<MotionSplashScreen> {
  static const Duration _initTimeout = Duration(milliseconds: 1500);
  static const Duration _hardMaxDuration = Duration(milliseconds: 3500);
  static const Duration _fallbackDuration = Duration(milliseconds: 900);

  VideoPlayerController? _controller;
  bool _videoReady = false;
  bool _useFallback = false;
  bool _finished = false;
  bool _started = false;
  Timer? _hardTimeoutTimer;
  Timer? _fallbackTimer;

  @override
  void initState() {
    super.initState();
    _applySplashSystemUi();
    _hardTimeoutTimer = Timer(_hardMaxDuration, _complete);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;

    final disableAnimations = widget.reducedMotionOverride ??
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (disableAnimations) {
      _activateFallback();
    } else {
      unawaited(_initVideo());
    }
  }

  void _applySplashSystemUi() {
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: MotionSplashScreen.backgroundColor,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: MotionSplashScreen.backgroundColor,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
    );
  }

  void _restoreNormalSystemUi() {
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        statusBarBrightness: Brightness.light,
        systemNavigationBarColor: AppTheme.surface,
        systemNavigationBarIconBrightness: Brightness.dark,
      ),
    );
  }

  Future<void> _initVideo() async {
    VideoPlayerController? controller;
    try {
      controller = widget.controllerFactory != null
          ? widget.controllerFactory!(MotionSplashScreen.videoAsset)
          : VideoPlayerController.asset(MotionSplashScreen.videoAsset);
      _controller = controller;

      await controller.initialize().timeout(_initTimeout);
      if (!mounted || _finished) return;

      await controller.setVolume(0.0);
      await controller.setLooping(false);
      controller.addListener(_onVideoTick);

      setState(() {
        _videoReady = true;
      });

      await controller.play();
    } catch (_) {
      if (!mounted || _finished) return;
      _disposeController();
      _activateFallback();
    }
  }

  void _onVideoTick() {
    final controller = _controller;
    if (controller == null || _finished) return;
    final value = controller.value;
    if (value.hasError) {
      _disposeController();
      _activateFallback();
      return;
    }
    if (!value.isInitialized) return;

    final duration = value.duration;
    if (duration > Duration.zero &&
        value.position >= duration - const Duration(milliseconds: 40)) {
      _complete();
    }
  }

  void _activateFallback() {
    if (_finished || !mounted) return;
    setState(() {
      _useFallback = true;
      _videoReady = false;
    });
    _fallbackTimer?.cancel();
    _fallbackTimer = Timer(_fallbackDuration, _complete);
  }

  void _complete() {
    if (_finished) return;
    _finished = true;
    _hardTimeoutTimer?.cancel();
    _fallbackTimer?.cancel();
    _restoreNormalSystemUi();
    if (mounted) {
      widget.onFinished();
    }
  }

  void _disposeController() {
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      controller.removeListener(_onVideoTick);
      unawaited(controller.dispose());
    }
  }

  @override
  void dispose() {
    _hardTimeoutTimer?.cancel();
    _fallbackTimer?.cancel();
    _disposeController();
    _restoreNormalSystemUi();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final showVideo =
        _videoReady &&
        !_useFallback &&
        controller != null &&
        controller.value.isInitialized;

    return ColoredBox(
      color: MotionSplashScreen.backgroundColor,
      child: SizedBox.expand(
        child: showVideo
            ? FittedBox(
                fit: BoxFit.contain,
                child: SizedBox(
                  width: controller.value.size.width > 0
                      ? controller.value.size.width
                      : 1080,
                  height: controller.value.size.height > 0
                      ? controller.value.size.height
                      : 1920,
                  child: VideoPlayer(controller),
                ),
              )
            : (_useFallback
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.symmetric(horizontal: 32),
                        child: BrandLogo(
                          variant: BrandLogoVariant.dark,
                          width: 172,
                          height: 172,
                        ),
                      ),
                    )
                  : const SizedBox.expand()),
      ),
    );
  }
}
