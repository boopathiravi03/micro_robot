import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/robot_provider.dart';
import '../services/esp32_service.dart';

enum _StartupPhase {
  connecting,
  running,
  completed,
  interrupted,
  emergencyStopped,
}

class StartupSelfTestScreen extends StatefulWidget {
  final VoidCallback? onContinue;

  const StartupSelfTestScreen({super.key, this.onContinue});

  @override
  State<StartupSelfTestScreen> createState() => _StartupSelfTestScreenState();
}

class _StartupSelfTestScreenState extends State<StartupSelfTestScreen> {
  static const Color _bg = Color(0xFF070C17);
  static const Color _panel = Color(0xFF111B2E);
  static const Color _blue = Color(0xFF38BDF8);
  static const Color _muted = Color(0xFF94A3B8);

  static const List<({String id, String label, String doneText})> _servos = [
    (id: 'J1', label: 'J1 Base', doneText: 'BASE MOTOR TEST COMPLETED'),
    (id: 'J2', label: 'J2 Shoulder', doneText: 'SHOULDER MOTOR TEST COMPLETED'),
    (id: 'J3', label: 'J3 Elbow', doneText: 'ELBOW MOTOR TEST COMPLETED'),
    (id: 'G1', label: 'G1 Gripper', doneText: 'GRIPPER MOTOR TEST COMPLETED'),
  ];

  static const Duration _startupTimeout = Duration(seconds: 25);

