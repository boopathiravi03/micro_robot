import 'package:flutter/material.dart';

class CustomJoystick extends StatefulWidget {
  final ValueChanged<Offset> onChanged;
  final VoidCallback? onReleased;
  final bool enabled;

  const CustomJoystick({
    super.key,
    required this.onChanged,
    this.onReleased,
    this.enabled = true,
  });

  @override
  State<CustomJoystick> createState() => _CustomJoystickState();
}

class _CustomJoystickState extends State<CustomJoystick> {
  Offset position = Offset.zero;
  bool _isDragging = false;

  @override
  void didUpdateWidget(covariant CustomJoystick oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (!widget.enabled) {
      position = Offset.zero;
      _isDragging = false;
    }
  }

  void updatePosition(Offset local, Size size) {
    if (!widget.enabled) return;
    _isDragging = true;

    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.shortestSide * 0.35;

    var delta = local - center;
    final distance = delta.distance;

    if (distance > radius) {
      delta = Offset(
        delta.dx * radius / distance,
        delta.dy * radius / distance,
      );
    }

    final normalized = Offset(delta.dx / radius, -delta.dy / radius);

    setState(() => position = normalized);
    widget.onChanged(normalized);
  }

  void reset() {
    if (!_isDragging && position == Offset.zero) return;
    _isDragging = false;
    setState(() => position = Offset.zero);
    widget.onChanged(Offset.zero);
    widget.onReleased?.call();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);

        return Listener(
          onPointerUp: widget.enabled ? (_) => reset() : null,
          onPointerCancel: widget.enabled ? (_) => reset() : null,
          child: GestureDetector(
            onPanStart: widget.enabled
                ? (details) => updatePosition(details.localPosition, size)
                : null,
            onPanUpdate: widget.enabled
                ? (details) => updatePosition(details.localPosition, size)
                : null,
            onPanEnd: widget.enabled ? (_) => reset() : null,
            onPanCancel: widget.enabled ? () => reset() : null,
            child: CustomPaint(
              size: size,
              painter: JoystickPainter(position, enabled: widget.enabled),
            ),
          ),
        );
      },
    );
  }
}

class JoystickPainter extends CustomPainter {
  final Offset position;
  final bool enabled;

  JoystickPainter(this.position, {this.enabled = true});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.shortestSide * 0.42;

    final primaryColor = enabled ? const Color(0xFF38BDF8) : Colors.redAccent;

    // Subtle outer glow
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = primaryColor.withValues(alpha: 0.16)
        ..maskFilter = const MaskFilter.blur(BlurStyle.outer, 8),
    );

    // Deep dark radial base
    final basePaint = Paint()
      ..shader = const RadialGradient(
        colors: [Color(0xFF17263D), Color(0xFF0D1727)],
      ).createShader(Rect.fromCircle(center: center, radius: radius));

    final borderPaint = Paint()
      ..color = primaryColor.withValues(alpha: 0.85)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;

    canvas.drawCircle(center, radius, basePaint);
    canvas.drawCircle(center, radius, borderPaint);

    // Subtle inner guide rings
    final innerRingPaint = Paint()
      ..color = primaryColor.withValues(alpha: 0.16)
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    canvas.drawCircle(center, radius * 0.68, innerRingPaint);
    canvas.drawCircle(center, radius * 0.34, innerRingPaint);

    // Directional crosshair markings
    final linePaint = Paint()
      ..color = Colors.white12
      ..strokeWidth = 1;

    canvas.drawLine(
      Offset(center.dx - radius, center.dy),
      Offset(center.dx + radius, center.dy),
      linePaint,
    );

    canvas.drawLine(
      Offset(center.dx, center.dy - radius),
      Offset(center.dx, center.dy + radius),
      linePaint,
    );

    // Center dot
    canvas.drawCircle(
      center,
      3,
      Paint()..color = primaryColor.withValues(alpha: 0.45),
    );

    final knobRadius = radius * 0.28;

    final knobPosition =
        center +
        Offset(position.dx * radius * 0.72, -position.dy * radius * 0.72);

    // Knob glow
    canvas.drawCircle(
      knobPosition,
      knobRadius + 2,
      Paint()
        ..color = primaryColor.withValues(alpha: 0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );

    // Polished gradient thumb knob
    final knobRect = Rect.fromCircle(center: knobPosition, radius: knobRadius);
    canvas.drawCircle(
      knobPosition,
      knobRadius,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.3, -0.3),
          colors: enabled
              ? const [Color(0xFF7DD3FC), Color(0xFF38BDF8), Color(0xFF0284C7)]
              : const [Color(0xFFFCA5A5), Color(0xFFEF4444), Color(0xFF991B1B)],
        ).createShader(knobRect),
    );

    canvas.drawCircle(
      knobPosition,
      knobRadius,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.8)
        ..strokeWidth = 1.5
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(covariant JoystickPainter oldDelegate) {
    return oldDelegate.position != position || oldDelegate.enabled != enabled;
  }
}
