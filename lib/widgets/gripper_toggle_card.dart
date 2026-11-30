import 'dart:math' as math;
import 'package:flutter/material.dart';

class GripperToggleCard extends StatefulWidget {
  final bool isOpen;
  final bool enabled;
  final bool busy;
  final VoidCallback onTap;

  const GripperToggleCard({
    super.key,
    required this.isOpen,
    required this.enabled,
    required this.busy,
    required this.onTap,
  });

  @override
  State<GripperToggleCard> createState() => _GripperToggleCardState();
}

class _GripperToggleCardState extends State<GripperToggleCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _openFactor;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
      value: widget.isOpen ? 1.0 : 0.0,
    );
    _openFactor = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeInOutCubic,
    );
  }

  @override
  void didUpdateWidget(covariant GripperToggleCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isOpen != widget.isOpen) {
      if (widget.isOpen) {
        _controller.forward();
      } else {
        _controller.reverse();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cyan = const Color(0xFF38BDF8);
    final accent = widget.enabled ? cyan : Colors.white38;
    final stateLabel = widget.isOpen ? 'OPEN' : 'CLOSED';
    final nextActionLabel = widget.isOpen ? 'TAP TO CLOSE' : 'TAP TO OPEN';

    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: const ValueKey('gripper_toggle_button'),
        onTap: widget.enabled && !widget.busy ? widget.onTap : null,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: widget.enabled
                  ? [cyan.withValues(alpha: 0.14), const Color(0xFF0E182A)]
                  : const [Color(0xFF141D2D), Color(0xFF0E1523)],
            ),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: widget.enabled
                  ? cyan.withValues(alpha: 0.65)
                  : Colors.white12,
              width: 1.4,
            ),
            boxShadow: widget.enabled
                ? [
                    BoxShadow(
                      color: cyan.withValues(alpha: 0.16),
                      blurRadius: 10,
                      spreadRadius: 0,
                    ),
                  ]
                : null,
          ),
          child: Row(
            children: [
              Expanded(
                flex: 5,
                child: SizedBox(
                  height: 68,
                  child: AnimatedBuilder(
                    animation: _openFactor,
                    builder: (context, _) {
                      return CustomPaint(
                        painter: _GripperLinkagePainter(
                          openFactor: _openFactor.value,
                          enabled: widget.enabled,
                        ),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 5,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'GRIPPER',
                      style: TextStyle(
                        color: widget.enabled ? Colors.white70 : Colors.white38,
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.0,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      stateLabel,
                      style: TextStyle(
                        color: accent,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.0,
                      ),
                    ),
                    const SizedBox(height: 3),
                    widget.busy
                        ? SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: cyan,
                            ),
                          )
                        : Text(
                            nextActionLabel,
                            style: TextStyle(
                              color: widget.enabled
                                  ? Colors.white60
                                  : Colors.white30,
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 0.6,
                            ),
                          ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GripperLinkagePainter extends CustomPainter {
  final double openFactor;
  final bool enabled;

  const _GripperLinkagePainter({
    required this.openFactor,
    required this.enabled,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final baseY = size.height * 0.88;
    final cyan = enabled ? const Color(0xFF38BDF8) : Colors.white38;

    // Subtle glow behind gripper
    if (enabled) {
      canvas.drawCircle(
        Offset(cx, size.height * 0.45),
        size.shortestSide * 0.36,
        Paint()
          ..color = cyan.withValues(alpha: 0.14)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
      );
    }

    // Mechanical linkage base hub
    final hubRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(cx, baseY - 6),
        width: size.width * 0.34,
        height: 16,
      ),
      const Radius.circular(4),
    );
    canvas.drawRRect(hubRect, Paint()..color = const Color(0xFF334155));
    canvas.drawRRect(
      hubRect,
      Paint()
        ..color = cyan.withValues(alpha: 0.5)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );

    // Center servo horn pivot
    canvas.drawCircle(
      Offset(cx, baseY - 12),
      6,
      Paint()..color = const Color(0xFF64748B),
    );
    canvas.drawCircle(Offset(cx, baseY - 12), 2.5, Paint()..color = cyan);

    // Synchronized dual curved fingers:
    // openFactor = 0.0 -> fingers together (closed)
    // openFactor = 1.0 -> fingers spread apart (open)
    final spreadAngle = 0.08 + openFactor * 0.48; // radians from vertical
    final fingerLength = size.height * 0.56;

    for (final side in [-1.0, 1.0]) {
      final pivot = Offset(cx + side * 7, baseY - 13);
      final knuckle = Offset(
        pivot.dx + side * math.sin(spreadAngle) * fingerLength * 0.62,
        pivot.dy - math.cos(spreadAngle) * fingerLength * 0.62,
      );
      final tip = Offset(
        knuckle.dx - side * math.sin(spreadAngle * 0.45) * fingerLength * 0.42,
        knuckle.dy - math.cos(spreadAngle * 0.35) * fingerLength * 0.42,
      );

      final fingerPath = Path()
        ..moveTo(pivot.dx, pivot.dy)
        ..lineTo(knuckle.dx, knuckle.dy)
        ..lineTo(tip.dx, tip.dy);

      // Glow stroke
      canvas.drawPath(
        fingerPath,
        Paint()
          ..color = cyan.withValues(alpha: 0.35)
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = 8,
      );

      // Metallic finger body
      canvas.drawPath(
        fingerPath,
        Paint()
          ..color = enabled ? const Color(0xFFE2E8F0) : Colors.white38
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = 4.5,
      );

      // Pivot & knuckle pins
      canvas.drawCircle(pivot, 3, Paint()..color = cyan);
      canvas.drawCircle(knuckle, 2.5, Paint()..color = cyan);
    }
  }

  @override
  bool shouldRepaint(covariant _GripperLinkagePainter oldDelegate) {
    return oldDelegate.openFactor != openFactor ||
        oldDelegate.enabled != enabled;
  }
}
