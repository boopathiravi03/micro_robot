import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/servo_model.dart';
import '../providers/robot_provider.dart';
import '../services/esp32_service.dart';
import '../widgets/custom_joystick.dart';
import '../widgets/gripper_toggle_card.dart';

const Color gameBg = Color(0xFF070C17);
const Color gamePanel = Color(0xFF111B2E);
const Color gameBlue = Color(0xFF38BDF8);
const Color gameElectric = Color(0xFF0EA5E9);
const Color gameMuted = Color(0xFF94A3B8);

class JoystickScreen extends StatefulWidget {
  final VoidCallback onExit;

  const JoystickScreen({super.key, required this.onExit});

  @override
  State<JoystickScreen> createState() => _JoystickScreenState();
}

class _JoystickScreenState extends State<JoystickScreen> {
  static const Duration _joystickThrottle = Duration(milliseconds: 120);
  static const Duration _elbowStepInterval = Duration(milliseconds: 120);

  // Flip to -1 if physical J3 elbow servo orientation is reversed.
  static const int _elbowExtendDirection = 1;

  // Main Joystick: J1 Base (X) and J2 Shoulder (Y)
  double baseX = 0;
  double shoulderY = 0;
  DateTime? _lastPrimarySentAt;

  Timer? _elbowHoldTimer;
  String? _activeElbowHold; // 'EXTEND' | 'BEND'
  bool _togglingGripper = false;

  double speed = 50;

  @override
  void dispose() {
    _elbowHoldTimer?.cancel();
    super.dispose();
  }

