import 'package:flutter/material.dart';

class ServoSlider extends StatelessWidget {
  final String name;
  final String description;
  final IconData icon;
  final double angle;
  final double min;
  final double max;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;

  const ServoSlider({
    super.key,
    required this.name,
    required this.description,
    required this.icon,
    required this.angle,
    this.min = 0,
    this.max = 180,
    required this.onChanged,
    this.onChangeEnd,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    final accent = enabled ? const Color(0xFF38BDF8) : Colors.white38;

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF151F30),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                        color: enabled ? Colors.white : Colors.white54,
                      ),
                    ),
                    Text(
                      description,
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                '${angle.round()}°',
                style: TextStyle(
                  color: accent,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          Slider(
            value: angle.clamp(min, max).toDouble(),
            min: min,
            max: max,
            divisions: (max - min).round().clamp(1, 180),
            activeColor: const Color(0xFF38BDF8),
            onChanged: onChanged,
            onChangeEnd: onChangeEnd,
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${min.round()}°',
                style: const TextStyle(color: Colors.white38),
              ),
              Text(
                '${((min + max) / 2).round()}°',
                style: const TextStyle(color: Colors.white38),
              ),
              Text(
                '${max.round()}°',
                style: const TextStyle(color: Colors.white38),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
