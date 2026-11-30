import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/servo_model.dart';

enum RobotMode { manual, preset, demo }

class RobotProvider extends ChangeNotifier {
  static const String _modeKey = 'micro_robot_mode';
  static const String _calibrationKey = 'micro_robot_v4_calibration';

  RobotMode _mode = RobotMode.demo;
  bool _emergencyStopped = false;
  GripperIntent _gripperIntent = GripperIntent.open;
  final Map<String, ServoProfile> _servoProfiles =
      RobotV4Config.defaultProfiles();

  RobotMode get mode => _mode;
  bool get isManualMode => _mode == RobotMode.manual;
  bool get isPresetMode => _mode == RobotMode.preset;
  bool get isDemoMode => _mode == RobotMode.demo;
  bool get emergencyStopped => _emergencyStopped;
  GripperIntent get gripperIntent => _gripperIntent;
  Map<String, ServoProfile> get servoProfiles =>
      Map.unmodifiable(_servoProfiles);

  ServoProfile? profileFor(String jointKey) => _servoProfiles[jointKey];

  int get calibratedJointCount =>
      _servoProfiles.values.where((p) => p.isCalibrated).length;

  bool get isFullyCalibrated =>
      _servoProfiles.values.every((p) => p.isCalibrated);

  bool isJointCalibrated(String jointKey) =>
      _servoProfiles[jointKey]?.isCalibrated ?? false;

  bool get canUseJoystick =>
      !_emergencyStopped &&
      (_mode == RobotMode.manual || _mode == RobotMode.demo);
  bool get canUseServos =>
      !_emergencyStopped &&
      (_mode == RobotMode.manual || _mode == RobotMode.demo);
  bool get canUsePresets =>
      !_emergencyStopped &&
      (_mode == RobotMode.preset || _mode == RobotMode.demo);

  /// Hardware movement is blocked in Demo Mode, during Emergency Stop,
  /// or when v4 servo calibration is incomplete.
  bool get canSendHardwareCommands =>
      !_emergencyStopped && !isDemoMode && isFullyCalibrated;