  Future<void> _sendPrimaryJoystickCommand(
    RobotProvider robot,
    Esp32Service esp32,
    Offset value,
  ) async {
    if (robot.isDemoMode ||
        !robot.canUseJoystick ||
        !esp32.connected ||
        !robot.isJointCalibrated('Base') ||
        !robot.isJointCalibrated('Shoulder') ||
        robot.emergencyStopped) {
      return;
    }

    final isNeutral = value == Offset.zero;
    final now = DateTime.now();
    if (!isNeutral &&
        _lastPrimarySentAt != null &&
        now.difference(_lastPrimarySentAt!) < _joystickThrottle) {
      return;
    }

    if (robot.emergencyStopped) return;

    _lastPrimarySentAt = now;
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

  double _elbowStepDegrees() {
    // Scale step size cleanly from movement speed (2° at 10% up to 6° at 100%).
    return 2.0 + (speed / 100.0) * 4.0;
  }

  Future<void> _stepElbow(
    RobotProvider robot,
    Esp32Service esp32,
    int directionSign,
  ) async {
    if (!robot.canUseServos || robot.emergencyStopped) {
      _stopElbowHold();
      return;
    }

    final profile = robot.profileFor('Elbow')!;
    final current = robot.angles['Elbow'] ?? profile.logicalCenter;
    final nextAngle = (current + directionSign * _elbowStepDegrees())
        .clamp(profile.minLimit, profile.maxLimit)
        .toDouble();

    if (robot.isDemoMode) {
      robot.updateAngle('Elbow', nextAngle);
      return;
    }

    if (!esp32.connected) {
      _stopElbowHold();
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text(
                'ESP32 not connected. Connect in Settings to send hardware commands.',
              ),
            ),
          );
      }
      return;
    }

    if (!robot.isJointCalibrated('Elbow')) {
      _stopElbowHold();
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text(
                'Calibration required for J3 ELBOW before hardware movement. Configure in Diagnostics.',
              ),
            ),
          );
      }
      return;
    }

    robot.updateAngle('Elbow', nextAngle);

    if (robot.emergencyStopped) {
      _stopElbowHold();
      return;
    }

    final result = await esp32.sendCommand({
      'type': 'servo',
      'motor': 'J3',
      'servo': 'Elbow',
      'angle': nextAngle.round(),
      'speed': speed.round(),
    });

    if (!result.success && mounted) {
      _stopElbowHold();
      showCommandFeedback(context, result);
    }
  }

  void _startElbowHold(
    RobotProvider robot,
    Esp32Service esp32, {
    required String action,
    required int directionSign,
  }) {
    if (!robot.canUseServos || robot.emergencyStopped) {
      _showUnavailableMessage(context, robot);
      return;
    }

    _elbowHoldTimer?.cancel();
    setState(() => _activeElbowHold = action);

    _stepElbow(robot, esp32, directionSign);

    _elbowHoldTimer = Timer.periodic(_elbowStepInterval, (_) {
      if (!mounted || robot.emergencyStopped || !robot.canUseServos) {
        _stopElbowHold();
        return;
      }
      _stepElbow(robot, esp32, directionSign);
    });
  }

  void _stopElbowHold() {
    _elbowHoldTimer?.cancel();
    _elbowHoldTimer = null;
    if (mounted && _activeElbowHold != null) {
      setState(() => _activeElbowHold = null);
    }
  }

  Future<void> _toggleGripper(RobotProvider robot, Esp32Service esp32) async {
    if (_togglingGripper || esp32.sendingCommand) return;
    if (!robot.canUseJoystick || robot.emergencyStopped) {
      _showUnavailableMessage(context, robot);
      return;
    }

    final currentlyOpen = robot.gripperIntent != GripperIntent.close;
    final nextIntent = currentlyOpen ? GripperIntent.close : GripperIntent.open;

    if (robot.isDemoMode) {
      robot.setGripperIntent(nextIntent);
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

    if (!robot.isJointCalibrated('Gripper')) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Calibration required for G1 GRIPPER before hardware movement. Configure in Diagnostics.',
            ),
          ),
        );
      return;
    }

    setState(() => _togglingGripper = true);
    try {
      if (robot.emergencyStopped) return;

      final result = await esp32.sendCommand({
        'type': 'gripper',
        'actuator': 'G1',
        'action': nextIntent.label,
        'open': nextIntent == GripperIntent.open,
      });

      if (result.success && !robot.emergencyStopped) {
        robot.setGripperIntent(nextIntent);
      }
      if (mounted) {
        showCommandFeedback(context, result);
      }
    } finally {
      if (mounted) {
        setState(() => _togglingGripper = false);
      }
    }
  }

  Future<void> _handleEmergencyStop(
    RobotProvider robot,
    Esp32Service esp32,
  ) async {
    _stopElbowHold();
    setState(() {
      baseX = 0;
      shoulderY = 0;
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
    final gripperIsOpen = robot.gripperIntent != GripperIntent.close;
    final elbowProfile = robot.profileFor('Elbow')!;
    final elbowAngle = (robot.angles['Elbow'] ?? elbowProfile.logicalCenter)
        .clamp(elbowProfile.minLimit, elbowProfile.maxLimit)
        .toDouble();

    final displayBaseX = canControl ? baseX : 0.0;
    final displayShoulderY = canControl ? shoulderY : 0.0;

    final modeLabel = switch (robot.mode) {
      RobotMode.manual => 'MANUAL MODE',
      RobotMode.preset => 'PRESET MODE',
      RobotMode.demo => 'DEMO MODE',
    };
    final modeColor = robot.isPresetMode
        ? Colors.orange
        : robot.isDemoMode
        ? gameBlue
        : Colors.greenAccent;

    return Container(
      color: gameBg,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
          child: Column(
            children: [
              // TOP HEADER
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: gamePanel.withValues(alpha: 0.85),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: gameBlue.withValues(alpha: 0.22)),
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 34,
                      height: 34,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        onPressed: widget.onExit,
                        icon: const Icon(
                          Icons.arrow_back,
                          color: gameBlue,
                          size: 20,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Icon(Icons.gamepad, color: gameBlue, size: 20),
                    const SizedBox(width: 8),
                    const Flexible(
                      child: Text(
                        'MICRO ROBOT · 3DOF',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.5,
                        ),
                      ),
                    ),
                    const Spacer(),
                    _statusPill(
                      icon: esp32.connected ? Icons.wifi : Icons.wifi_off,
                      label: esp32.connected ? 'CONNECTED' : 'OFFLINE',
                      color: esp32.connected
                          ? Colors.greenAccent
                          : Colors.orange,
                    ),
                    const SizedBox(width: 6),
                    _statusPill(
                      icon: robot.isDemoMode
                          ? Icons.play_circle_outline
                          : robot.isPresetMode
                          ? Icons.bookmark_outline
                          : Icons.tune,
                      label: modeLabel,
                      color: modeColor,
                    ),
                    const SizedBox(width: 6),
                    _statusPill(
                      icon: robot.isFullyCalibrated
                          ? Icons.verified
                          : Icons.build_circle_outlined,
                      label: '${robot.calibratedJointCount}/4 CAL',
                      color: robot.isFullyCalibrated
                          ? Colors.greenAccent
                          : Colors.orange,
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 10),

              // MAIN 3-COLUMN LANDSCAPE AREA: LEFT (Joystick) + CENTRE (Elbow Arrows) + RIGHT (Speed, Gripper Toggle, E-Stop)
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final leftWidth = (constraints.maxWidth * (5 / 12)) - 24;
                    final availHeight = constraints.maxHeight - 84;
                    final joystickSize = [
                      leftWidth,
                      availHeight,
                      230.0,
                    ].reduce((a, b) => a < b ? a : b).clamp(110.0, 230.0);

                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // LEFT: MAIN JOYSTICK (J1 BASE / J2 SHOULDER)
                        Expanded(
                          flex: 5,
                          child: _glassCard(
                            borderColor: stopped
                                ? Colors.redAccent.withValues(alpha: 0.45)
                                : gameBlue.withValues(alpha: 0.25),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            child: Column(
                              children: [
                                const Text(
                                  'MAIN JOYSTICK',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 1.5,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                const Text(
                                  'J1 BASE (X) · J2 SHOULDER (Y)',
                                  style: TextStyle(
                                    color: gameBlue,
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 1.1,
                                  ),
                                ),
                                Expanded(
                                  child: Center(
                                    child: GestureDetector(
                                      onTap: canControl
                                          ? null
                                          : () => _showUnavailableMessage(
                                              context,
                                              robot,
                                            ),
                                      child: SizedBox(
                                        width: joystickSize,
                                        height: joystickSize,
                                        child: CustomJoystick(
                                          key: const ValueKey(
                                            'joystick_primary',
                                          ),
                                          enabled: canControl,
                                          onChanged: (value) {
                                            setState(() {
                                              baseX = value.dx;
                                              shoulderY = value.dy;
                                            });
                                            _sendPrimaryJoystickCommand(
                                              robot,
                                              esp32,
                                              value,
                                            );
                                          },
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                Text(
                                  'BASE (J1): ${displayBaseX.toStringAsFixed(2)}   SHOULDER (J2): ${displayShoulderY.toStringAsFixed(2)}',
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: gameMuted,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),

                        const SizedBox(width: 10),

                        // CENTRE: ELBOW J3 ARROW BUTTONS (EXTEND / BEND)
                        Expanded(
                          flex: 3,
                          child: _glassCard(
                            borderColor: stopped
                                ? Colors.redAccent.withValues(alpha: 0.45)
                                : gameBlue.withValues(alpha: 0.25),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 10,
                            ),
                            child: Column(
                              children: [
                                const Text(
                                  'ELBOW · J3',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 1.0,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${elbowAngle.round()}°',
                                  style: TextStyle(
                                    color: canControl
                                        ? gameBlue
                                        : Colors.white38,
                                    fontSize: 22,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                Text(
                                  '${elbowProfile.minLimit.round()}°–${elbowProfile.maxLimit.round()}°',
                                  style: const TextStyle(
                                    color: gameMuted,
                                    fontSize: 10,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Expanded(
                                  child: Column(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceEvenly,
                                    children: [
                                      Expanded(
                                        child: _elbowArrowButton(
                                          buttonKey: const ValueKey(
                                            'elbow_extend_button',
                                          ),
                                          icon: Icons.keyboard_double_arrow_up,
                                          label: 'EXTEND',
                                          active: _activeElbowHold == 'EXTEND',
                                          enabled: canControl,
                                          onHoldStart: () => _startElbowHold(
                                            robot,
                                            esp32,
                                            action: 'EXTEND',
                                            directionSign:
                                                _elbowExtendDirection,
                                          ),
                                          onHoldEnd: _stopElbowHold,
                                          onDisabledTap: () =>
                                              _showUnavailableMessage(
                                                context,
                                                robot,
                                              ),
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Expanded(
                                        child: _elbowArrowButton(
                                          buttonKey: const ValueKey(
                                            'elbow_bend_button',
                                          ),
                                          icon:
                                              Icons.keyboard_double_arrow_down,
                                          label: 'BEND',
                                          active: _activeElbowHold == 'BEND',
                                          enabled: canControl,
                                          onHoldStart: () => _startElbowHold(
                                            robot,
                                            esp32,
                                            action: 'BEND',
                                            directionSign:
                                                -_elbowExtendDirection,
                                          ),
                                          onHoldEnd: _stopElbowHold,
                                          onDisabledTap: () =>
                                              _showUnavailableMessage(
                                                context,
                                                robot,
                                              ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),

                        const SizedBox(width: 10),

                        // RIGHT: Speed, Single Animated Gripper Toggle, Emergency Stop
                        Expanded(
                          flex: 4,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // 1. Movement Speed
                              GestureDetector(
                                onTap: canControl
                                    ? null
                                    : () => _showUnavailableMessage(
                                        context,
                                        robot,
                                      ),
                                child: _glassCard(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 8,
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Row(
                                        children: [
                                          const Icon(
                                            Icons.speed,
                                            color: gameBlue,
                                            size: 16,
                                          ),
                                          const SizedBox(width: 6),
                                          const Expanded(
                                            child: Text(
                                              'SPEED',
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.bold,
                                                letterSpacing: 0.8,
                                              ),
                                            ),
                                          ),
                                          Text(
                                            '${speed.round()}%',
                                            style: const TextStyle(
                                              color: gameBlue,
                                              fontSize: 12,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ],
                                      ),
                                      SizedBox(
                                        height: 26,
                                        child: Slider(
                                          key: const ValueKey('speed_slider'),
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

                              // 2. Single Animated Gripper Toggle Card (G1)
                              GestureDetector(
                                onTap: canControl
                                    ? null
                                    : () => _showUnavailableMessage(
                                        context,
                                        robot,
                                      ),
                                child: _glassCard(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 8,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Text(
                                        'GRIPPER · G1 (MG90S)',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                          letterSpacing: 0.8,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      GripperToggleCard(
                                        isOpen: gripperIsOpen,
                                        enabled: canControl,
                                        busy:
                                            _togglingGripper ||
                                            esp32.sendingCommand,
                                        onTap: () =>
                                            _toggleGripper(robot, esp32),
                                      ),
                                    ],
                                  ),
                                ),
                              ),

                              // 3. Emergency Stop Button
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  SizedBox(
                                    height: 48,
                                    child: ElevatedButton.icon(
                                      onPressed: stopped
                                          ? robot.resumeControls
                                          : () => _handleEmergencyStop(
                                              robot,
                                              esp32,
                                            ),
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: stopped
                                            ? Colors.green.shade700
                                            : Colors.red.shade700,
                                        foregroundColor: Colors.white,
                                        elevation: 4,
                                        shadowColor:
                                            (stopped
                                                    ? Colors.green
                                                    : Colors.red)
                                                .withValues(alpha: 0.45),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            14,
                                          ),
                                        ),
                                      ),
                                      icon: Icon(
                                        stopped
                                            ? Icons.play_arrow
                                            : Icons.emergency,
                                        size: 20,
                                      ),
                                      label: Text(
                                        stopped
                                            ? 'RESUME CONTROLS'
                                            : 'EMERGENCY STOP',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                          letterSpacing: 0.6,
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (stopped)
                                    const Padding(
                                      padding: EdgeInsets.only(top: 4),
                                      child: Text(
                                        'SOFTWARE E-STOP ACTIVE',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: Colors.redAccent,
                                          fontSize: 9,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    )
                                  else if (robot.isPresetMode)
                                    const Padding(
                                      padding: EdgeInsets.only(top: 4),
                                      child: Text(
                                        'PRESET MODE · CONTROLS LOCKED',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: Colors.orange,
                                          fontSize: 9,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _elbowArrowButton({
    required Key buttonKey,
    required IconData icon,
    required String label,
    required bool active,
    required bool enabled,
    required VoidCallback onHoldStart,
    required VoidCallback onHoldEnd,
    required VoidCallback onDisabledTap,
  }) {
    final accent = enabled ? gameBlue : Colors.white38;

    return GestureDetector(
      key: buttonKey,
      onTapDown: enabled ? (_) => onHoldStart() : (_) => onDisabledTap(),
      onTapUp: enabled ? (_) => onHoldEnd() : null,
      onTapCancel: enabled ? onHoldEnd : null,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Expanded(
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: active
                    ? gameBlue.withValues(alpha: 0.24)
                    : const Color(0xFF0E182B),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: enabled
                      ? gameBlue.withValues(alpha: active ? 0.95 : 0.55)
                      : Colors.white12,
                  width: 1.4,
                ),
                boxShadow: enabled
                    ? [
                        BoxShadow(
                          color: gameBlue.withValues(
                            alpha: active ? 0.28 : 0.12,
                          ),
                          blurRadius: 10,
                        ),
                      ]
                    : null,
              ),
              child: Icon(
                icon,
                color: enabled ? Colors.white : Colors.white38,
                size: 32,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: TextStyle(
              color: accent,
              fontSize: 10,
              fontWeight: FontWeight.bold,
              letterSpacing: 1.0,
            ),
          ),
        ],
      ),
    );
  }

  Widget _glassCard({
    required Widget child,
    EdgeInsetsGeometry padding = const EdgeInsets.all(12),
    Color? borderColor,
  }) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: gamePanel.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: borderColor ?? Colors.white.withValues(alpha: 0.10),
        ),
        boxShadow: [
          BoxShadow(
            color: gameElectric.withValues(alpha: 0.06),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: child,
    );
  }

  Widget _statusPill({
    required IconData icon,
    required String label,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 13),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 10,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }
}
