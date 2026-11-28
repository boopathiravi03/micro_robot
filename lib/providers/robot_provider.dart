import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/servo_model.dart';

enum RobotMode { manual, preset, demo }

class RobotProvider extends ChangeNotifier {
  static const String _modeKey = 'micro_robot_mode';

  RobotMode _mode = RobotMode.demo;
  bool _emergencyStopped = false;

  RobotMode get mode => _mode;
  bool get isManualMode => _mode == RobotMode.manual;
  bool get isPresetMode => _mode == RobotMode.preset;
  bool get isDemoMode => _mode == RobotMode.demo;
  bool get emergencyStopped => _emergencyStopped;

  bool get canUseJoystick =>
      !_emergencyStopped &&
      (_mode == RobotMode.manual || _mode == RobotMode.demo);
  bool get canUseServos =>
      !_emergencyStopped &&
      (_mode == RobotMode.manual || _mode == RobotMode.demo);
  bool get canUsePresets =>
      !_emergencyStopped &&
      (_mode == RobotMode.preset || _mode == RobotMode.demo);

  Future<void> setMode(RobotMode newMode) async {
    if (_mode == newMode) return;

    _mode = newMode;
    notifyListeners();

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_modeKey, newMode.name);
  }

  void activateEmergencyStop() {
    if (_emergencyStopped) return;
    _emergencyStopped = true;
    notifyListeners();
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
    loadCustomPresets();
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
    if (!_angles.containsKey(name)) return;

    _angles[name] = value.clamp(0, 180).toDouble();
    notifyListeners();
  }

  void resetAngles() {
    for (final key in _angles.keys) {
      _angles[key] = 90;
    }
    notifyListeners();
  }

  void applyPreset(RobotPreset preset) {
    for (final key in _angles.keys) {
      final value = preset.angles[key];
      if (value != null) {
        _angles[key] = value.clamp(0, 180).toDouble();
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