  _StartupPhase _phase = _StartupPhase.connecting;
  String _statusMessage = 'Connecting to ESP32 at 192.168.4.1...';
  Timer? _pollTimer;
  Timer? _watchdogTimer;
  bool _pollInFlight = false;
  bool _sequenceStarted = false;
  bool _seenActive = false;
  int _highestServoIndex = -1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _beginStartupSequence();
      }
    });
  }

  @override
  void dispose() {
    _stopPolling();
    super.dispose();
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
  }

  int _resolveServoIndex(String raw) {
    final norm = raw.trim().toLowerCase();
    if (norm.isEmpty) return -1;
    if (norm.contains('j1') || norm.contains('base')) return 0;
    if (norm.contains('j2') || norm.contains('shoulder')) return 1;
    if (norm.contains('j3') || norm.contains('elbow')) return 2;
    if (norm.contains('g1') || norm.contains('gripper')) return 3;
    return -1;
  }

  Future<void> _beginStartupSequence() async {
    if (_sequenceStarted) return;
    _sequenceStarted = true;

    final robot = context.read<RobotProvider>();
    final esp32 = context.read<Esp32Service>();

    if (robot.emergencyStopped) {
      setState(() {
        _phase = _StartupPhase.emergencyStopped;
        _statusMessage =
            'Emergency Stop is active. Resume controls before starting initialization.';
      });
      return;
    }

    setState(() {
      _phase = _StartupPhase.connecting;
      _statusMessage = 'Connecting to ESP32 (${esp32.ipAddress})...';
    });

    final ok = await esp32.connect();
    if (!mounted) return;

    if (!ok || !esp32.connected) {
      setState(() {
        _phase = _StartupPhase.interrupted;
        _statusMessage =
            'Startup test interrupted: ${esp32.errorMessage ?? "ESP32 disconnected."}';
      });
      return;
    }

    final status = esp32.lastStatus;
    if (status == null) {
      setState(() {
        _phase = _StartupPhase.interrupted;
        _statusMessage = 'Startup test interrupted: Invalid status response.';
      });
      return;
    }

    if (robot.emergencyStopped || status.emergencyStopped) {
      robot.activateEmergencyStop();
      setState(() {
        _phase = _StartupPhase.emergencyStopped;
        _statusMessage =
            'Emergency Stop is active on ESP32. Initialization halted.';
      });
      return;
    }

    if (!status.outputEnabled) {
      setState(() {
        _phase = _StartupPhase.interrupted;
        _statusMessage =
            'Self-test rejected: Servo output is disabled on ESP32.';
      });
      return;
    }

    setState(() {
      _statusMessage = 'Sending sequential self-test command...';
    });

    final startRes = await esp32.startSelfTest(delta: 3, dwellMs: 250);
    if (!mounted) return;

    if (!startRes.success) {
      if (startRes.errorCode == 'emergency_stop_active') {
        robot.activateEmergencyStop();
        setState(() {
          _phase = _StartupPhase.emergencyStopped;
          _statusMessage = startRes.message;
        });
        return;
      }
      setState(() {
        _phase = _StartupPhase.interrupted;
        _statusMessage = 'Self-test rejected: ${startRes.message}';
      });
      return;
    }

    setState(() {
      _phase = _StartupPhase.running;
      _statusMessage = 'Monitoring ESP32 startup sequence...';
    });

    _watchdogTimer = Timer(_startupTimeout, () {
      if (!mounted || _phase != _StartupPhase.running) return;
      _stopPolling();
      final failedMotor =
          _highestServoIndex >= 0 && _highestServoIndex < _servos.length
          ? _servos[_highestServoIndex].label
          : 'Startup sequence';
      unawaited(esp32.sendCommand({'type': 'self_test_stop'}));
      setState(() {
        _phase = _StartupPhase.interrupted;
        _statusMessage =
            '$failedMotor failed: test_timeout (did not finish within ${_startupTimeout.inSeconds}s).';
      });
    });

    _pollTimer = Timer.periodic(
      const Duration(milliseconds: 300),
      (_) => _pollStatusTick(),
    );
    await _pollStatusTick();
  }

  Future<void> _pollStatusTick() async {
    if (!mounted || _pollInFlight) return;
    if (_phase != _StartupPhase.running) {
      _stopPolling();
      return;
    }

    final robot = context.read<RobotProvider>();
    final esp32 = context.read<Esp32Service>();

    if (robot.emergencyStopped) {
      _stopPolling();
      setState(() {
        _phase = _StartupPhase.emergencyStopped;
        _statusMessage =
            'Emergency Stop activated. Initialization stopped and controls locked.';
      });
      return;
    }

    _pollInFlight = true;
    final ok = await esp32.pollStatus();
    _pollInFlight = false;
    if (!mounted || _phase != _StartupPhase.running) return;

    if (!ok || !esp32.connected || esp32.lastStatus == null) {
      _stopPolling();
      setState(() {
        _phase = _StartupPhase.interrupted;
        _statusMessage =
            'Startup test interrupted: ${esp32.errorMessage ?? "Connection lost."}';
      });
      return;
    }

    final status = esp32.lastStatus!;
    if (status.emergencyStopped || robot.emergencyStopped) {
      robot.activateEmergencyStop();
      _stopPolling();
      setState(() {
        _phase = _StartupPhase.emergencyStopped;
        _statusMessage =
            'Emergency Stop activated. Initialization stopped and controls locked.';
      });
      return;
    }

    if (status.selfTestActive) {
      _seenActive = true;
    }

    final currentIdx = _resolveServoIndex(
      status.selfTestCurrentServo.isNotEmpty
          ? status.selfTestCurrentServo
          : status.selfTestState,
    );
    String? completedJointBanner;
    if (currentIdx > _highestServoIndex) {
      if (_highestServoIndex >= 0 && _highestServoIndex < _servos.length) {
        completedJointBanner = _servos[_highestServoIndex].doneText;
      }
      _highestServoIndex = currentIdx;
    }

    final stateNorm = status.selfTestState.toLowerCase();
    if (stateNorm == 'stopped' ||
        stateNorm == 'test_timeout' ||
        stateNorm == 'connection_failed' ||
        stateNorm == 'aborted_emergency_stop' ||
        stateNorm == 'error' ||
        stateNorm == 'failed') {
      _stopPolling();
      final failedMotor =
          _highestServoIndex >= 0 && _highestServoIndex < _servos.length
          ? _servos[_highestServoIndex].label
          : 'Startup sequence';
      setState(() {
        _phase = stateNorm == 'aborted_emergency_stop'
            ? _StartupPhase.emergencyStopped
            : _StartupPhase.interrupted;
        _statusMessage = '$failedMotor failed: ${status.selfTestState}.';
      });
      return;
    }

    if (status.selfTestCompleted) {
      _stopPolling();
      setState(() {
        _phase = _StartupPhase.completed;
        _highestServoIndex = _servos.length;
        _statusMessage = 'ROBOT READY';
      });
      return;
    }

    if (_seenActive && !status.selfTestActive && !status.selfTestCompleted) {
      _stopPolling();
      setState(() {
        _phase = _StartupPhase.interrupted;
        _statusMessage = 'Startup test interrupted before completion.';
      });
      return;
    }

    setState(() {
      _statusMessage = completedJointBanner != null
          ? '$completedJointBanner · Testing ${status.selfTestCurrentServo}...'
          : status.selfTestCurrentServo.isNotEmpty
          ? 'Testing ${status.selfTestCurrentServo}...'
          : 'Running startup sequence...';
    });
  }

  Future<void> _handleEmergencyStop() async {
    _stopPolling();
    final robot = context.read<RobotProvider>();
    final esp32 = context.read<Esp32Service>();

    robot.activateEmergencyStop();
    setState(() {
      _phase = _StartupPhase.emergencyStopped;
      _statusMessage =
          'Emergency Stop activated. Initialization halted and controls locked.';
    });

    if (esp32.connected) {
      await esp32.sendCommand({'type': 'emergency_stop'});
    }
  }

  @override
  Widget build(BuildContext context) {
    final esp32 = context.watch<Esp32Service>();
    final status = esp32.lastStatus;
    final currentIdx = status != null
        ? _resolveServoIndex(
            status.selfTestCurrentServo.isNotEmpty
                ? status.selfTestCurrentServo
                : status.selfTestState,
          )
        : -1;
    final progressValue = _phase == _StartupPhase.completed
        ? 1.0
        : status != null && status.selfTestProgress > 0
        ? (status.selfTestProgress <= 4
                  ? status.selfTestProgress / 4.0
                  : status.selfTestProgress / 100.0)
              .clamp(0.0, 1.0)
        : _highestServoIndex >= 0
        ? ((_highestServoIndex + 1) / _servos.length).clamp(0.0, 1.0)
        : 0.0;

    return Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: _phase == _StartupPhase.completed
              ? _buildCompletedView()
              : _buildInitializationView(
                  esp32: esp32,
                  status: status,
                  currentIdx: currentIdx,
                  progressValue: progressValue,
                ),
        ),
      ),
    );
  }

  Widget _buildInitializationView({
    required Esp32Service esp32,
    required Esp32Status? status,
    required int currentIdx,
    required double progressValue,
  }) {
    final isInterrupted =
        _phase == _StartupPhase.interrupted ||
        _phase == _StartupPhase.emergencyStopped;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Icon(Icons.memory, color: _blue, size: 22),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'MICRO ROBOT INITIALIZATION',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.4,
                ),
              ),
            ),
            if (isInterrupted)
              IconButton(
                onPressed: () => Navigator.of(context).pop(false),
                icon: const Icon(Icons.close, color: _muted),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          _statusMessage,
          style: TextStyle(
            color: _phase == _StartupPhase.emergencyStopped
                ? Colors.redAccent
                : _phase == _StartupPhase.interrupted
                ? Colors.orange
                : _blue,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 14),
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: LinearProgressIndicator(
            value: _phase == _StartupPhase.connecting ? null : progressValue,
            minHeight: 8,
            backgroundColor: Colors.white10,
            color: _phase == _StartupPhase.emergencyStopped
                ? Colors.redAccent
                : _phase == _StartupPhase.interrupted
                ? Colors.orange
                : _blue,
          ),
        ),
        const SizedBox(height: 18),
        Expanded(
          child: ListView(
            children: [
              _statusRow(
                title: 'ESP32 Connection',
                stateLabel: esp32.connected ? 'Connected' : 'Disconnected',
                color: esp32.connected ? Colors.greenAccent : Colors.orange,
                icon: esp32.connected ? Icons.wifi : Icons.wifi_off,
              ),
              const SizedBox(height: 8),
              for (int i = 0; i < _servos.length; i++) ...[
                Builder(
                  builder: (context) {
                    final isCurrent =
                        _phase == _StartupPhase.running && currentIdx == i;
                    final isDone =
                        _phase == _StartupPhase.completed ||
                        (currentIdx > i) ||
                        (_highestServoIndex > i &&
                            _phase == _StartupPhase.running);
                    final label = isCurrent
                        ? 'Testing'
                        : isDone
                        ? 'Completed'
                        : 'Pending';
                    final color = isCurrent
                        ? _blue
                        : isDone
                        ? Colors.greenAccent
                        : _muted;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _statusRow(
                        title: '${_servos[i].label} – $label',
                        stateLabel: isDone ? _servos[i].doneText : label,
                        color: color,
                        icon: isCurrent
                            ? Icons.sync
                            : isDone
                            ? Icons.check_circle_outline
                            : Icons.radio_button_unchecked,
                      ),
                    );
                  },
                ),
              ],
            ],
          ),
        ),
        if (isInterrupted) ...[
          const SizedBox(height: 10),
          SizedBox(
            height: 48,
            child: OutlinedButton(
              key: const ValueKey('startup_close_button'),
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('CLOSE'),
            ),
          ),
        ] else ...[
          const SizedBox(height: 10),
          SizedBox(
            height: 50,
            child: ElevatedButton.icon(
              key: const ValueKey('startup_estop_button'),
              onPressed: _handleEmergencyStop,
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red.shade700,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              icon: const Icon(Icons.emergency),
              label: const Text(
                'EMERGENCY STOP',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildCompletedView() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Spacer(),
        const Icon(Icons.verified, color: Colors.greenAccent, size: 56),
        const SizedBox(height: 16),
        const Text(
          'ROBOT STARTUP COMPLETE',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.bold,
            letterSpacing: 1.4,
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'Command response only · Continuous servos have no position feedback',
          textAlign: TextAlign.center,
          style: TextStyle(color: _blue, fontSize: 13),
        ),
        const SizedBox(height: 22),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: _panel,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white10),
          ),
          child: const Column(
            children: [
              _SummaryLine(label: 'ESP32', value: 'Connected'),
              SizedBox(height: 8),
              _SummaryLine(label: 'Base', value: 'Completed'),
              SizedBox(height: 8),
              _SummaryLine(label: 'Shoulder', value: 'Completed'),
              SizedBox(height: 8),
              _SummaryLine(label: 'Elbow', value: 'Completed'),
              SizedBox(height: 8),
              _SummaryLine(label: 'Gripper', value: 'Completed'),
              SizedBox(height: 8),
              _SummaryLine(label: 'Startup', value: 'Completed'),
              SizedBox(height: 8),
              _SummaryLine(label: 'Robot', value: 'Ready'),
            ],
          ),
        ),
        const Spacer(),
        SizedBox(
          height: 52,
          child: ElevatedButton(
            key: const ValueKey('startup_continue_button'),
            onPressed: () {
              if (widget.onContinue != null) {
                widget.onContinue!();
              } else {
                Navigator.of(context).pop(true);
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: _blue,
              foregroundColor: _bg,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: const Text(
              'CONTINUE',
              style: TextStyle(fontWeight: FontWeight.bold, letterSpacing: 1.4),
            ),
          ),
        ),
      ],
    );
  }

  Widget _statusRow({
    required String title,
    required String stateLabel,
    required Color color,
    required IconData icon,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: _panel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
          ),
          Text(
            stateLabel,
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _SummaryLine extends StatelessWidget {
  final String label;
  final String value;

  const _SummaryLine({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            '$label:',
            style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
          ),
        ),
        Text(
          value,
          style: const TextStyle(
            color: Colors.greenAccent,
            fontWeight: FontWeight.bold,
            fontSize: 13,
          ),
        ),
      ],
    );
  }
}
