import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/servo_model.dart';
import '../providers/robot_provider.dart';
import '../services/esp32_service.dart';
import '../widgets/custom_joystick.dart';

const Color gameBg = Color(0xFF0B1220);
const Color gamePanel = Color(0xFF151F30);
const Color gameBlue = Color(0xFF38BDF8);
const Color gameMuted = Color(0xFF94A3B8);

class JoystickScreen extends StatefulWidget {
  final VoidCallback onExit;

  const JoystickScreen({super.key, required this.onExit});

  @override
  State<JoystickScreen> createState() => _JoystickScreenState();
}

class _JoystickScreenState extends State<JoystickScreen> {
  static const Duration _joystickThrottle = Duration(milliseconds: 120);

  double x = 0;
  double y = 0;
  double speed = 50;
  DateTime? _lastJoystickSentAt;

  Future<void> _sendJoystickCommand(
    RobotProvider robot,
    Esp32Service esp32,
    Offset value,
  ) async {
    if (robot.isDemoMode ||
        !robot.canUseJoystick ||
        !esp32.connected ||
        !robot.isFullyCalibrated ||
        robot.emergencyStopped) {
      return;
    }

    final isNeutral = value == Offset.zero;
    final now = DateTime.now();
    if (!isNeutral &&
        _lastJoystickSentAt != null &&
        now.difference(_lastJoystickSentAt!) < _joystickThrottle) {
      return;
    }

    if (robot.emergencyStopped) return;

    _lastJoystickSentAt = now;
    final mappedX = double.parse(value.dx.toStringAsFixed(2));
    final mappedY = double.parse(value.dy.toStringAsFixed(2));
    final result = await esp32.sendCommand({
      'type': 'joystick',
      'x': mappedX,
      'y': mappedY,
      'base': mappedX,
      'shoulder': mappedY,
      'speed': speed.round(),
    });

    if (!result.success && mounted) {
      showCommandFeedback(context, result);
    }
  }

