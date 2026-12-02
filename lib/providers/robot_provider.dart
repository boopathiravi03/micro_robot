import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/servo_model.dart';

enum RobotMode { manual, preset, demo }

class RobotProvider extends ChangeNotifier {
  static const String _modeKey = 'micro_robot_mode';
  static const String _calibrationKey = 'micro_robot_continuous_profiles_v1';
  static const String _presetsKey = 'micro_robot_timed_presets_v1';

  RobotMode _mode = RobotMode.demo;
  bool _emergencyStopped = false;
  GripperIntent _gripperIntent = GripperIntent.stop;
  double _speedLimitPercent = Robot3DofConfig.defaultInitialSpeedLimit;

  final Map<String, ServoProfile> _servoProfiles =
      Robot3DofConfig.defaultProfiles();
  final Map<String, ContinuousServoMotor> _motors =
      Robot3DofConfig.defaultMotors();
  final List<RobotPreset> _customPresets = [];

  final List<RobotPreset> builtInPresets = const [
    RobotPreset(
      id: 'base_sweep',
      name: 'Gentle Base Sweep',
      description: 'Base CW 250ms then CCW 250ms at 25%',
      steps: [
        TimedMotorStep(
          motorId: 'J1',
          jointKey: 'Base',
          direction: MotorDirection.clockwise,
          speedPercent: 25,
          durationMs: 250,
        ),
        TimedMotorStep(
          motorId: 'J1',
          jointKey: 'Base',
          direction: MotorDirection.counterClockwise,
          speedPercent: 25,
          durationMs: 250,
        ),
      ],
    ),
    RobotPreset(
      id: 'shoulder_elbow_pulse',
      name: 'Shoulder & Elbow Pulse',
      description: 'Shoulder CCW 200ms then Elbow CW 250ms at 25%',
      steps: [
        TimedMotorStep(
          motorId: 'J2',
          jointKey: 'Shoulder',
          direction: MotorDirection.counterClockwise,
          speedPercent: 25,
          durationMs: 200,
        ),
        TimedMotorStep(
          motorId: 'J3',
          jointKey: 'Elbow',
          direction: MotorDirection.clockwise,
          speedPercent: 25,
          durationMs: 250,
        ),
      ],
    ),
    RobotPreset(
      id: 'pick_pulse',
      name: 'Pick Pulse Sequence',
      description: 'Elbow CW 250ms then Gripper CLOSE pulse (350ms)',
      steps: [
        TimedMotorStep(
          motorId: 'J3',
          jointKey: 'Elbow',
          direction: MotorDirection.clockwise,
          speedPercent: 25,
          durationMs: 250,
        ),
        TimedMotorStep(
          motorId: 'G1',
          jointKey: 'Gripper',
          direction: MotorDirection.counterClockwise,
          speedPercent: 30,
          durationMs: 350,
          gripperAction: 'close',
        ),
      ],
    ),
    RobotPreset(
      id: 'release_retract',
      name: 'Release & Retract',
      description: 'Gripper OPEN pulse (350ms) then Elbow CCW 200ms',
      steps: [
        TimedMotorStep(
          motorId: 'G1',
          jointKey: 'Gripper',
          direction: MotorDirection.clockwise,
          speedPercent: 30,
          durationMs: 350,
          gripperAction: 'open',
        ),
        TimedMotorStep(
          motorId: 'J3',
          jointKey: 'Elbow',
          direction: MotorDirection.counterClockwise,
          speedPercent: 25,
          durationMs: 200,
        ),
      ],
    ),
  ];

  RobotMode get mode => _mode;
  bool get isManualMode => _mode == RobotMode.manual;
  bool get isPresetMode => _mode == RobotMode.preset;
  bool get isDemoMode => _mode == RobotMode.demo;
  bool get emergencyStopped => _emergencyStopped;
  GripperIntent get gripperIntent => _gripperIntent;
  double get speedLimitPercent => _speedLimitPercent;

  Map<String, ServoProfile> get servoProfiles =>
      Map.unmodifiable(_servoProfiles);
  Map<String, ContinuousServoMotor> get motors => Map.unmodifiable(_motors);

  ContinuousServoMotor? motorFor(String jointKey) => _motors[jointKey];
  ServoProfile? profileFor(String jointKey) => _servoProfiles[jointKey];

  int get totalActuators => _servoProfiles.length;

