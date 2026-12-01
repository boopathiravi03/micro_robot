import 'dart:async';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../main.dart';

class IntroScreen extends StatefulWidget {
  final VoidCallback? onGetStarted;

  const IntroScreen({super.key, this.onGetStarted});

  @override
  State<IntroScreen> createState() => _IntroScreenState();
}

class _IntroScreenState extends State<IntroScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  static const Color _bgColor = Color(0xFF060B14);
  static const Color _cyan = Color(0xFF38BDF8);
  static const Color _muted = Color(0xFF94A3B8);
  static const String _fullTitle = 'MICRO ROBOT CONTROLLER';

  VideoPlayerController? _videoController;
  bool _videoReady = false;
  bool _videoDisposed = false;
  bool _navigated = false;

  late final AnimationController _welcomeFadeController;
  late final Animation<double> _welcomeFade;

  late final AnimationController _ctaController;
  late final Animation<double> _ctaFade;
  late final Animation<Offset> _ctaSlide;

  late final AnimationController _cursorController;

  Timer? _typingTimer;
  Timer? _typingStartTimer;
  Timer? _cursorHideTimer;
  int _typedLength = 0;
  bool _typingComplete = false;
  bool _showCursor = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _welcomeFadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    _welcomeFade = CurvedAnimation(
      parent: _welcomeFadeController,
      curve: Curves.easeOut,
    );

    _ctaController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    );
    _ctaFade = CurvedAnimation(parent: _ctaController, curve: Curves.easeOut);
    _ctaSlide = Tween<Offset>(
      begin: const Offset(0, 0.35),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _ctaController, curve: Curves.easeOut));

    _cursorController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 450),
    )..repeat(reverse: true);

    _initVideo();
    _startIntroSequence();
  }

  Future<void> _initVideo() async {
    try {
      final controller = VideoPlayerController.asset(
        'assets/videos/intro_robot.mp4',
      );
      _videoController = controller;
      await controller.initialize();
      if (!mounted || _videoDisposed || _navigated) {
        await controller.dispose();
        return;
      }
      await controller.setLooping(true);
      await controller.setVolume(0.0);
      await controller.play();
      if (mounted && !_videoDisposed && !_navigated) {
        setState(() {
          _videoReady = !controller.value.hasError;
        });
      }
    } catch (_) {
      // Gracefully fall back if video playback is unavailable (e.g. in tests).
      if (mounted) {
        setState(() => _videoReady = false);
      }
    }
  }

  void _startIntroSequence() {
    // 1. WELCOME TO fades in
    _welcomeFadeController.forward();

    // 2. MICRO ROBOT CONTROLLER types character-by-character
    _typingStartTimer = Timer(const Duration(milliseconds: 280), () {
      _typingTimer = Timer.periodic(const Duration(milliseconds: 55), (timer) {
        if (!mounted) {
          timer.cancel();
          return;
        }
        if (_typedLength < _fullTitle.length) {
          setState(() {
            _typedLength++;
          });
        } else {
          timer.cancel();
          setState(() {
            _typingComplete = true;
          });
          // 3. Cursor disappears smoothly and GET STARTED slides up
          _cursorHideTimer = Timer(const Duration(milliseconds: 180), () {
            if (mounted) {
              setState(() => _showCursor = false);
              _cursorController.stop();
            }
          });
          Future<void>.delayed(const Duration(milliseconds: 220), () {
            if (mounted) _ctaController.forward();
          });
        }
      });
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _videoController;
    if (controller == null || !_videoReady || _videoDisposed || _navigated) {
      return;
    }
    if (state != AppLifecycleState.resumed) {
      controller.pause();
    } else if (!controller.value.isPlaying) {
      controller.play();
    }
  }

  Future<void> _disposeVideoController() async {
    if (_videoDisposed) return;
    _videoDisposed = true;
    final controller = _videoController;
    _videoController = null;
    if (controller != null) {
      try {
        await controller.pause();
        await controller.dispose();
      } catch (_) {
        // Ignore disposal errors during teardown.
      }
    }
  }

  void _handleGetStarted() {
    if (_navigated) return;
    _navigated = true;
    _typingStartTimer?.cancel();
    _typingTimer?.cancel();
    _cursorHideTimer?.cancel();
    unawaited(_disposeVideoController());
    if (!mounted) return;

    if (widget.onGetStarted != null) {
      widget.onGetStarted!();
      return;
    }

    Navigator.of(context).pushReplacement(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 400),
        pageBuilder: (context, animation, secondaryAnimation) =>
            const MainScreen(),
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          return FadeTransition(
            opacity: CurvedAnimation(
              parent: animation,
              curve: Curves.easeInOut,
            ),
            child: child,
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _typingStartTimer?.cancel();
    _typingTimer?.cancel();
    _cursorHideTimer?.cancel();
    _welcomeFadeController.dispose();
    _ctaController.dispose();
    _cursorController.dispose();
    _disposeVideoController();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visibleTitle = _fullTitle.substring(0, _typedLength);

    return Scaffold(
      backgroundColor: _bgColor,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isLandscape = constraints.maxWidth > constraints.maxHeight;
          final titleFontSize = isLandscape
              ? (constraints.maxHeight * 0.08).clamp(22.0, 34.0)
              : (constraints.maxWidth * 0.074).clamp(24.0, 34.0);

          return Stack(
            fit: StackFit.expand,
            children: [
              // Full robotic arm motion with extra portrait coverage and feathered edges
              if (_videoReady && _videoController != null)
                Center(
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: 0.78,
                      child: ShaderMask(
                        shaderCallback: (rect) {
                          return const LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.transparent,
                              Colors.white,
                              Colors.white,
                              Colors.transparent,
                            ],
                            stops: [0.0, 0.12, 0.88, 1.0],
                          ).createShader(rect);
                        },
                        blendMode: BlendMode.dstIn,
                        child: ClipRect(
                          child: SizedBox(
                            width: constraints.maxWidth,
                            height:
                                constraints.maxHeight *
                                (isLandscape ? 0.92 : 0.86),
                            child: Transform.scale(
                              scale: isLandscape ? 1.0 : 1.18,
                              child: FittedBox(
                                fit: BoxFit.contain,
                                child: SizedBox(
                                  width: _videoController!.value.size.width > 0
                                      ? _videoController!.value.size.width
                                      : 1280,
                                  height:
                                      _videoController!.value.size.height > 0
                                      ? _videoController!.value.size.height
                                      : 720,
                                  child: AspectRatio(
                                    aspectRatio:
                                        _videoController!.value.aspectRatio > 0
                                        ? _videoController!.value.aspectRatio
                                        : 16 / 9,
                                    child: VideoPlayer(_videoController!),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),

              // Subtle dark vignette for text readability
              IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        _bgColor.withValues(alpha: 0.45),
                        _bgColor.withValues(alpha: 0.25),
                        _bgColor.withValues(alpha: 0.65),
                      ],
                    ),
                  ),
                ),
              ),

              // Foreground content respecting system status and navigation bars
              SafeArea(
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: isLandscape ? 32 : 24,
                    vertical: isLandscape ? 16 : 24,
                  ),
                  child: Column(
                    children: [
                      // Centered Welcome Text + Typing Title
                      Expanded(
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 640),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                FadeTransition(
                                  opacity: _welcomeFade,
                                  child: const Text(
                                    'WELCOME TO',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: _muted,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: 4.0,
                                    ),
                                  ),
                                ),
                                SizedBox(height: isLandscape ? 10 : 14),
                                AnimatedBuilder(
                                  animation: _cursorController,
                                  builder: (context, _) {
                                    return RichText(
                                      textAlign: TextAlign.center,
                                      text: TextSpan(
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: titleFontSize,
                                          fontWeight: FontWeight.bold,
                                          letterSpacing: 2.2,
                                          height: 1.25,
                                          shadows: [
                                            Shadow(
                                              color: _bgColor.withValues(
                                                alpha: 0.92,
                                              ),
                                              blurRadius: 14,
                                            ),
                                            Shadow(
                                              color: _cyan.withValues(
                                                alpha: 0.32,
                                              ),
                                              blurRadius: 14,
                                            ),
                                          ],
                                        ),
                                        children: [
                                          TextSpan(text: visibleTitle),
                                          if (_showCursor)
                                            TextSpan(
                                              text: '|',
                                              style: TextStyle(
                                                color: _cyan.withValues(
                                                  alpha: _typingComplete
                                                      ? 0.0
                                                      : 0.3 +
                                                            0.7 *
                                                                _cursorController
                                                                    .value,
                                                ),
                                                fontWeight: FontWeight.w400,
                                              ),
                                            ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),

                      // Bottom GET STARTED button
                      FadeTransition(
                        opacity: _ctaFade,
                        child: SlideTransition(
                          position: _ctaSlide,
                          child: SizedBox(
                            width: isLandscape ? 240 : double.infinity,
                            height: 50,
                            child: ElevatedButton(
                              key: const ValueKey('intro_get_started_button'),
                              onPressed: _handleGetStarted,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: _cyan,
                                foregroundColor: _bgColor,
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              child: const Text(
                                'GET STARTED',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 1.8,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
