import 'package:flutter/material.dart';

class ServoSlider extends StatelessWidget {
  final String name;
  final String description;
  final IconData icon;
  final double angle;
  final ValueChanged<double> onChanged;

  const ServoSlider({
    super.key,
    required this.name,
    required this.description,
    required this.icon,
    required this.angle,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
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
                  color: const Color(0xFF38BDF8).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: const Color(0xFF38BDF8)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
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
                style: const TextStyle(
                  color: Color(0xFF38BDF8),
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          Slider(
            value: angle,
            min: 0,
            max: 180,
            divisions: 180,
            activeColor: const Color(0xFF38BDF8),
            onChanged: onChanged,
          ),
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('0°', style: TextStyle(color: Colors.white38)),
              Text('90°', style: TextStyle(color: Colors.white38)),
              Text('180°', style: TextStyle(color: Colors.white38)),
            ],
          ),
        ],
      ),
    );
  }
}