  int get calibratedJointCount =>
      _servoProfiles.values.where((p) => p.isCalibrated).length;

  bool get isFullyCalibrated =>
      _servoProfiles.values.every((p) => p.isCalibrated);

  bool isJointCalibrated(String jointKey) =>
      _servoProfiles[jointKey]?.isCalibrated ?? false;

  bool get anyMotorRunning => _motors.values.any((m) => m.isRunning);

  bool get canUseJoystick =>
      !_emergencyStopped &&
      (_mode == RobotMode.manual || _mode == RobotMode.demo);
  bool get canUseServos =>
      !_emergencyStopped &&
      (_mode == RobotMode.manual || _mode == RobotMode.demo);
  bool get canUsePresets =>
      !_emergencyStopped &&
      (_mode == RobotMode.preset || _mode == RobotMode.demo);

  /// Hardware movement is blocked in Demo Mode or during Emergency Stop.
  bool get canSendHardwareCommands => !_emergencyStopped && !isDemoMode;

  bool canSendJointHardwareCommand(String jointKey) =>
      !_emergencyStopped && !isDemoMode;

  List<RobotPreset> get customPresets => List.unmodifiable(_customPresets);
  List<RobotPreset> get allPresets => [...builtInPresets, ..._customPresets];

  RobotProvider() {
    _loadSavedMode();
    _loadSavedCalibration();
    loadCustomPresets();
  }

  void setSpeedLimitPercent(double value) {
    final clamped = value.clamp(5.0, 100.0).toDouble();
    if (_speedLimitPercent == clamped) return;
    _speedLimitPercent = clamped;
    notifyListeners();
  }

