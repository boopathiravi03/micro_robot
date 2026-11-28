import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/robot_provider.dart';
import '../services/esp32_service.dart';
import '../widgets/servo_slider.dart';

class ServoScreen extends StatelessWidget {
  const ServoScreen({super.key});

  void _showUnavailableMessage(BuildContext context, RobotProvider robot) {
    final message = robot.emergencyStopped
        ? 'Controls are locked by Emergency Stop. Resume controls on the Control screen.'
        : 'Servo sliders are disabled in Preset Mode. Switch to Manual or Demo Mode in Settings.';

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _sendServoCommand(
    BuildContext context,
    RobotProvider robot,
    Esp32Service esp32,
    String servo,
    double angle,
  ) async {
    if (robot.isDemoMode || !robot.canUseServos) return;

    if (!esp32.connected) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'ESP32 not connected. Connect in Settings to send hardware commands.',
            ),
          ),
        );
      return;
    }

    final result = await esp32.sendCommand({
      'type': 'servo',
      'servo': servo,
      'angle': angle.round(),
    });

    if (context.mounted) {
      showCommandFeedback(context, result);
    }
  }

  Future<void> _handleReset(
    BuildContext context,
    RobotProvider robot,
    Esp32Service esp32,
  ) async {
    if (!robot.canUseServos) return;

    if (robot.isDemoMode) {
      robot.resetAngles();
      return;
    }

    if (!esp32.connected) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'ESP32 not connected. Connect in Settings to send hardware commands.',
            ),
          ),
        );
      return;
    }

    final result = await esp32.sendCommand({'type': 'reset'});
    if (result.success) {
      robot.resetAngles();
    }
    if (context.mounted) {
      showCommandFeedback(context, result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final robot = context.watch<RobotProvider>();
    final esp32 = context.watch<Esp32Service>();
    final angles = robot.angles;
    final canUseServos = robot.canUseServos;

    final String bannerText;
    final IconData bannerIcon;
    final Color bannerColor;

    if (robot.emergencyStopped) {
      bannerText =
          'Emergency Stop Active · Servo controls are locked until resumed.';
      bannerIcon = Icons.emergency;
      bannerColor = Colors.redAccent;
    } else if (robot.isPresetMode) {
      bannerText =
          'Preset Mode · Individual servo sliders are locked. Switch to Manual or Demo Mode in Settings.';
      bannerIcon = Icons.lock_outline;
      bannerColor = Colors.orange;
    } else if (robot.isDemoMode) {
      bannerText =
          'DEMO MODE · Simulated positions only (${esp32.connected ? "ESP32 connected" : "ESP32 disconnected"})';
      bannerIcon = Icons.play_circle_outline;
      bannerColor = const Color(0xFF38BDF8);
    } else {
      bannerText = esp32.connected
          ? 'Manual Mode · ESP32 connected'
          : 'Manual Mode · ESP32 disconnected (Connect in Settings)';
      bannerIcon = esp32.connected ? Icons.wifi : Icons.wifi_off;
      bannerColor = esp32.connected ? Colors.green : Colors.orange;
    }

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Servo Control',
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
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
              child: Row(
                children: [
                  if (esp32.sendingCommand)
                    const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else
                    Icon(bannerIcon, color: bannerColor),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      esp32.sendingCommand
                          ? 'Sending command to ESP32...'
                          : bannerText,
                      style: const TextStyle(fontSize: 13),
                    ),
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
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
                ),
                TextButton.icon(
                  onPressed: canUseServos && !esp32.sendingCommand
                      ? () => _handleReset(context, robot, esp32)
                      : null,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Reset'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: canUseServos
                  ? null
                  : () => _showUnavailableMessage(context, robot),
              child: Column(
                children: [
                  ServoSlider(
                    name: 'Base Rotation',
                    description: 'Rotate the entire arm',
                    icon: Icons.rotate_right,
                    angle: angles['Base']!,
                    onChanged: canUseServos
                        ? (v) => robot.updateAngle('Base', v)
                        : null,
                    onChangeEnd: canUseServos
                        ? (v) => _sendServoCommand(
                            context,
                            robot,
                            esp32,
                            'Base',
                            v,
                          )
                        : null,
                  ),
                  ServoSlider(
                    name: 'Shoulder',
                    description: 'Raise and lower the arm',
                    icon: Icons.accessibility_new,
                    angle: angles['Shoulder']!,
                    onChanged: canUseServos
                        ? (v) => robot.updateAngle('Shoulder', v)
                        : null,
                    onChangeEnd: canUseServos
                        ? (v) => _sendServoCommand(
                            context,
                            robot,
                            esp32,
                            'Shoulder',
                            v,
                          )
                        : null,
                  ),
                  ServoSlider(
                    name: 'Elbow',
                    description: 'Bend the robotic arm',
                    icon: Icons.pan_tool_alt,
                    angle: angles['Elbow']!,
                    onChanged: canUseServos
                        ? (v) => robot.updateAngle('Elbow', v)
                        : null,
                    onChangeEnd: canUseServos
                        ? (v) => _sendServoCommand(
                            context,
                            robot,
                            esp32,
                            'Elbow',
                            v,
                          )
                        : null,
                  ),
                  ServoSlider(
                    name: 'Wrist',
                    description: 'Adjust wrist position',
                    icon: Icons.front_hand,
                    angle: angles['Wrist']!,
                    onChanged: canUseServos
                        ? (v) => robot.updateAngle('Wrist', v)
                        : null,
                    onChangeEnd: canUseServos
                        ? (v) => _sendServoCommand(
                            context,
                            robot,
                            esp32,
                            'Wrist',
                            v,
                          )
                        : null,
                  ),
                  ServoSlider(
                    name: 'Gripper',
                    description: 'Open and close the gripper',
                    icon: Icons.back_hand,
                    angle: angles['Gripper']!,
                    onChanged: canUseServos
                        ? (v) => robot.updateAngle('Gripper', v)
                        : null,
                    onChangeEnd: canUseServos
                        ? (v) => _sendServoCommand(
                            context,
                            robot,
                            esp32,
                            'Gripper',
                            v,
                          )
                        : null,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'These are simulated positions until connected to an ESP32.',
              style: TextStyle(color: Colors.white54, fontSize: 12),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