  bool canSendJointHardwareCommand(String jointKey) =>
      !_emergencyStopped && !isDemoMode && isJointCalibrated(jointKey);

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
      _gripperIntent = GripperIntent.stop;
      notifyListeners();
    }
  }

  void resumeControls() {
    if (!_emergencyStopped) return;
    _emergencyStopped = false;
    notifyListeners();
  }

  final Map<String, double> _angles = {
    'Base': 90,
    'Shoulder': 90,
    'Elbow': 90,
    'Wrist': 90,
    'Gripper': 90,
  };

  final List<RobotPreset> _customPresets = [];

  final List<RobotPreset> builtInPresets = [
    RobotPreset(
      id: 'home',
      name: 'Home Position',
      angles: {
        'Base': 90,
        'Shoulder': 90,
        'Elbow': 90,
        'Wrist': 90,
        'Gripper': 90,
      },
    ),
    RobotPreset(
      id: 'standby',
      name: 'Standby Position',
      angles: {
        'Base': 90,
        'Shoulder': 70,
        'Elbow': 110,
        'Wrist': 90,
        'Gripper': 90,
      },
    ),
    RobotPreset(
      id: 'pick',
      name: 'Pick Position',
      angles: {
        'Base': 90,
        'Shoulder': 110,
        'Elbow': 60,
        'Wrist': 100,
        'Gripper': 30,
      },
    ),
    RobotPreset(
      id: 'reach',
      name: 'Reach Position',
      angles: {
        'Base': 90,
        'Shoulder': 60,
        'Elbow': 45,
        'Wrist': 120,
        'Gripper': 90,
      },
    ),
  ];

  Map<String, double> get angles => Map.unmodifiable(_angles);

  List<RobotPreset> get customPresets => List.unmodifiable(_customPresets);

  List<RobotPreset> get allPresets => [...builtInPresets, ..._customPresets];

  RobotProvider() {
    _loadSavedMode();
    _loadSavedCalibration();
    loadCustomPresets();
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
          _servoProfiles[entry.key] = ServoProfile.fromJson(
            Map<String, dynamic>.from(entry.value as Map),
            fallback,
          );
        }
      }
      notifyListeners();
    } catch (_) {
      // Ignore corrupt calibration cache and keep uncalibrated defaults.
    }
  }

  Future<bool> saveJointCalibration(
    String jointKey, {
    required double minLimit,
    required double maxLimit,
    required double center,
    double maxSpeedPercent = 100.0,
  }) async {
    final existing = _servoProfiles[jointKey];
    if (existing == null) return false;

    if (minLimit < 0 ||
        maxLimit > 180 ||
        minLimit >= maxLimit ||
        center < minLimit ||
        center > maxLimit ||
        maxSpeedPercent < 10 ||
        maxSpeedPercent > 100) {
      return false;
    }

    _servoProfiles[jointKey] = existing.copyWith(
      minLimit: minLimit,
      maxLimit: maxLimit,
      logicalCenter: center,
      maxSpeedPercent: maxSpeedPercent,
      isCalibrated: true,
    );

    final current = _angles[jointKey];
    if (current != null) {
      _angles[jointKey] = current.clamp(minLimit, maxLimit).toDouble();
    }

    await _saveCalibration();
    notifyListeners();
    return true;
  }

  Future<void> resetCalibration() async {
    final defaults = RobotV4Config.defaultProfiles();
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

  void setGripperIntent(GripperIntent intent) {
    _gripperIntent = intent;
    if (intent == GripperIntent.open) {
      final profile = _servoProfiles['Gripper'];
      final target = GripperReferenceTargets.open80mmHornAngle;
      _angles['Gripper'] = profile != null
          ? target.clamp(profile.minLimit, profile.maxLimit).toDouble()
          : target;
    } else if (intent == GripperIntent.close) {
      final profile = _servoProfiles['Gripper'];
      final target = GripperReferenceTargets.grip60mmHornAngle;
      _angles['Gripper'] = profile != null
          ? target.clamp(profile.minLimit, profile.maxLimit).toDouble()
          : target;
    }
    notifyListeners();
  }

  bool isPresetWithinLimits(RobotPreset preset) {
    return preset.isWithinProfiles(_servoProfiles);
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
    final stored = prefs.getString('micro_robot_presets');

    if (stored == null) return;

    try {
      final decoded = jsonDecode(stored) as List<dynamic>;
      _customPresets
        ..clear()
        ..addAll(
          decoded.map(
            (item) =>
                RobotPreset.fromJson(Map<String, dynamic>.from(item as Map)),
          ),
        );
      notifyListeners();
    } catch (_) {
      _customPresets.clear();
    }
  }

  void updateAngle(String name, double value) {
    final profile = _servoProfiles[name];
    if (!_angles.containsKey(name) || profile == null) return;

    _angles[name] = value.clamp(profile.minLimit, profile.maxLimit).toDouble();
    notifyListeners();
  }

  void resetAngles() {
    for (final key in _angles.keys) {
      final profile = _servoProfiles[key];
      _angles[key] = profile?.logicalCenter ?? 90;
    }
    notifyListeners();
  }

  void applyPreset(RobotPreset preset) {
    for (final key in _angles.keys) {
      final value = preset.angles[key];
      final profile = _servoProfiles[key];
      if (value != null) {
        final min = profile?.minLimit ?? 0;
        final max = profile?.maxLimit ?? 180;
        _angles[key] = value.clamp(min, max).toDouble();
      }
    }
    notifyListeners();
  }

  Future<bool> saveCustomPreset(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return false;

    final preset = RobotPreset(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: trimmed,
      angles: Map<String, double>.from(_angles),
      isCustom: true,
    );

    _customPresets.add(preset);
    await _savePresets();
    notifyListeners();
    return true;
  }

  Future<void> deleteCustomPreset(String id) async {
    _customPresets.removeWhere((preset) => preset.id == id);
    await _savePresets();
    notifyListeners();
  }

  Future<void> _savePresets() async {
    final prefs = await SharedPreferences.getInstance();

    final encoded = jsonEncode(
      _customPresets.map((preset) => preset.toJson()).toList(),
    );

    await prefs.setString('micro_robot_presets', encoded);
  }
}
