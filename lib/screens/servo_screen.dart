import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/servo_model.dart';
import '../providers/robot_provider.dart';
import '../services/esp32_service.dart';

class ServoScreen extends StatefulWidget {
  const ServoScreen({super.key});

  @override
  State<ServoScreen> createState() => _ServoScreenState();
}

class _ServoScreenState extends State<ServoScreen> {
  final Map<String, MotorDirection> _selectedDirections = {
    for (final j in RobotJoint.values) j.key: MotorDirection.clockwise,
  };
  final Map<String, double> _selectedSpeeds = {
    for (final j in RobotJoint.values)
      j.key: Robot3DofConfig.defaultInitialSpeedLimit,
  };
  final Map<String, int> _selectedDurationsMs = {
    for (final j in RobotJoint.values) j.key: j.defaultPulseDurationMs,
  };
  final Map<String, Timer> _autoStopTimers = {};

  @override
  void deactivate() {
    _cancelAllTimers();
    super.deactivate();
  }

  @override
  void dispose() {
    _cancelAllTimers();
    super.dispose();
  }

  void _cancelAllTimers() {
    for (final timer in _autoStopTimers.values) {
      timer.cancel();
    }
    _autoStopTimers.clear();
  }

  void _showUnavailableMessage(BuildContext context, RobotProvider robot) {
    final message = robot.emergencyStopped
        ? 'Controls are locked by software Emergency Stop. Resume controls on the Control screen.'
        : 'Motor controls are disabled in Preset Mode. Switch to Manual or Demo Mode in Settings.';

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _startTimedMotor(
    BuildContext context,
    RobotProvider robot,
    Esp32Service esp32,
    RobotJoint joint,
  ) async {
    if (!robot.canUseServos || robot.emergencyStopped) return;

    final dir = _selectedDirections[joint.key] ?? MotorDirection.clockwise;
    final speed = (_selectedSpeeds[joint.key] ?? 35.0).round().clamp(0, 100);
    final durationMs = (_selectedDurationsMs[joint.key] ?? 350).clamp(
      100,
      2000,
    );

    if (dir == MotorDirection.stop || speed == 0) {
      await _stopMotor(context, robot, esp32, joint);
      return;
    }

    if (!robot.isDemoMode && !esp32.connected) {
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

    _autoStopTimers[joint.key]?.cancel();

    if (!robot.isDemoMode) {
      final result = await esp32.sendMotorSpeedCommand(
        motorId: joint.motorId,
        jointKey: joint.key,
        direction: dir,
        speedPercent: speed,
        durationMs: durationMs,
      );
      if (!mounted) return;
      if (!result.success) {
        if (context.mounted) {
          showCommandFeedback(context, result);
        }
        return;
      }
    }

    robot.updateMotorState(
      joint.key,
      direction: dir,
      speedPercent: speed.toDouble(),
      isRunning: true,
      commandDuration: Duration(milliseconds: durationMs),
    );

    _autoStopTimers[joint.key] = Timer(Duration(milliseconds: durationMs), () {
      _autoStopTimers.remove(joint.key);
      if (mounted) {
        _stopMotor(context, robot, esp32, joint);
      }
    });
  }

  Future<void> _stopMotor(
    BuildContext context,
    RobotProvider robot,
    Esp32Service esp32,
    RobotJoint joint,
  ) async {
    _autoStopTimers[joint.key]?.cancel();
    _autoStopTimers.remove(joint.key);

    if (joint == RobotJoint.gripper) {
      robot.setGripperIntent(GripperIntent.stop);
    } else {
      robot.updateMotorState(
        joint.key,
        direction: MotorDirection.stop,
        speedPercent: 0.0,
        isRunning: false,
      );
    }

    if (!robot.isDemoMode && esp32.connected && !robot.emergencyStopped) {
      final result = joint == RobotJoint.gripper
          ? await esp32.sendGripperCommand(action: 'stop')
          : await esp32.sendMotorSpeedCommand(
              motorId: joint.motorId,
              jointKey: joint.key,
              direction: MotorDirection.stop,
              speedPercent: 0,
            );
      if (context.mounted) {
        showCommandFeedback(context, result);
      }
    }
  }

  Future<void> _sendGripperPulse(
    BuildContext context,
    RobotProvider robot,
    Esp32Service esp32,
    GripperIntent intent,
  ) async {
    if (!robot.canUseServos || robot.emergencyStopped) return;
    _autoStopTimers[RobotJoint.gripper.key]?.cancel();
    _autoStopTimers.remove(RobotJoint.gripper.key);

    if (!robot.isDemoMode && !esp32.connected) {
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

    if (!robot.isDemoMode) {
      final result = await esp32.sendGripperCommand(
        action: intent.label.toLowerCase(),
      );
      if (!mounted) return;
      if (result.success) {
        robot.setGripperIntent(intent);
      }
      if (context.mounted) {
        showCommandFeedback(context, result);
      }
    } else {
      robot.setGripperIntent(intent);
    }
  }

  Future<void> _handleStopAll(
    BuildContext context,
    RobotProvider robot,
    Esp32Service esp32,
  ) async {
    _cancelAllTimers();
    robot.stopAllMotorsLocal();

    if (robot.isDemoMode) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(content: Text('All motors stopped (Demo Mode).')),
          );
      }
      return;
    }

    if (!esp32.connected) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text(
                'ESP32 not connected. Connect in Settings to send hardware stop.',
              ),
            ),
          );
      }
      return;
    }

    final result = await esp32.sendStopAll();
    if (context.mounted) {
      showCommandFeedback(context, result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final robot = context.watch<RobotProvider>();
    final esp32 = context.watch<Esp32Service>();
    final canUseServos = robot.canUseServos;

    final String bannerText;
    final IconData bannerIcon;
    final Color bannerColor;

    if (robot.emergencyStopped) {
      bannerText =
          'Software Emergency Stop Active · Motor controls are locked until resumed.';
      bannerIcon = Icons.emergency;
      bannerColor = Colors.redAccent;
    } else if (robot.isPresetMode) {
      bannerText =
          'Preset Mode · Individual motor controls are locked. Switch to Manual or Demo Mode in Settings.';
      bannerIcon = Icons.lock_outline;
      bannerColor = Colors.orange;
    } else if (robot.isDemoMode) {
      bannerText =
          'DEMO MODE · Simulated 360° continuous speed & timed pulses only.';
      bannerIcon = Icons.play_circle_outline;
      bannerColor = const Color(0xFF38BDF8);
    } else {
      bannerText = esp32.connected
          ? 'Manual Mode · ESP32 connected · 360° Continuous Speed Control'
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
              'Motor Control',
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            const Text(
              '360° Continuous-Rotation Servos · Direction, Speed & Timed Stop',
              style: TextStyle(color: Colors.white54),
            ),
            const SizedBox(height: 16),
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
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  '4-Channel Continuous Motors',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                ElevatedButton.icon(
                  key: const ValueKey('servo_stop_all_button'),
                  onPressed: () => _handleStopAll(context, robot, esp32),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.orange.shade800,
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.stop_circle_outlined, size: 18),
                  label: const Text('STOP ALL'),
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
                children: RobotJoint.values.map((joint) {
                  final motor = robot.motorFor(joint.key)!;
                  final selectedDir =
                      _selectedDirections[joint.key] ??
                      MotorDirection.clockwise;
                  final selectedSpeed =
                      _selectedSpeeds[joint.key] ??
                      Robot3DofConfig.defaultInitialSpeedLimit;
                  final selectedDurationMs =
                      _selectedDurationsMs[joint.key] ??
                      joint.defaultPulseDurationMs;

                  return _buildMotorCard(
                    context,
                    robot: robot,
                    esp32: esp32,
                    joint: joint,
                    motor: motor,
                    selectedDir: selectedDir,
                    selectedSpeed: selectedSpeed,
                    selectedDurationMs: selectedDurationMs,
                    enabled: canUseServos,
                  );
                }).toList(),
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'Continuous-rotation servos have no absolute angle sensor or fixed home position. Motors automatically stop after the selected timed duration.',
              style: TextStyle(color: Colors.white54, fontSize: 12),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMotorCard(
    BuildContext context, {
    required RobotProvider robot,
    required Esp32Service esp32,
    required RobotJoint joint,
    required ContinuousServoMotor motor,
    required MotorDirection selectedDir,
    required double selectedSpeed,
    required int selectedDurationMs,
    required bool enabled,
  }) {
    const cyan = Color(0xFF38BDF8);
    final statusColor = motor.isRunning ? Colors.greenAccent : Colors.white54;
    final stateText = motor.isRunning
        ? 'RUNNING · ${motor.direction.label} ${motor.speedPercent.round()}%'
        : 'STOPPED';

    return Container(
      key: ValueKey('motor_card_${joint.motorId}'),
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF151F30),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: motor.isRunning ? cyan.withValues(alpha: 0.6) : Colors.white10,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${joint.motorId} · ${joint.key} (GPIO ${joint.defaultGpio})',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      joint == RobotJoint.gripper
                          ? '360° Continuous · Firmware default 350ms pulse · ${motor.lastCommand}'
                          : '360° Continuous · Neutral ${motor.neutralPulseMicroseconds}µs',
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  stateText,
                  style: TextStyle(
                    color: statusColor,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: SegmentedButton<MotorDirection>(
                  segments: const [
                    ButtonSegment(
                      value: MotorDirection.counterClockwise,
                      label: Text('CCW'),
                    ),
                    ButtonSegment(
                      value: MotorDirection.stop,
                      label: Text('STOP'),
                    ),
                    ButtonSegment(
                      value: MotorDirection.clockwise,
                      label: Text('CW'),
                    ),
                  ],
                  selected: {selectedDir},
                  onSelectionChanged: enabled
                      ? (selection) {
                          final next = selection.first;
                          setState(() => _selectedDirections[joint.key] = next);
                          if (next == MotorDirection.stop) {
                            _stopMotor(context, robot, esp32, joint);
                          }
                        }
                      : null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              const Text(
                'Speed',
                style: TextStyle(color: Colors.white70, fontSize: 13),
              ),
              Expanded(
                child: Slider(
                  key: ValueKey('motor_speed_${joint.motorId}'),
                  value: selectedSpeed.clamp(0.0, 100.0),
                  min: 0,
                  max: 100,
                  divisions: 20,
                  activeColor: cyan,
                  onChanged: enabled
                      ? (v) => setState(() => _selectedSpeeds[joint.key] = v)
                      : null,
                ),
              ),
              SizedBox(
                width: 44,
                child: Text(
                  '${selectedSpeed.round()}%',
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    color: cyan,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          Row(
            children: [
              const Text(
                'Duration',
                style: TextStyle(color: Colors.white70, fontSize: 13),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Wrap(
                  spacing: 6,
                  children: [150, 250, 350, 500, 1000].map((ms) {
                    final selected = selectedDurationMs == ms;
                    return ChoiceChip(
                      label: Text('${ms}ms'),
                      selected: selected,
                      onSelected: enabled
                          ? (_) => setState(
                              () => _selectedDurationsMs[joint.key] = ms,
                            )
                          : null,
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (joint == RobotJoint.gripper) ...[
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    key: const ValueKey('motor_gripper_open'),
                    onPressed: enabled
                        ? () => _sendGripperPulse(
                            context,
                            robot,
                            esp32,
                            GripperIntent.open,
                          )
                        : null,
                    child: const Text('OPEN (350ms)'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    key: const ValueKey('motor_gripper_close'),
                    onPressed: enabled
                        ? () => _sendGripperPulse(
                            context,
                            robot,
                            esp32,
                            GripperIntent.close,
                          )
                        : null,
                    child: const Text('CLOSE (350ms)'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  key: ValueKey('motor_start_${joint.motorId}'),
                  onPressed: enabled
                      ? () => _startTimedMotor(context, robot, esp32, joint)
                      : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: cyan,
                    foregroundColor: const Color(0xFF070C17),
                  ),
                  icon: const Icon(Icons.play_arrow),
                  label: Text('START (${selectedDurationMs}ms)'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton.icon(
                  key: ValueKey('motor_stop_${joint.motorId}'),
                  onPressed: enabled
                      ? () => _stopMotor(context, robot, esp32, joint)
                      : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red.shade700,
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.stop),
                  label: const Text('STOP'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
