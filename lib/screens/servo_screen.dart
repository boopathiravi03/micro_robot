import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/robot_provider.dart';
import '../services/esp32_service.dart';
import '../widgets/servo_slider.dart';

class ServoScreen extends StatelessWidget {
  const ServoScreen({super.key});

  void _showUnavailableMessage(BuildContext context, RobotProvider robot) {
    final message = robot.emergencyStopped
        ? 'Controls are locked by software Emergency Stop. Resume controls on the Control screen.'
        : 'Servo sliders are disabled in Preset Mode. Switch to Manual or Demo Mode in Settings.';

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _sendServoCommand(
    BuildContext context,
    RobotProvider robot,
    Esp32Service esp32,
    String jointKey,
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

    if (!robot.isJointCalibrated(jointKey)) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Calibration required for $jointKey before hardware movement. Configure in Settings.',
            ),
          ),
        );
      return;
    }

    if (robot.emergencyStopped) return;

    final profile = robot.profileFor(jointKey);
    final result = await esp32.sendCommand({
      'type': 'servo',
      if (profile != null) 'motor': profile.motorId,
      'servo': jointKey,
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

    if (!robot.isFullyCalibrated) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Calibration required for all 5 joints before hardware reset. Configure in Settings.',
            ),
          ),
        );
      return;
    }

    if (robot.emergencyStopped) return;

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
    final profiles = robot.servoProfiles;
    final canUseServos = robot.canUseServos;

    final String bannerText;
    final IconData bannerIcon;
    final Color bannerColor;

    if (robot.emergencyStopped) {
      bannerText =
          'Software Emergency Stop Active · Servo controls are locked until resumed.';
      bannerIcon = Icons.emergency;
      bannerColor = Colors.redAccent;
    } else if (robot.isPresetMode) {
      bannerText =
          'Preset Mode · Individual servo sliders are locked. Switch to Manual or Demo Mode in Settings.';
      bannerIcon = Icons.lock_outline;
      bannerColor = Colors.orange;
    } else if (robot.isDemoMode) {
      bannerText =
          'DEMO MODE · Simulated v4 angles only (${robot.calibratedJointCount}/5 calibrated)';
      bannerIcon = Icons.play_circle_outline;
      bannerColor = const Color(0xFF38BDF8);
    } else if (!robot.isFullyCalibrated) {
      bannerText =
          'Manual Mode · Calibration required (${robot.calibratedJointCount}/5 verified) before hardware movement.';
      bannerIcon = Icons.tune;
      bannerColor = Colors.orange;
    } else {
      bannerText = esp32.connected
          ? 'Manual Mode · ESP32 connected · 5/5 Calibrated'
          : 'Manual Mode · ESP32 disconnected (Connect in Settings)';
      bannerIcon = esp32.connected ? Icons.wifi : Icons.wifi_off;
      bannerColor = esp32.connected ? Colors.green : Colors.orange;
    }

    final jointConfigs = [
      ('Base', 'Rotate the arm', Icons.rotate_right),
      ('Shoulder', 'Raise and lower the arm', Icons.accessibility_new),
      ('Elbow', 'Bend the robotic arm', Icons.pan_tool_alt),
      ('Wrist', 'Adjust wrist position', Icons.front_hand),
      ('Gripper', 'Synchronized dual-finger linkage', Icons.back_hand),
    ];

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
              'Smart Robotic Arm v4 · 5-joint control',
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
                children: jointConfigs.map((cfg) {
                  final key = cfg.$1;
                  final actionDesc = cfg.$2;
                  final icon = cfg.$3;
                  final profile = profiles[key]!;
                  final calStatus = profile.isCalibrated
                      ? 'Calibrated (${profile.minLimit.round()}°–${profile.maxLimit.round()}°)'
                      : 'Uncalibrated · Demo range';

                  return ServoSlider(
                    name: profile.label,
                    description:
                        '${profile.motorId} (${profile.servoType}) · $actionDesc · $calStatus',
                    icon: icon,
                    angle: angles[key]!,
                    min: profile.minLimit,
                    max: profile.maxLimit,
                    onChanged: canUseServos
                        ? (v) => robot.updateAngle(key, v)
                        : null,
                    onChangeEnd: canUseServos
                        ? (v) =>
                              _sendServoCommand(context, robot, esp32, key, v)
                        : null,
                  );
                }).toList(),
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'Demo angles (0°–180°) are not verified mechanical travel limits until physical calibration is completed.',
              style: TextStyle(color: Colors.white54, fontSize: 12),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
