import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../theme.dart';
import 'brand_logo.dart';

/// Full-screen motion logo splash screen played once per cold launch on native
/// platforms (web uses the unified HTML bootstrap splash to avoid duplicate
/// splashes).
///
/// Matches the `#5040CF` video and native launch background seamlessly, runs
/// app initialization concurrently, holds the final frame with a subtle loader
/// if initialization takes longer than the video, respects reduced-motion
/// accessibility, falls back to the static logo if video playback fails, and
/// never blocks entry indefinitely.
class MotionSplashScreen extends StatefulWidget {
  static const Color backgroundColor = Color(0xFF5040CF);
  static const String videoAsset = 'assets/videos/splash_animation.mp4';

  /// Called once the splash animation (or fallback) finishes and
  /// [holdUntilReady] is false.
  final VoidCallback onFinished;

  /// When true, retains the video's final frame with a subtle loading bar
  /// after playback completes instead of showing a second splash screen.
  final bool holdUntilReady;

  /// Optional override for reduced-motion detection in tests.
  @visibleForTesting
  final bool? reducedMotionOverride;

  /// Optional controller factory for tests.
  @visibleForTesting
  final VideoPlayerController Function(String asset)? controllerFactory;

  const MotionSplashScreen({
    super.key,
    required this.onFinished,
    this.holdUntilReady = false,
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
  bool _animCompleted = false;
  bool _finished = false;
  bool _started = false;
  Timer? _hardTimeoutTimer;
  Timer? _fallbackTimer;

  @override
  void initState() {
    super.initState();
    _applySplashSystemUi();
    _hardTimeoutTimer = Timer(_hardMaxDuration, _markAnimCompleted);
  }

  @override
  void didUpdateWidget(covariant MotionSplashScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_animCompleted && !widget.holdUntilReady && !_finished) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_finished) _complete();
      });
    }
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
      _markAnimCompleted();
    }
  }

  void _activateFallback() {
    if (_finished || !mounted) return;
    setState(() {
      _useFallback = true;
      _videoReady = false;
    });
    _fallbackTimer?.cancel();
    _fallbackTimer = Timer(_fallbackDuration, _markAnimCompleted);
  }

  void _markAnimCompleted() {
    if (_animCompleted || _finished) return;
    _hardTimeoutTimer?.cancel();
    _fallbackTimer?.cancel();
    if (!widget.holdUntilReady) {
      _animCompleted = true;
      _complete();
      return;
    }
    if (mounted) {
      setState(() => _animCompleted = true);
    } else {
      _animCompleted = true;
    }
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

    final showLoader = !_finished;

    return ColoredBox(
      color: MotionSplashScreen.backgroundColor,
      child: Stack(
        fit: StackFit.expand,
        children: [
          showVideo
              ? Center(
                  child: AspectRatio(
                    aspectRatio:
                        (controller.value.size.width > 0 &&
                            controller.value.size.height > 0)
                        ? controller.value.size.width /
                              controller.value.size.height
                        : 9 / 16,
                    child: ClipRect(
                      child: Transform.scale(
                        scale: 1.01,
                        child: VideoPlayer(controller),
                      ),
                    ),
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
          if (showLoader)
            Positioned(
              left: 0,
              right: 0,
              bottom: 36 + MediaQuery.paddingOf(context).bottom,
              child: Center(
                child: SizedBox(
                  width: 120,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(99),
                    child: const LinearProgressIndicator(
                      minHeight: 3,
                      backgroundColor: Color(0x38FFFFFF),
                      valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
