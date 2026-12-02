import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/present_model.dart';
import '../models/servo_model.dart';
import '../providers/robot_provider.dart';
import 'esp32_service.dart';

class PresentService extends ChangeNotifier {
  static const String _storageKey = 'micro_robot_presents';

  final List<RobotPresent> _presents = [];

  // Recording state
  bool _isRecording = false;
  String _recordingMode = 'demo';
  DateTime? _recordingStartTime;
  DateTime? _lastCommandTime;
  final List<PresentCommand> _recordedCommands = [];

  // Execution state
  bool _isExecuting = false;
  bool _stopRequested = false;
  String? _activePresentId;
  int _currentCycle = 0;
  int? _totalCycles;
  String? _executionMessage;
  bool _lastExecutionError = false;

  List<RobotPresent> get presents => List.unmodifiable(_presents);
  bool get isRecording => _isRecording;
  bool get isExecuting => _isExecuting;
  String? get activePresentId => _activePresentId;
  int get currentCycle => _currentCycle;
  int? get totalCycles => _totalCycles;
  String? get executionMessage => _executionMessage;
  bool get lastExecutionError => _lastExecutionError;
  int get recordedCount => _recordedCommands.length;

  PresentService() {
    loadPresents();
  }

  Future<void> loadPresents() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_storageKey);
    if (stored == null) return;

    try {
      final decoded = jsonDecode(stored) as List<dynamic>;
      _presents
        ..clear()
        ..addAll(
          decoded.map(
            (item) =>
                RobotPresent.fromJson(Map<String, dynamic>.from(item as Map)),
          ),
        );
      notifyListeners();
    } catch (_) {
      _presents.clear();
    }
  }

  Future<void> _persistPresents() async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(_presents.map((p) => p.toJson()).toList());
    await prefs.setString(_storageKey, encoded);
  }

  bool startRecording(RobotProvider robot) {
    if (_isRecording || _isExecuting) return false;
    if (robot.emergencyStopped || robot.isPresetMode) return false;

    _isRecording = true;
    _recordingMode = robot.isDemoMode ? 'demo' : 'manual';
    _recordingStartTime = DateTime.now();
    _lastCommandTime = _recordingStartTime;
    _recordedCommands.clear();
    notifyListeners();
    return true;
  }

  void recordAcceptedCommand(Map<String, dynamic> payload) {
    if (!_isRecording) return;

    final now = DateTime.now();
    final offsetMs = _lastCommandTime == null
        ? 0
        : now.difference(_lastCommandTime!).inMilliseconds.clamp(0, 60000);
    _lastCommandTime = now;

    _recordedCommands.add(
      PresentCommand(
        offsetMs: offsetMs,
        payload: Map<String, dynamic>.from(payload),
      ),
    );
  }

  List<PresentCommand> stopRecording() {
    _isRecording = false;
    final snapshot = List<PresentCommand>.unmodifiable(_recordedCommands);
    notifyListeners();
    return snapshot;
  }

  void discardRecording() {
    _isRecording = false;
    _recordedCommands.clear();
    _recordingStartTime = null;
    _lastCommandTime = null;
    notifyListeners();
  }

  Future<RobotPresent?> savePresent({
    required String name,
    required List<PresentCommand> commands,
    String? recordingMode,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty || commands.isEmpty) return null;

    final totalDurationMs = commands.fold<int>(
      0,
      (sum, cmd) => sum + cmd.offsetMs,
    );

    final present = RobotPresent(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: trimmed,
      createdAt: DateTime.now(),
      commands: List<PresentCommand>.from(commands),
      totalDurationMs: totalDurationMs,
      recordingMode: recordingMode ?? _recordingMode,
    );

    _presents.insert(0, present);
    _recordedCommands.clear();
    _recordingStartTime = null;
    _lastCommandTime = null;
    await _persistPresents();
    notifyListeners();
    return present;
  }

  Future<bool> renamePresent(String id, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return false;
    final idx = _presents.indexWhere((p) => p.id == id);
    if (idx == -1) return false;

    _presents[idx] = _presents[idx].copyWith(name: trimmed);
    await _persistPresents();
    notifyListeners();
    return true;
  }

  Future<void> deletePresent(String id) async {
    if (_activePresentId == id && _isExecuting) {
      stopExecution();
    }
    _presents.removeWhere((p) => p.id == id);
    await _persistPresents();
    notifyListeners();
  }

  String? validateExecution({
    required RobotPresent present,
    required RobotProvider robot,
    required Esp32Service esp32,
    required PresentRepeatMode repeatMode,
    required int repeatCount,
  }) {
    if (_isRecording) {
      return 'Stop PRESENT recording before starting playback.';
    }
    if (_isExecuting) {
      return 'Another PRESENT execution is already running.';
    }
    if (robot.emergencyStopped) {
      return 'Software Emergency Stop is active. Resume controls before starting PRESENT.';
    }
    if (present.commands.isEmpty) {
      return 'This PRESENT has no recorded commands.';
    }
    if (!present.isCompatibleWith3Dof) {
      return 'PRESENT contains incompatible or obsolete joint commands.';
    }
    if (!present.isWithinProfiles(robot.servoProfiles)) {
      return 'PRESENT speed exceeds valid limits.';
    }
    if (repeatMode == PresentRepeatMode.repeatN && repeatCount < 1) {
      return 'Repeat count must be at least 1.';
    }

    if (!robot.isDemoMode) {
      if (present.isDemoRecording) {
        return 'Demo PRESENT recordings cannot be executed on physical hardware.';
      }
      if (!esp32.connected) {
        return 'ESP32 is not connected. Connect in Settings before executing.';
      }
      if (esp32.selfTestActive) {
        return 'Wait for startup self-test to finish before starting PRESENT.';
      }
    }

    return null;
  }

  Future<bool> startExecution({
    required RobotPresent present,
    required RobotProvider robot,
    required Esp32Service esp32,
    required PresentRepeatMode repeatMode,
    int repeatCount = 1,
  }) async {
    final validationError = validateExecution(
      present: present,
      robot: robot,
      esp32: esp32,
      repeatMode: repeatMode,
      repeatCount: repeatCount,
    );

    if (validationError != null) {
      _executionMessage = validationError;
      _lastExecutionError = true;
      notifyListeners();
      return false;
    }

    _isExecuting = true;
    _stopRequested = false;
    _activePresentId = present.id;
    _currentCycle = 0;
    _totalCycles = switch (repeatMode) {
      PresentRepeatMode.playOnce => 1,
      PresentRepeatMode.repeatN => repeatCount,
      PresentRepeatMode.continuous => null,
    };
    _executionMessage = 'Running ${present.name}...';
    _lastExecutionError = false;
    notifyListeners();

    try {
      int cycle = 0;
      while (!_stopRequested) {
        if (_totalCycles != null && cycle >= _totalCycles!) {
          break;
        }
        cycle++;
        _currentCycle = cycle;
        notifyListeners();

        for (final cmd in present.commands) {
          if (_shouldAbort(robot, esp32)) {
            _handleAbort(robot, esp32);
            return false;
          }

          if (cmd.offsetMs > 0) {
            final aborted = await _interruptibleDelay(
              cmd.offsetMs,
              robot,
              esp32,
            );
            if (aborted) {
              _handleAbort(robot, esp32);
              return false;
            }
          }

          if (_shouldAbort(robot, esp32)) {
            _handleAbort(robot, esp32);
            return false;
          }

          if (robot.isDemoMode) {
            _applySimulatedCommand(robot, cmd.payload);
          } else {
            final result = await esp32.sendCommand(cmd.payload);
            if (!result.success) {
              _executionMessage = 'Execution stopped: ${result.message}';
              _lastExecutionError = true;
              return false;
            }
            _applySimulatedCommand(robot, cmd.payload);
          }
        }
      }

      if (_stopRequested) {
        _executionMessage = 'PRESENT stopped by user.';
        _lastExecutionError = false;
        return false;
      }

      _executionMessage = robot.isDemoMode
          ? '${present.name} completed (Demo simulation).'
          : '${present.name} completed.';
      _lastExecutionError = false;
      return true;
    } finally {
      _isExecuting = false;
      _activePresentId = null;
      _stopRequested = false;
      notifyListeners();
    }
  }

  void stopExecution() {
    if (!_isExecuting) return;
    _stopRequested = true;
    _executionMessage = 'Stopping PRESENT...';
    notifyListeners();
  }

  bool _shouldAbort(RobotProvider robot, Esp32Service esp32) {
    if (_stopRequested || robot.emergencyStopped) return true;
    if (!robot.isDemoMode && !esp32.connected) return true;
    return false;
  }

  void _handleAbort(RobotProvider robot, Esp32Service esp32) {
    if (robot.emergencyStopped) {
      _executionMessage = 'Execution interrupted by software Emergency Stop.';
      _lastExecutionError = true;
    } else if (!robot.isDemoMode && !esp32.connected) {
      _executionMessage = 'Execution stopped: ESP32 disconnected.';
      _lastExecutionError = true;
    } else {
      _executionMessage = 'PRESENT stopped.';
      _lastExecutionError = false;
    }
  }

  Future<bool> _interruptibleDelay(
    int totalMs,
    RobotProvider robot,
    Esp32Service esp32,
  ) async {
    const stepMs = 40;
    int elapsed = 0;
    while (elapsed < totalMs) {
      if (_shouldAbort(robot, esp32)) return true;
      final remaining = totalMs - elapsed;
      final chunk = remaining < stepMs ? remaining : stepMs;
      await Future<void>.delayed(Duration(milliseconds: chunk));
      elapsed += chunk;
    }
    return _shouldAbort(robot, esp32);
  }

  void _applySimulatedCommand(
    RobotProvider robot,
    Map<String, dynamic> payload,
  ) {
    final type = payload['type'] as String?;
    if (type == 'servo') {
      final servo = payload['servo'] as String?;
      final legacyAngle = (payload['angle'] as num?)?.toInt() ?? 90;
      final speed = (payload['speed'] as num?)?.toDouble() ?? 35.0;
      if (servo != null) {
        final dir = legacyAngle > 90
            ? MotorDirection.clockwise
            : legacyAngle < 90
            ? MotorDirection.counterClockwise
            : MotorDirection.stop;
        robot.updateMotorState(
          servo,
          direction: dir,
          speedPercent: dir == MotorDirection.stop ? 0.0 : speed,
          isRunning: dir != MotorDirection.stop && speed > 0,
        );
      }
    } else if (type == 'gripper') {
      final action = (payload['action'] as String? ?? '').toLowerCase();
      if (action == 'open') {
        robot.setGripperIntent(GripperIntent.open);
      } else if (action == 'close') {
        robot.setGripperIntent(GripperIntent.close);
      } else if (action == 'stop') {
        robot.setGripperIntent(GripperIntent.stop);
      }
    }
  }
}
