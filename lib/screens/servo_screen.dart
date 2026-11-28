import 'package:flutter/material.dart';
import '../widgets/servo_slider.dart';

class ServoScreen extends StatefulWidget {
  const ServoScreen({super.key});

  @override
  State<ServoScreen> createState() => _ServoScreenState();
}

class _ServoScreenState extends State<ServoScreen> {
  final Map<String, double> angles = {
    'Base': 90,
    'Shoulder': 90,
    'Elbow': 90,
    'Wrist': 90,
    'Gripper': 90,
  };

  void updateAngle(String name, double value) {
    setState(() {
      angles[name] = value;
    });
  }

  void resetAngles() {
    setState(() {
      for (final key in angles.keys) {
        angles[key] = 90;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Servo Control',
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Control individual robotic arm motors',
              style: TextStyle(color: Colors.white54),
            ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF151F30),
                borderRadius: BorderRadius.circular(16),
              ),
              child: const Row(
                children: [
                  Icon(Icons.wifi_off, color: Colors.orange),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text('Demo Mode · ESP32 disconnected'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Motor Positions',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                TextButton.icon(
                  onPressed: resetAngles,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Reset'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ServoSlider(
              name: 'Base Rotation',
              description: 'Rotate the entire arm',
              icon: Icons.rotate_right,
              angle: angles['Base']!,
              onChanged: (v) => updateAngle('Base', v),
            ),
            ServoSlider(
              name: 'Shoulder',
              description: 'Raise and lower the arm',
              icon: Icons.accessibility_new,
              angle: angles['Shoulder']!,
              onChanged: (v) => updateAngle('Shoulder', v),
            ),
            ServoSlider(
              name: 'Elbow',
              description: 'Bend the robotic arm',
              icon: Icons.pan_tool_alt,
              angle: angles['Elbow']!,
              onChanged: (v) => updateAngle('Elbow', v),
            ),
            ServoSlider(
              name: 'Wrist',
              description: 'Adjust wrist position',
              icon: Icons.front_hand,
              angle: angles['Wrist']!,
              onChanged: (v) => updateAngle('Wrist', v),
            ),
            ServoSlider(
              name: 'Gripper',
              description: 'Open and close the gripper',
              icon: Icons.back_hand,
              angle: angles['Gripper']!,
              onChanged: (v) => updateAngle('Gripper', v),
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(15),
              decoration: BoxDecoration(
                color: const Color(0xFF151F30),
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Text(
                'These are simulated positions. '
                'Hardware movement will be enabled after ESP32 integration.',
                style: TextStyle(
                  color: Colors.white54,
                  fontSize: 12,
                ),
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