  Future<void> _sendGripperIntent(
    RobotProvider robot,
    Esp32Service esp32,
    GripperIntent intent,
  ) async {
    robot.setGripperIntent(intent);

    if (robot.isDemoMode || !robot.canUseJoystick) return;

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

    if (!robot.isJointCalibrated('Gripper')) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Calibration required for GRIPPER (M5) before hardware movement. Configure in Settings.',
            ),
          ),
        );
      return;
    }

    if (robot.emergencyStopped) return;

    final result = await esp32.sendCommand({
      'type': 'gripper',
      'action': intent.label,
      'open': intent == GripperIntent.open,
    });
    if (mounted) {
      showCommandFeedback(context, result);
    }
  }

  Future<void> _handleEmergencyStop(
    RobotProvider robot,
    Esp32Service esp32,
  ) async {
    setState(() {
      x = 0;
      y = 0;
    });
    robot.activateEmergencyStop();

    if (!robot.isDemoMode && esp32.connected) {
      final result = await esp32.sendCommand({'type': 'emergency_stop'});
      if (!result.success && mounted) {
        showCommandFeedback(context, result);
      }
    }
  }

  void _showUnavailableMessage(BuildContext context, RobotProvider robot) {
    final message = robot.emergencyStopped
        ? 'Controls are locked by software Emergency Stop. Tap RESUME CONTROLS to unlock.'
        : 'Joystick disabled in Preset Mode. Switch to Manual or Demo Mode in Settings.';

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final robot = context.watch<RobotProvider>();
    final esp32 = context.watch<Esp32Service>();
    final stopped = robot.emergencyStopped;
    final canControl = robot.canUseJoystick;
    final gripperIntent = robot.gripperIntent;

    final displayX = canControl ? x : 0.0;
    final displayY = canControl ? y : 0.0;

    final modeBadgeText = switch (robot.mode) {
      RobotMode.manual =>
        robot.isFullyCalibrated
            ? 'MANUAL MODE · CALIBRATED'
            : 'MANUAL MODE · UNCALIBRATED (${robot.calibratedJointCount}/5)',
      RobotMode.preset => 'PRESET MODE (LOCKED)',
      RobotMode.demo => 'DEMO MODE · SIMULATED',
    };

    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final joystickSize = [
            constraints.maxHeight * 0.52,
            constraints.maxWidth * 0.40,
            230.0,
          ].reduce((a, b) => a < b ? a : b);

          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Row(
              children: [
                // LEFT PANEL
                Expanded(
                  flex: 5,
                  child: Column(
                    children: [
                      Row(
                        children: [
                          IconButton(
                            onPressed: widget.onExit,
                            icon: const Icon(Icons.arrow_back, color: gameBlue),
                          ),
                          const Icon(Icons.gamepad, color: gameBlue, size: 27),
                          const SizedBox(width: 10),
                          const Flexible(
                            child: Text(
                              'MICRO ROBOT',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 2,
                              ),
                            ),
                          ),
                          const Spacer(),
                          Icon(
                            esp32.connected ? Icons.wifi : Icons.wifi_off,
                            color: esp32.connected
                                ? Colors.green
                                : Colors.orange,
                            size: 18,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            esp32.connected ? 'CONNECTED' : 'OFFLINE',
                            style: TextStyle(
                              color: esp32.connected
                                  ? Colors.green
                                  : Colors.orange,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),

                      Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: const EdgeInsets.only(left: 12),
                          child: Text(
                            modeBadgeText,
                            style: TextStyle(
                              color:
                                  robot.isPresetMode ||
                                      (robot.isManualMode &&
                                          !robot.isFullyCalibrated)
                                  ? Colors.orange
                                  : robot.isDemoMode
                                  ? gameBlue
                                  : gameMuted,
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 1.5,
                            ),
                          ),
                        ),
                      ),

                      const SizedBox(height: 5),

                      const Text(
                        'BASE (X) · SHOULDER (Y)',
                        style: TextStyle(
                          color: gameBlue,
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.5,
                        ),
                      ),

                      Expanded(
                        child: Center(
                          child: GestureDetector(
                            onTap: canControl
                                ? null
                                : () => _showUnavailableMessage(context, robot),
                            child: SizedBox(
                              width: joystickSize,
                              height: joystickSize,
                              child: CustomJoystick(
                                enabled: canControl,
                                onChanged: (value) {
                                  setState(() {
                                    x = value.dx;
                                    y = value.dy;
                                  });
                                  _sendJoystickCommand(robot, esp32, value);
                                },
                              ),
                            ),
                          ),
                        ),
                      ),

                      Text(
                        'BASE: ${displayX.toStringAsFixed(2)}    SHOULDER: ${displayY.toStringAsFixed(2)}',
                        style: const TextStyle(
                          color: gameMuted,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),

                      const SizedBox(height: 5),
                    ],
                  ),
                ),

                const SizedBox(width: 24),

                // RIGHT PANEL
                Expanded(
                  flex: 4,
                  child: Center(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'ROBOT CONTROLS',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 1,
                            ),
                          ),

                          const SizedBox(height: 12),

                          // SPEED CONTROL
                          GestureDetector(
                            onTap: canControl
                                ? null
                                : () => _showUnavailableMessage(context, robot),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: gamePanel,
                                borderRadius: BorderRadius.circular(15),
                                border: Border.all(color: Colors.white10),
                              ),
                              child: Column(
                                children: [
                                  Row(
                                    children: [
                                      const Icon(
                                        Icons.speed,
                                        color: gameBlue,
                                        size: 20,
                                      ),
                                      const SizedBox(width: 9),
                                      const Expanded(
                                        child: Text(
                                          'MOVEMENT SPEED',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                      Text(
                                        '${speed.round()}%',
                                        style: const TextStyle(
                                          color: gameBlue,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ],
                                  ),
                                  SizedBox(
                                    height: 35,
                                    child: Slider(
                                      value: speed,
                                      min: 10,
                                      max: 100,
                                      divisions: 9,
                                      activeColor: gameBlue,
                                      onChanged: canControl
                                          ? (value) {
                                              setState(() => speed = value);
                                            }
                                          : null,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),

                          const SizedBox(height: 12),

                          // GRIPPER CONTROL
                          GestureDetector(
                            onTap: canControl
                                ? null
                                : () => _showUnavailableMessage(context, robot),
                            child: Container(
                              padding: const EdgeInsets.all(13),
                              decoration: BoxDecoration(
                                color: gamePanel,
                                borderRadius: BorderRadius.circular(15),
                                border: Border.all(color: Colors.white10),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'GRIPPER (M5 · LINKAGE)',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: _button(
                                          'OPEN',
                                          Icons.open_in_full,
                                          gripperIntent == GripperIntent.open,
                                          canControl,
                                          () => _sendGripperIntent(
                                            robot,
                                            esp32,
                                            GripperIntent.open,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: _button(
                                          'CLOSE',
                                          Icons.close_fullscreen,
                                          gripperIntent == GripperIntent.close,
                                          canControl,
                                          () => _sendGripperIntent(
                                            robot,
                                            esp32,
                                            GripperIntent.close,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: _button(
                                          'STOP',
                                          Icons.pause_circle_outline,
                                          gripperIntent == GripperIntent.stop,
                                          canControl,
                                          () => _sendGripperIntent(
                                            robot,
                                            esp32,
                                            GripperIntent.stop,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),

                          const SizedBox(height: 12),

                          // EMERGENCY STOP / RESUME BUTTON
                          SizedBox(
                            width: double.infinity,
                            height: 48,
                            child: ElevatedButton.icon(
                              onPressed: stopped
                                  ? robot.resumeControls
                                  : () => _handleEmergencyStop(robot, esp32),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: stopped
                                    ? Colors.green.shade800
                                    : Colors.red.shade800,
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              icon: Icon(
                                stopped ? Icons.play_arrow : Icons.emergency,
                              ),
                              label: Text(
                                stopped ? 'RESUME CONTROLS' : 'EMERGENCY STOP',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),

                          if (stopped)
                            const Padding(
                              padding: EdgeInsets.only(top: 8),
                              child: Text(
                                'SOFTWARE E-STOP ACTIVE (NOT A POWER CUTOFF)',
                                style: TextStyle(
                                  color: Colors.redAccent,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            )
                          else if (robot.isPresetMode)
                            const Padding(
                              padding: EdgeInsets.only(top: 8),
                              child: Text(
                                'PRESET MODE · JOYSTICK LOCKED',
                                style: TextStyle(
                                  color: Colors.orange,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _button(
    String label,
    IconData icon,
    bool active,
    bool enabled,
    VoidCallback onTap,
  ) {
    return ElevatedButton(
      onPressed: enabled ? onTap : null,
      style: ElevatedButton.styleFrom(
        backgroundColor: active
            ? gameBlue.withValues(alpha: 0.18)
            : const Color(0xFF202C3D),
        foregroundColor: active ? gameBlue : Colors.white70,
        padding: const EdgeInsets.symmetric(vertical: 11),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      child: Column(
        children: [
          Icon(icon, size: 18),
          const SizedBox(height: 3),
          Text(
            label,
            style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }
}
