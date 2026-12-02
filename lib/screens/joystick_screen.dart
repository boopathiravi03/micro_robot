import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/servo_model.dart';
import '../providers/robot_provider.dart';
import '../services/esp32_service.dart';
import '../services/present_service.dart';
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

class _JoystickScreenState extends State<JoystickScreen>
    with WidgetsBindingObserver {
  static const Duration _joystickThrottle = Duration(milliseconds: 120);
  static const Duration _joystickHeartbeatInterval = Duration(
    milliseconds: 150,
  );
  static const Duration _elbowStepInterval = Duration(milliseconds: 120);

  // Flip to -1 if physical J3 elbow servo orientation is reversed.
  static const int _elbowExtendDirection = 1;

  // Main Joystick: J1 Base (X) and J2 Shoulder (Y)
  double baseX = 0;
  double shoulderY = 0;
  DateTime? _lastPrimarySentAt;
  Timer? _joystickHeartbeatTimer;
  bool _joystickHeld = false;

  Timer? _elbowHoldTimer;
  String? _activeElbowHold; // 'EXTEND' | 'BEND'
  int? _activeElbowPointer;
  bool _togglingGripper = false;

  double speed = Robot3DofConfig.defaultInitialSpeedLimit;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _stopElbowHold();
      _stopJoystickHeartbeat();
      if (_joystickHeld || baseX != 0 || shoulderY != 0) {
        final robot = context.read<RobotProvider>();
        final esp32 = context.read<Esp32Service>();
        _releasePrimaryJoystick(robot, esp32);
      }
    }
  }

  @override
  void deactivate() {
    _stopElbowHold();
    _stopJoystickHeartbeat();
    if (_joystickHeld || baseX != 0 || shoulderY != 0) {
      final robot = context.read<RobotProvider>();
      final esp32 = context.read<Esp32Service>();
      _releasePrimaryJoystick(robot, esp32);
    }
    super.deactivate();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _elbowHoldTimer?.cancel();
    _stopJoystickHeartbeat();
    super.dispose();
  }

  bool _canInteractControl(
    RobotProvider robot,
    Esp32Service esp32,
    List<String> requiredJoints,
  ) {
    if (robot.emergencyStopped || robot.isPresetMode) return false;
    if (esp32.selfTestActive) return false;
    if (context.read<PresentService>().isExecuting) return false;
    if (robot.isDemoMode) return true;
    return esp32.connected;
  }

  String _disabledReason(
    RobotProvider robot,
    Esp32Service esp32,
    String targetLabel,
    List<String> requiredJoints,
  ) {
    if (robot.emergencyStopped) {
      return 'Controls are locked by software Emergency Stop. Tap RESUME CONTROLS to unlock.';
    }
    if (esp32.selfTestActive) {
      return 'Controls are locked while startup self-test is running.';
    }
    if (context.read<PresentService>().isExecuting) {
      return 'Manual controls are locked while a PRESENT is executing.';
    }
    if (robot.isPresetMode) {
      return 'Controls disabled in Preset Mode. Switch to Manual or Demo Mode in Settings.';
    }
    if (!robot.isDemoMode && !esp32.connected) {
      return 'Connect ESP32 in Settings to enable hardware movement (or switch to Demo Mode).';
    }
    return '$targetLabel unavailable.';
  }

  void _showDisabledReason(
    BuildContext context,
    RobotProvider robot,
    Esp32Service esp32,
    String targetLabel,
    List<String> requiredJoints,
  ) {
    final message = _disabledReason(robot, esp32, targetLabel, requiredJoints);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Map<String, dynamic> _buildJoystickPayload(Offset value) {
    final activeSpeed = speed.round().clamp(0, 100);
    final isZeroSpeed = activeSpeed == 0;
    final mappedX = isZeroSpeed
        ? 0.0
        : double.parse(value.dx.toStringAsFixed(2));
    final mappedY = isZeroSpeed
        ? 0.0
        : double.parse(value.dy.toStringAsFixed(2));
    return <String, dynamic>{
      'type': 'joystick',
      'x': mappedX,
      'y': mappedY,
      'base': mappedX,
      'shoulder': mappedY,
      // Firmware requires speed in 1..100; x=0,y=0 triggers neutral stop.
      'speed': isZeroSpeed ? 1 : activeSpeed,
    };
  }

  void _ensureJoystickHeartbeat(RobotProvider robot, Esp32Service esp32) {
    if (_joystickHeartbeatTimer != null) return;
    _joystickHeartbeatTimer = Timer.periodic(_joystickHeartbeatInterval, (_) {
      if (!mounted ||
          !_joystickHeld ||
          robot.emergencyStopped ||
          robot.isPresetMode ||
          esp32.selfTestActive ||
          context.read<PresentService>().isExecuting) {
        _stopJoystickHeartbeat();
        return;
      }
      if (robot.isDemoMode) return;
      if (!esp32.connected) {
        _stopJoystickHeartbeat();
        if (baseX != 0 || shoulderY != 0) {
          setState(() {
            baseX = 0;
            shoulderY = 0;
          });
        }
        _joystickHeld = false;
        return;
      }
      final heldOffset = Offset(baseX, shoulderY);
      if (heldOffset == Offset.zero) {
        _stopJoystickHeartbeat();
        return;
      }
      _lastPrimarySentAt = DateTime.now();
      esp32.sendJoystickCommand(_buildJoystickPayload(heldOffset));
    });
  }

  void _stopJoystickHeartbeat() {
    _joystickHeartbeatTimer?.cancel();
    _joystickHeartbeatTimer = null;
  }

  Future<void> _releasePrimaryJoystick(
    RobotProvider robot,
    Esp32Service esp32,
  ) async {
    _joystickHeld = false;
    _stopJoystickHeartbeat();
    _lastPrimarySentAt = null;
    if (mounted && (baseX != 0 || shoulderY != 0)) {
      setState(() {
        baseX = 0;
        shoulderY = 0;
      });
    }
    _updateJoystickMotorStates(robot, Offset.zero);
    await _sendPrimaryJoystickCommand(robot, esp32, Offset.zero);
  }

  Future<void> _sendPrimaryJoystickCommand(
    RobotProvider robot,
    Esp32Service esp32,
    Offset value,
  ) async {
    final present = context.read<PresentService>();
    if (!robot.canUseJoystick ||
        robot.emergencyStopped ||
        present.isExecuting) {
      return;
    }
    if (!robot.isDemoMode && !esp32.connected) {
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
    final payload = _buildJoystickPayload(value);

    if (robot.isDemoMode) {
      present.recordAcceptedCommand(payload);
      return;
    }

    final result = await esp32.sendJoystickCommand(payload);

    if (result.success && !robot.emergencyStopped) {
      present.recordAcceptedCommand(payload);
    } else if (!result.success &&
        result.errorCode != 'superseded_by_release' &&
        result.errorCode != 'cancelled' &&
        mounted) {
      showCommandFeedback(context, result);
    }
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

    final present = context.read<PresentService>();
    final dir = directionSign > 0
        ? MotorDirection.clockwise
        : MotorDirection.counterClockwise;
    final activeSpeed = speed.round().clamp(0, 100);
    final motor = ContinuousServoMotor(
      motorId: 'J3',
      jointName: 'Elbow',
      gpioPin: 25,
      direction: activeSpeed == 0 ? MotorDirection.stop : dir,
      speedPercent: activeSpeed.toDouble(),
      isRunning: activeSpeed > 0,
    );

    final payload = <String, dynamic>{
      'type': 'servo',
      'motor': 'J3',
      'servo': 'Elbow',
      'angle': motor.toLegacySpeedAngle(),
      'speed': activeSpeed == 0 ? 1 : activeSpeed,
    };

    if (robot.isDemoMode) {
      robot.updateMotorState(
        'Elbow',
        direction: motor.direction,
        speedPercent: activeSpeed.toDouble(),
        isRunning: activeSpeed > 0,
      );
      present.recordAcceptedCommand(payload);
      return;
    }

    if (!esp32.connected) {
      _stopElbowHold();
      _showDisabledReason(context, robot, esp32, 'J3 ELBOW', ['Elbow']);
      return;
    }

    if (robot.emergencyStopped) {
      _stopElbowHold();
      return;
    }

    final result = await esp32.sendCommand(payload);

    if (result.success && !robot.emergencyStopped) {
      robot.updateMotorState(
        'Elbow',
        direction: motor.direction,
        speedPercent: activeSpeed.toDouble(),
        isRunning: activeSpeed > 0,
      );
      present.recordAcceptedCommand(payload);
    } else if (!result.success && mounted) {
      _stopElbowHold();
      showCommandFeedback(context, result);
    }
  }

  void _startElbowHold(
    RobotProvider robot,
    Esp32Service esp32, {
    required int pointer,
    required String action,
    required int directionSign,
  }) {
    if (!_canInteractControl(robot, esp32, const ['Elbow'])) {
      _showDisabledReason(context, robot, esp32, 'J3 ELBOW', const ['Elbow']);
      return;
    }

    // Prevent duplicate timers or repeated movement loops.
    if (_elbowHoldTimer != null && _activeElbowPointer == pointer) return;
    _elbowHoldTimer?.cancel();

    setState(() {
      _activeElbowHold = action;
      _activeElbowPointer = pointer;
    });

    _stepElbow(robot, esp32, directionSign);

    _elbowHoldTimer = Timer.periodic(_elbowStepInterval, (_) {
      if (!mounted ||
          robot.emergencyStopped ||
          !_canInteractControl(robot, esp32, const ['Elbow'])) {
        _stopElbowHold();
        return;
      }
      _stepElbow(robot, esp32, directionSign);
    });
  }

  void _stopElbowHold([int? pointer]) {
    if (pointer != null &&
        _activeElbowPointer != null &&
        _activeElbowPointer != pointer) {
      return;
    }
    final wasActive = _activeElbowHold != null || _elbowHoldTimer != null;
    _elbowHoldTimer?.cancel();
    _elbowHoldTimer = null;
    _activeElbowPointer = null;
    if (mounted && _activeElbowHold != null) {
      setState(() => _activeElbowHold = null);
    }
    if (wasActive && mounted) {
      final robot = context.read<RobotProvider>();
      final esp32 = context.read<Esp32Service>();
      robot.updateMotorState(
        'Elbow',
        direction: MotorDirection.stop,
        speedPercent: 0.0,
        isRunning: false,
      );
      if (!robot.isDemoMode && esp32.connected && !robot.emergencyStopped) {
        unawaited(
          esp32.sendMotorSpeedCommand(
            motorId: 'J3',
            jointKey: 'Elbow',
            direction: MotorDirection.stop,
            speedPercent: 0,
          ),
        );
      }
    }
  }

  Future<void> _sendGripperAction(
    RobotProvider robot,
    Esp32Service esp32,
    GripperIntent intent,
  ) async {
    if (_togglingGripper || esp32.sendingCommand) return;
    if (!_canInteractControl(robot, esp32, const ['Gripper'])) {
      _showDisabledReason(context, robot, esp32, 'G1 GRIPPER', const [
        'Gripper',
      ]);
      return;
    }

    final present = context.read<PresentService>();
    final actionStr = intent.label.toLowerCase();
    final payload = <String, dynamic>{
      'type': 'gripper',
      'actuator': 'G1',
      'action': actionStr,
    };

    if (robot.isDemoMode) {
      robot.setGripperIntent(intent);
      present.recordAcceptedCommand(payload);
      return;
    }

    setState(() => _togglingGripper = true);
    try {
      if (robot.emergencyStopped) return;

      final result = await esp32.sendCommand(payload);

      if (result.success && !robot.emergencyStopped) {
        robot.setGripperIntent(intent);
        present.recordAcceptedCommand(payload);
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

  Future<void> _toggleGripper(RobotProvider robot, Esp32Service esp32) async {
    final currentlyOpen = robot.gripperIntent == GripperIntent.open;
    final nextIntent = currentlyOpen ? GripperIntent.close : GripperIntent.open;
    await _sendGripperAction(robot, esp32, nextIntent);
  }

  void _updateJoystickMotorStates(RobotProvider robot, Offset value) {
    if (value == Offset.zero || speed <= 0) {
      robot.updateMotorState(
        'Base',
        direction: MotorDirection.stop,
        speedPercent: 0.0,
        isRunning: false,
      );
      robot.updateMotorState(
        'Shoulder',
        direction: MotorDirection.stop,
        speedPercent: 0.0,
        isRunning: false,
      );
      return;
    }

    final baseMag = value.dx.abs().clamp(0.0, 1.0);
    final baseSpeed = (baseMag * speed).roundToDouble();
    final baseDir = baseMag < 0.05 || baseSpeed <= 0
        ? MotorDirection.stop
        : (value.dx > 0
              ? MotorDirection.clockwise
              : MotorDirection.counterClockwise);
    robot.updateMotorState(
      'Base',
      direction: baseDir,
      speedPercent: baseDir == MotorDirection.stop ? 0.0 : baseSpeed,
      isRunning: baseDir != MotorDirection.stop,
    );

    final shoulderMag = value.dy.abs().clamp(0.0, 1.0);
    final shoulderSpeed = (shoulderMag * speed).roundToDouble();
    final shoulderDir = shoulderMag < 0.05 || shoulderSpeed <= 0
        ? MotorDirection.stop
        : (value.dy > 0
              ? MotorDirection.clockwise
              : MotorDirection.counterClockwise);
    robot.updateMotorState(
      'Shoulder',
      direction: shoulderDir,
      speedPercent: shoulderDir == MotorDirection.stop ? 0.0 : shoulderSpeed,
      isRunning: shoulderDir != MotorDirection.stop,
    );
  }

  Future<void> _togglePresentRecording(
    BuildContext context,
    RobotProvider robot,
    PresentService present,
  ) async {
    if (!present.isRecording) {
      if (present.isExecuting) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text(
                'Cannot start PRESENT recording while a PRESENT is executing.',
              ),
            ),
          );
        return;
      }
      if (robot.emergencyStopped || robot.isPresetMode) {
        return;
      }
      present.startRecording(robot);
      return;
    }

    final commands = present.stopRecording();
    if (!context.mounted) return;
    if (commands.isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('No commands recorded for PRESENT')),
        );
      return;
    }

    final savedName = await showDialog<String>(
      context: context,
      builder: (_) => const _SavePresentDialog(),
    );

    if (savedName == null || !context.mounted) return;

    final saved = await present.savePresent(
      name: savedName,
      commands: commands,
      recordingMode: robot.isDemoMode ? 'demo' : 'manual',
    );
    if (!context.mounted) return;

    if (saved != null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('${saved.name} saved to Saved Presents')),
        );
    }
  }

  Future<void> _handleEmergencyStop(
    RobotProvider robot,
    Esp32Service esp32,
  ) async {
    _stopElbowHold();
    _joystickHeld = false;
    _stopJoystickHeartbeat();
    esp32.cancelPendingJoystickCommands();
    final present = context.read<PresentService>();
    if (present.isExecuting) {
      present.stopExecution();
    }
    if (present.isRecording) {
      present.discardRecording();
    }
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

  Future<void> _handleResumeControls(
    RobotProvider robot,
    Esp32Service esp32,
  ) async {
    if (!robot.isDemoMode && esp32.connected) {
      final result = await esp32.sendCommand({'type': 'resume'});
      if (mounted) {
        showCommandFeedback(context, result);
      }
      if (!result.success) return;
    }
    robot.resumeControls();
  }

  Future<void> _handleStopAll(RobotProvider robot, Esp32Service esp32) async {
    _stopElbowHold();
    _joystickHeld = false;
    _stopJoystickHeartbeat();
    esp32.cancelPendingJoystickCommands();
    if (mounted && (baseX != 0 || shoulderY != 0)) {
      setState(() {
        baseX = 0;
        shoulderY = 0;
      });
    }
    robot.stopAllMotorsLocal();
    if (!robot.isDemoMode && esp32.connected && !robot.emergencyStopped) {
      final res = await esp32.sendStopAll();
      if (mounted) {
        showCommandFeedback(context, res);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final robot = context.watch<RobotProvider>();
    final esp32 = context.watch<Esp32Service>();
    final present = context.watch<PresentService>();
    final stopped = robot.emergencyStopped;

    final canJoystick = _canInteractControl(robot, esp32, const [
      'Base',
      'Shoulder',
    ]);
    final canElbow = _canInteractControl(robot, esp32, const ['Elbow']);
    final canGripper = _canInteractControl(robot, esp32, const ['Gripper']);
    final canSpeed = !stopped && !robot.isPresetMode;

    final maxSpeedLimit = robot.speedLimitPercent.clamp(10.0, 100.0);
    if (speed > maxSpeedLimit) {
      speed = maxSpeedLimit;
    }

    final gripperIsOpen = robot.gripperIntent == GripperIntent.open;
    final baseMotor = robot.motorFor('Base')!;
    final shoulderMotor = robot.motorFor('Shoulder')!;
    final elbowMotor = robot.motorFor('Elbow')!;
    final gripperMotor = robot.motorFor('Gripper')!;

    final displayBaseText = canJoystick && baseMotor.isRunning
        ? '${baseMotor.direction.label} ${baseMotor.speedPercent.round()}%'
        : 'STOP 0%';
    final displayShoulderText = canJoystick && shoulderMotor.isRunning
        ? '${shoulderMotor.direction.label} ${shoulderMotor.speedPercent.round()}%'
        : 'STOP 0%';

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
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            children: [
              // TOP HEADER (flat, single integrated bar with hairline divider)
              Container(
                padding: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: Colors.white.withValues(alpha: 0.08),
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 32,
                      height: 32,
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
                    const SizedBox(width: 6),
                    const Icon(
                      Icons.precision_manufacturing,
                      color: gameBlue,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    const Flexible(
                      child: Text(
                        'MICRO ROBOT | 3DOF',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.4,
                        ),
                      ),
                    ),
                    const Spacer(),
                    if (present.isRecording) ...[
                      _statusPill(
                        icon: Icons.fiber_manual_record,
                        label: 'REC',
                        color: Colors.redAccent,
                      ),
                      const SizedBox(width: 12),
                    ],
                    _statusPill(
                      icon: esp32.connected ? Icons.wifi : Icons.wifi_off,
                      label: esp32.connected ? 'CONNECTED' : 'OFFLINE',
                      color: esp32.connected
                          ? Colors.greenAccent
                          : Colors.orange,
                    ),
                    const SizedBox(width: 12),
                    _statusPill(
                      icon: robot.isDemoMode
                          ? Icons.play_circle_outline
                          : robot.isPresetMode
                          ? Icons.bookmark_outline
                          : Icons.tune,
                      label: modeLabel,
                      color: modeColor,
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 10),

              // MAIN 3-SECTION FLAT CONSOLE
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final leftWidth = (constraints.maxWidth * (5 / 12)) - 24;
                    final availHeight = constraints.maxHeight - 72;
                    final joystickSize = [
                      leftWidth,
                      availHeight,
                      236.0,
                    ].reduce((a, b) => a < b ? a : b).clamp(110.0, 236.0);

                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // LEFT: MAIN JOYSTICK (J1 BASE / J2 SHOULDER)
                        Expanded(
                          flex: 5,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 4,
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
                                      behavior: HitTestBehavior.opaque,
                                      onTap: canJoystick
                                          ? null
                                          : () => _showDisabledReason(
                                              context,
                                              robot,
                                              esp32,
                                              'J1 BASE / J2 SHOULDER',
                                              const ['Base', 'Shoulder'],
                                            ),
                                      child: SizedBox(
                                        width: joystickSize,
                                        height: joystickSize,
                                        child: CustomJoystick(
                                          key: const ValueKey(
                                            'joystick_primary',
                                          ),
                                          enabled: canJoystick,
                                          onChanged: (value) {
                                            if (value == Offset.zero) {
                                              _releasePrimaryJoystick(
                                                robot,
                                                esp32,
                                              );
                                              return;
                                            }
                                            _joystickHeld = true;
                                            _ensureJoystickHeartbeat(
                                              robot,
                                              esp32,
                                            );
                                            setState(() {
                                              baseX = value.dx;
                                              shoulderY = value.dy;
                                            });
                                            _updateJoystickMotorStates(
                                              robot,
                                              value,
                                            );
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
                                  'J1 BASE: $displayBaseText   J2 SHOULDER: $displayShoulderText',
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: gameMuted,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),

                        VerticalDivider(
                          width: 24,
                          thickness: 1,
                          color: Colors.white.withValues(alpha: 0.08),
                        ),

                        // CENTER: ELBOW J3 ARROW BUTTONS (EXTEND / BEND)
                        Expanded(
                          flex: 3,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 4,
                            ),
                            child: Column(
                              children: [
                                const Text(
                                  'ELBOW · J3',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 1.1,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  elbowMotor.isRunning
                                      ? '${elbowMotor.direction.label} ${elbowMotor.speedPercent.round()}%'
                                      : 'STOP',
                                  style: TextStyle(
                                    color: canElbow ? gameBlue : Colors.white38,
                                    fontSize: 20,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const Text(
                                  'GPIO 25 · 360° CONT.',
                                  style: TextStyle(
                                    color: gameMuted,
                                    fontSize: 10,
                                  ),
                                ),
                                const SizedBox(height: 10),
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
                                          enabled: canElbow,
                                          onPointerDown: (event) =>
                                              _startElbowHold(
                                                robot,
                                                esp32,
                                                pointer: event.pointer,
                                                action: 'EXTEND',
                                                directionSign:
                                                    _elbowExtendDirection,
                                              ),
                                          onPointerEnd: (event) =>
                                              _stopElbowHold(event.pointer),
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      Expanded(
                                        child: _elbowArrowButton(
                                          buttonKey: const ValueKey(
                                            'elbow_bend_button',
                                          ),
                                          icon:
                                              Icons.keyboard_double_arrow_down,
                                          label: 'BEND',
                                          active: _activeElbowHold == 'BEND',
                                          enabled: canElbow,
                                          onPointerDown: (event) =>
                                              _startElbowHold(
                                                robot,
                                                esp32,
                                                pointer: event.pointer,
                                                action: 'BEND',
                                                directionSign:
                                                    -_elbowExtendDirection,
                                              ),
                                          onPointerEnd: (event) =>
                                              _stopElbowHold(event.pointer),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),

                        VerticalDivider(
                          width: 24,
                          thickness: 1,
                          color: Colors.white.withValues(alpha: 0.08),
                        ),

                        // RIGHT: Speed, Gripper G1, PRESENT & Emergency Stop
                        Expanded(
                          flex: 4,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // 1. Movement Speed (flat)
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: canSpeed
                                    ? null
                                    : () => _showDisabledReason(
                                        context,
                                        robot,
                                        esp32,
                                        'SPEED',
                                        const [],
                                      ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 4,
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
                                                letterSpacing: 1.0,
                                              ),
                                            ),
                                          ),
                                          Text(
                                            '${speed.round()}%',
                                            style: const TextStyle(
                                              color: gameBlue,
                                              fontSize: 13,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ],
                                      ),
                                      SizedBox(
                                        height: 28,
                                        child: SliderTheme(
                                          data: SliderTheme.of(context).copyWith(
                                            trackHeight: 3,
                                            thumbShape:
                                                const RoundSliderThumbShape(
                                                  enabledThumbRadius: 7,
                                                ),
                                            overlayShape:
                                                const RoundSliderOverlayShape(
                                                  overlayRadius: 14,
                                                ),
                                          ),
                                          child: Slider(
                                            key: const ValueKey('speed_slider'),
                                            value: speed.clamp(
                                              0.0,
                                              maxSpeedLimit,
                                            ),
                                            min: 0,
                                            max: maxSpeedLimit,
                                            divisions: (maxSpeedLimit / 5)
                                                .round()
                                                .clamp(1, 20),
                                            activeColor: gameBlue,
                                            inactiveColor: Colors.white12,
                                            onChanged: canSpeed
                                                ? (value) {
                                                    setState(
                                                      () => speed = value,
                                                    );
                                                  }
                                                : null,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),

                              Divider(
                                height: 1,
                                color: Colors.white.withValues(alpha: 0.08),
                              ),

                              // 2. Animated Gripper G1 (flat, no enclosing card)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 4,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Row(
                                      children: [
                                        const Expanded(
                                          child: Text(
                                            'GRIPPER · G1 (350ms)',
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.bold,
                                              letterSpacing: 0.8,
                                            ),
                                          ),
                                        ),
                                        TextButton(
                                          key: const ValueKey(
                                            'gripper_stop_button',
                                          ),
                                          style: TextButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 2,
                                            ),
                                            minimumSize: Size.zero,
                                            tapTargetSize: MaterialTapTargetSize
                                                .shrinkWrap,
                                          ),
                                          onPressed: canGripper
                                              ? () => _sendGripperAction(
                                                  robot,
                                                  esp32,
                                                  GripperIntent.stop,
                                                )
                                              : null,
                                          child: const Text(
                                            'STOP',
                                            style: TextStyle(
                                              color: Colors.orangeAccent,
                                              fontSize: 10,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    Text(
                                      gripperMotor.lastCommand,
                                      style: const TextStyle(
                                        color: gameMuted,
                                        fontSize: 10,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    GripperToggleCard(
                                      isOpen: gripperIsOpen,
                                      enabled: canGripper,
                                      busy:
                                          _togglingGripper ||
                                          esp32.sendingCommand,
                                      isDemoMode: robot.isDemoMode,
                                      onTap: () => _toggleGripper(robot, esp32),
                                      onDisabledTap: () => _showDisabledReason(
                                        context,
                                        robot,
                                        esp32,
                                        'G1 GRIPPER',
                                        const ['Gripper'],
                                      ),
                                    ),
                                  ],
                                ),
                              ),

                              Divider(
                                height: 1,
                                color: Colors.white.withValues(alpha: 0.08),
                              ),

                              // 3. PRESENT & Emergency Stop Row
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        flex: 4,
                                        child: SizedBox(
                                          height: 48,
                                          child: ElevatedButton.icon(
                                            key: const ValueKey(
                                              'present_toggle_button',
                                            ),
                                            onPressed:
                                                (stopped ||
                                                    robot.isPresetMode ||
                                                    present.isExecuting)
                                                ? null
                                                : () => _togglePresentRecording(
                                                    context,
                                                    robot,
                                                    present,
                                                  ),
                                            style: ElevatedButton.styleFrom(
                                              backgroundColor:
                                                  present.isRecording
                                                  ? Colors.red.shade900
                                                        .withValues(alpha: 0.85)
                                                  : gamePanel,
                                              foregroundColor:
                                                  present.isRecording
                                                  ? Colors.redAccent
                                                  : gameBlue,
                                              disabledBackgroundColor: gamePanel
                                                  .withValues(alpha: 0.45),
                                              disabledForegroundColor: gameMuted
                                                  .withValues(alpha: 0.5),
                                              elevation: 2,
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 6,
                                                  ),
                                              shape: RoundedRectangleBorder(
                                                borderRadius:
                                                    BorderRadius.circular(14),
                                                side: BorderSide(
                                                  color:
                                                      (present.isRecording
                                                              ? Colors.redAccent
                                                              : gameBlue)
                                                          .withValues(
                                                            alpha: 0.65,
                                                          ),
                                                ),
                                              ),
                                            ),
                                            icon: Icon(
                                              present.isRecording
                                                  ? Icons.stop_circle_outlined
                                                  : Icons.fiber_manual_record,
                                              size: 16,
                                            ),
                                            label: Text(
                                              present.isRecording
                                                  ? 'STOP PRESENT'
                                                  : 'PRESENT',
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.bold,
                                                letterSpacing: 0.5,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        flex: 3,
                                        child: SizedBox(
                                          height: 48,
                                          child: OutlinedButton(
                                            key: const ValueKey(
                                              'joystick_stop_all_button',
                                            ),
                                            onPressed: stopped
                                                ? null
                                                : () => _handleStopAll(
                                                    robot,
                                                    esp32,
                                                  ),
                                            style: OutlinedButton.styleFrom(
                                              foregroundColor:
                                                  Colors.orangeAccent,
                                              side: const BorderSide(
                                                color: Colors.orangeAccent,
                                              ),
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 4,
                                                  ),
                                              shape: RoundedRectangleBorder(
                                                borderRadius:
                                                    BorderRadius.circular(14),
                                              ),
                                            ),
                                            child: const Text(
                                              'STOP ALL',
                                              textAlign: TextAlign.center,
                                              style: TextStyle(
                                                fontSize: 9,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        flex: 5,
                                        child: SizedBox(
                                          height: 48,
                                          child: ElevatedButton.icon(
                                            onPressed: stopped
                                                ? () => _handleResumeControls(
                                                    robot,
                                                    esp32,
                                                  )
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
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 8,
                                                  ),
                                              shape: RoundedRectangleBorder(
                                                borderRadius:
                                                    BorderRadius.circular(14),
                                              ),
                                            ),
                                            icon: Icon(
                                              stopped
                                                  ? Icons.play_arrow
                                                  : Icons.emergency,
                                              size: 18,
                                            ),
                                            label: Text(
                                              stopped
                                                  ? 'RESUME CONTROLS'
                                                  : 'EMERGENCY STOP',
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.bold,
                                                letterSpacing: 0.4,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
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
                                    )
                                  else if (esp32.selfTestActive)
                                    const Padding(
                                      padding: EdgeInsets.only(top: 4),
                                      child: Text(
                                        'STARTUP SELF-TEST RUNNING · LOCKED',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: Colors.orange,
                                          fontSize: 9,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    )
                                  else if (robot.isManualMode &&
                                      !esp32.connected)
                                    const Padding(
                                      padding: EdgeInsets.only(top: 4),
                                      child: Text(
                                        'OFFLINE · CONNECT ESP32 IN SETTINGS',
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
    required void Function(PointerDownEvent) onPointerDown,
    required void Function(PointerEvent) onPointerEnd,
  }) {
    final accent = enabled ? gameBlue : Colors.white38;

    return Listener(
      key: buttonKey,
      behavior: HitTestBehavior.opaque,
      onPointerDown: onPointerDown,
      onPointerUp: onPointerEnd,
      onPointerCancel: onPointerEnd,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Expanded(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 90),
              width: double.infinity,
              decoration: BoxDecoration(
                color: active
                    ? gameBlue.withValues(alpha: 0.22)
                    : enabled
                    ? Colors.white.withValues(alpha: 0.03)
                    : Colors.white.withValues(alpha: 0.015),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: active
                      ? gameBlue
                      : enabled
                      ? gameBlue.withValues(alpha: 0.35)
                      : Colors.white10,
                  width: 1.0,
                ),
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

  Widget _statusPill({
    required IconData icon,
    required String label,
    required Color color,
  }) {
    return Row(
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
            letterSpacing: 0.5,
          ),
        ),
      ],
    );
  }
}

class _SavePresentDialog extends StatefulWidget {
  const _SavePresentDialog();

  @override
  State<_SavePresentDialog> createState() => _SavePresentDialogState();
}

class _SavePresentDialogState extends State<_SavePresentDialog> {
  final TextEditingController _controller = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: gamePanel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: gameBlue.withValues(alpha: 0.35)),
      ),
      title: const Text('SAVE PRESENT'),
      content: TextField(
        key: const ValueKey('save_present_name_field'),
        controller: _controller,
        autofocus: true,
        maxLength: 32,
        decoration: InputDecoration(
          labelText: 'Present Name',
          hintText: 'Present Name',
          errorText: _errorText,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('CANCEL'),
        ),
        ElevatedButton(
          key: const ValueKey('confirm_save_present_button'),
          onPressed: () {
            final value = _controller.text.trim();
            if (value.isEmpty) {
              setState(() {
                _errorText = 'Enter a present name';
              });
              return;
            }
            Navigator.pop(context, value);
          },
          child: const Text('SAVE'),
        ),
      ],
    );
  }
}
