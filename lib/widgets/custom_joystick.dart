import 'package:flutter/material.dart';

class CustomJoystick extends StatefulWidget {
  final ValueChanged<Offset> onChanged;

  const CustomJoystick({
    super.key,
    required this.onChanged,
  });

  @override
  State<CustomJoystick> createState() => _CustomJoystickState();
}

class _CustomJoystickState extends State<CustomJoystick> {
  Offset position = Offset.zero;

  void updatePosition(Offset local, Size size) {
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
    final normalized = Offset(
      delta.dx / radius,
      -delta.dy / radius,
    );
    setState(() => position = normalized);
    widget.onChanged(normalized);
  }

  void reset() {
    setState(() => position = Offset.zero);
    widget.onChanged(Offset.zero);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(
          constraints.maxWidth,
          constraints.maxHeight,
        );
        return GestureDetector(
          onPanStart: (details) => updatePosition(details.localPosition, size),
          onPanUpdate: (details) => updatePosition(details.localPosition, size),
          onPanEnd: (_) => reset(),
          child: CustomPaint(
            size: size,
            painter: JoystickPainter(position),
          ),
        );
      },
    );
  }
}

class JoystickPainter extends CustomPainter {
  final Offset position;

  JoystickPainter(this.position);

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.shortestSide * 0.42;

    final basePaint = Paint()
      ..color = const Color(0xFF1E3048)
      ..style = PaintingStyle.fill;

    final borderPaint = Paint()
      ..color = const Color(0xFF38BDF8)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;

    canvas.drawCircle(center, radius, basePaint);
    canvas.drawCircle(center, radius, borderPaint);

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

    final knobRadius = radius * 0.30;
    final knobPosition = center +
        Offset(
          position.dx * radius * 0.75,
          -position.dy * radius * 0.75,
        );

    canvas.drawCircle(
      knobPosition,
      knobRadius,
      Paint()..color = const Color(0xFF38BDF8),
    );
    canvas.drawCircle(
      knobPosition,
      knobRadius,
      Paint()
        ..color = Colors.white
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(covariant JoystickPainter oldDelegate) {
    return oldDelegate.position != position;
  }
}