  Future<void> setMode(RobotMode newMode) async {
    if (_mode == newMode) return;

    _mode = newMode;
    notifyListeners();

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_modeKey, newMode.name);
  }

  void activateEmergencyStop() {
    if (!_emergencyStopped) {
      _emergencyStopped = true;
    }
    stopAllMotorsLocal();
  }

  void resumeControls() {
    if (!_emergencyStopped) return;
    _emergencyStopped = false;
    stopAllMotorsLocal(notify: false);
    notifyListeners();
  }

  void updateMotorState(
    String jointKey, {
    required MotorDirection direction,
    required double speedPercent,
    required bool isRunning,
    Duration? commandDuration,
    String? lastCommand,
  }) {
    final existing = _motors[jointKey];
    if (existing == null) return;
    final clampedSpeed = isRunning ? speedPercent.clamp(0.0, 100.0) : 0.0;
    final resolvedDir = clampedSpeed <= 0 ? MotorDirection.stop : direction;
    _motors[jointKey] = existing.copyWith(
      direction: resolvedDir,
      speedPercent: clampedSpeed,
      isRunning: isRunning && resolvedDir != MotorDirection.stop,
      commandDuration: commandDuration,
      lastCommand:
          lastCommand ??
          (resolvedDir == MotorDirection.stop
              ? 'STOP'
              : '${resolvedDir.label} ${clampedSpeed.round()}%'),
    );
    notifyListeners();
  }

  void stopAllMotorsLocal({bool notify = true}) {
    for (final key in _motors.keys) {
      final existing = _motors[key]!;
      _motors[key] = existing.copyWith(
        direction: MotorDirection.stop,
        speedPercent: 0.0,
        isRunning: false,
        lastCommand: 'STOP',
      );
    }
    _gripperIntent = GripperIntent.stop;
    if (notify) notifyListeners();
  }

  void setGripperIntent(GripperIntent intent, {int durationMs = 350}) {
    _gripperIntent = intent;
    final existing = _motors['Gripper'];
    if (existing != null) {
      if (intent == GripperIntent.stop) {
        _motors['Gripper'] = existing.copyWith(
          direction: MotorDirection.stop,
          speedPercent: 0.0,
          isRunning: false,
          lastCommand: 'Motor stopped',
        );
      } else {
        _motors['Gripper'] = existing.copyWith(
          direction: intent == GripperIntent.open
              ? MotorDirection.clockwise
              : MotorDirection.counterClockwise,
          speedPercent: 30.0,
          isRunning: false, // Timed pulse on ESP32 stops automatically.
          commandDuration: Duration(milliseconds: durationMs),
          lastCommand: intent == GripperIntent.open
              ? 'Opening command sent'
              : 'Closing command sent',
        );
      }
    }
    notifyListeners();
  }

  bool isPresetWithinLimits(RobotPreset preset) {
    return preset.isWithinProfiles(_servoProfiles);
  }

  Future<void> _loadSavedCalibration() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_calibrationKey);
    if (stored == null) return;

    try {
      final decoded = jsonDecode(stored) as Map<String, dynamic>;
      for (final entry in decoded.entries) {
        final fallback = _servoProfiles[entry.key];
        if (fallback != null && entry.value is Map) {
          final updated = ServoProfile.fromJson(
            Map<String, dynamic>.from(entry.value as Map),
            fallback,
          );
          _servoProfiles[entry.key] = updated;
          final motor = _motors[entry.key];
          if (motor != null) {
            _motors[entry.key] = motor.copyWith(
              neutralPulseMicroseconds: updated.neutralPulseMicroseconds,
              commandDuration: Duration(
                milliseconds: updated.defaultDurationMs,
              ),
            );
          }
        }
      }
      notifyListeners();
    } catch (_) {
      // Ignore corrupt calibration cache and keep conservative defaults.
    }
  }

  Future<bool> saveJointCalibration(
    String jointKey, {
    int neutralPulseMicroseconds = 1500,
    double maxSpeedPercent = 35.0,
    int defaultDurationMs = 350,
  }) async {
    final existing = _servoProfiles[jointKey];
    if (existing == null) return false;

    if (neutralPulseMicroseconds < 1400 ||
        neutralPulseMicroseconds > 1600 ||
        maxSpeedPercent < 5 ||
        maxSpeedPercent > 100 ||
        defaultDurationMs < 50 ||
        defaultDurationMs > 3000) {
      return false;
    }

    _servoProfiles[jointKey] = existing.copyWith(
      neutralPulseMicroseconds: neutralPulseMicroseconds,
      maxSpeedPercent: maxSpeedPercent,
      defaultDurationMs: defaultDurationMs,
      isCalibrated: true,
    );

    final motor = _motors[jointKey];
    if (motor != null) {
      _motors[jointKey] = motor.copyWith(
        neutralPulseMicroseconds: neutralPulseMicroseconds,
        commandDuration: Duration(milliseconds: defaultDurationMs),
      );
    }

    await _saveCalibration();
    notifyListeners();
    return true;
  }

  Future<void> resetCalibration() async {
    final defaults = Robot3DofConfig.defaultProfiles();
    _servoProfiles
      ..clear()
      ..addAll(defaults);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_calibrationKey);
    notifyListeners();
  }

  Future<void> _saveCalibration() async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(
      _servoProfiles.map((key, profile) => MapEntry(key, profile.toJson())),
    );
    await prefs.setString(_calibrationKey, encoded);
  }

  Future<void> _loadSavedMode() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_modeKey);
    if (stored == null) return;

    for (final value in RobotMode.values) {
      if (value.name == stored) {
        _mode = value;
        notifyListeners();
        break;
      }
    }
  }

  Future<void> loadCustomPresets() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_presetsKey);

    if (stored == null) return;

    try {
      final decoded = jsonDecode(stored) as List<dynamic>;
      _customPresets
        ..clear()
        ..addAll(
          decoded
              .map(
                (item) => RobotPreset.fromJson(
                  Map<String, dynamic>.from(item as Map),
                ),
              )
              .where((p) => p.steps.isNotEmpty),
        );
      notifyListeners();
    } catch (_) {
      _customPresets.clear();
    }
  }

  Future<bool> saveTimedPreset(
    String name,
    List<TimedMotorStep> steps, {
    String description = '',
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty || steps.isEmpty) return false;

    final preset = RobotPreset(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: trimmed,
      description: description.trim().isEmpty
          ? '${steps.length} timed step(s)'
          : description.trim(),
      steps: List<TimedMotorStep>.from(steps),
      isCustom: true,
    );

    _customPresets.add(preset);
    await _savePresets();
    notifyListeners();
    return true;
  }

  Future<void> deleteCustomPreset(String id) async {
    _customPresets.removeWhere((p) => p.id == id);
    await _savePresets();
    notifyListeners();
  }

  Future<void> _savePresets() async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(_customPresets.map((p) => p.toJson()).toList());
    await prefs.setString(_presetsKey, encoded);
  }
}
