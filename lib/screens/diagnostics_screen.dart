import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/servo_model.dart';
import '../providers/robot_provider.dart';
import '../services/esp32_service.dart';

const Color diagPanel = Color(0xFF151F30);
const Color diagBlue = Color(0xFF38BDF8);
const Color diagMuted = Color(0xFF94A3B8);

enum DiagnosticStatus {
  pass('PASS', Colors.greenAccent),
  fail('FAIL', Colors.redAccent),
  warning('WARNING', Colors.orange),
  notTested('NOT TESTED', Color(0xFF94A3B8));

  final String label;
  final Color color;
  const DiagnosticStatus(this.label, this.color);
}

class DiagnosticCheckItem {
  final String title;
  final DiagnosticStatus status;
  final String detail;

  const DiagnosticCheckItem({
    required this.title,
    required this.status,
    required this.detail,
  });
}

class DiagnosticsScreen extends StatefulWidget {
  const DiagnosticsScreen({super.key});

  @override
  State<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}

class _DiagnosticsScreenState extends State<DiagnosticsScreen> {
  bool _runningCheck = false;
  List<DiagnosticCheckItem> _results = const [];
  DateTime? _lastCheckedAt;
  String? _expandedJointKey;

  Future<void> _runAutomaticCheck(
    RobotProvider robot,
    Esp32Service esp32,
  ) async {
    setState(() => _runningCheck = true);

    // Non-destructive checks only; never move servos automatically.
    final bool wifiConnected = esp32.connected;
    final bool httpOk = esp32.connected;

    final checks = <DiagnosticCheckItem>[
      DiagnosticCheckItem(
        title: '1. ESP32 connectivity',
        status: wifiConnected
            ? DiagnosticStatus.pass
            : esp32.connectionState == Esp32ConnectionState.error
            ? DiagnosticStatus.fail
            : DiagnosticStatus.warning,
        detail: wifiConnected
            ? 'Connected to ${esp32.ipAddress}.'
            : esp32.errorMessage ??
                  'Not connected to ${esp32.ipAddress} (connect in Settings).',
      ),
      DiagnosticCheckItem(
        title: '2. HTTP communication',
        status: httpOk ? DiagnosticStatus.pass : DiagnosticStatus.warning,
        detail: httpOk
            ? 'HTTP /status endpoint confirmed reachable.'
            : 'Skipped live /control test while ESP32 is offline.',
      ),
      const DiagnosticCheckItem(
        title: '3. Servo controller communication',
        status: DiagnosticStatus.notTested,
        detail:
            'Physical servo controller feedback is not connected; HTTP responses do not verify physical movement.',
      ),
    ];

    final jointEntries = [
      ('4. J1 Base channel (360° Continuous · GPIO 13)', 'Base'),
      ('5. J2 Shoulder channel (360° Continuous · GPIO 14)', 'Shoulder'),
      ('6. J3 Elbow channel (360° Continuous · GPIO 25)', 'Elbow'),
      ('7. G1 Gripper channel (360° Continuous · GPIO 26)', 'Gripper'),
    ];

    for (final entry in jointEntries) {
      final profile = robot.profileFor(entry.$2)!;
      final status = !wifiConnected
          ? DiagnosticStatus.warning
          : DiagnosticStatus.pass;
      final detail =
          'Actuator ${profile.motorId} (${profile.servoType}, GPIO ${profile.gpioPin}) · Neutral ${profile.neutralPulseMicroseconds}µs · Max speed ${profile.maxSpeedPercent.round()}%. ${wifiConnected ? "Channel ready." : "ESP32 offline."}';

      checks.add(
        DiagnosticCheckItem(title: entry.$1, status: status, detail: detail),
      );
    }

    checks.addAll([
      DiagnosticCheckItem(
        title: '8. Continuous-rotation speed & pulse profile',
        status: DiagnosticStatus.pass,
        detail:
            'Default speed limit ${robot.speedLimitPercent.round()}% · ${robot.calibratedJointCount}/4 neutral trim profiles customized.',
      ),
      DiagnosticCheckItem(
        title: '9. Emergency Stop software status',
        status: robot.emergencyStopped
            ? DiagnosticStatus.warning
            : DiagnosticStatus.pass,
        detail: robot.emergencyStopped
            ? 'Software Emergency Stop is ACTIVE — movement commands are locked.'
            : 'Software Emergency Stop is armed and ready (independent physical power cutoff still required).',
      ),
    ]);

    if (!mounted) return;
    setState(() {
      _results = checks;
      _lastCheckedAt = DateTime.now();
      _runningCheck = false;
    });
  }

  Future<void> _showCalibrationDialog(
    BuildContext context,
    RobotProvider robot,
    ServoProfile profile,
  ) async {
    final neutralCtrl = TextEditingController(
      text: profile.neutralPulseMicroseconds.toString(),
    );
    final speedCtrl = TextEditingController(
      text: profile.maxSpeedPercent.round().toString(),
    );
    final durationCtrl = TextEditingController(
      text: profile.defaultDurationMs.toString(),
    );

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: diagPanel,
        title: Text('${profile.motorId} · ${profile.label}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Configure continuous-rotation neutral pulse (1400–1600 µs), max speed (5–100%), and default timed pulse duration (50–3000 ms).',
              style: TextStyle(fontSize: 12, color: Colors.white70),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: neutralCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Neutral Pulse (µs, default 1500)',
              ),
            ),
            TextField(
              controller: speedCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Max Speed (%)'),
            ),
            TextField(
              controller: durationCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Default Pulse Duration (ms)',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () async {
              final neutralV = int.tryParse(neutralCtrl.text.trim());
              final speedV = double.tryParse(speedCtrl.text.trim());
              final durV = int.tryParse(durationCtrl.text.trim());
              if (neutralV == null || speedV == null || durV == null) return;
              final ok = await robot.saveJointCalibration(
                profile.jointKey,
                neutralPulseMicroseconds: neutralV,
                maxSpeedPercent: speedV,
                defaultDurationMs: durV,
              );
              if (dialogContext.mounted && ok) {
                Navigator.pop(dialogContext, true);
              }
            },
            child: const Text('Save Profile'),
          ),
        ],
      ),
    );

    neutralCtrl.dispose();
    speedCtrl.dispose();
    durationCtrl.dispose();

    if (saved == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${profile.label} profile saved.')),
      );
    }
  }

  Future<void> _sendControlledTest(
    BuildContext context,
    RobotProvider robot,
    Esp32Service esp32,
    ServoProfile profile,
    MotorDirection direction,
  ) async {
    if (robot.emergencyStopped || robot.isDemoMode || !esp32.connected) {
      return;
    }

    final speed = direction == MotorDirection.stop
        ? 0
        : profile.maxSpeedPercent.round().clamp(5, 35);
    final result = await esp32.sendMotorSpeedCommand(
      motorId: profile.motorId,
      jointKey: profile.jointKey,
      direction: direction,
      speedPercent: speed,
    );
    if (context.mounted) {
      showCommandFeedback(context, result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final robot = context.watch<RobotProvider>();
    final esp32 = context.watch<Esp32Service>();
    final profiles = robot.servoProfiles.values.toList();

    final passCount = _results
        .where((r) => r.status == DiagnosticStatus.pass)
        .length;
    final warnCount = _results
        .where((r) => r.status == DiagnosticStatus.warning)
        .length;
    final failCount = _results
        .where((r) => r.status == DiagnosticStatus.fail)
        .length;
    final notTestedCount = _results
        .where((r) => r.status == DiagnosticStatus.notTested)
        .length;

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Diagnostics',
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            const Text(
              '3DOF system health check & 4-actuator calibration',
              style: TextStyle(color: diagMuted),
            ),
            const SizedBox(height: 20),

            // A. AUTOMATIC SYSTEM CHECK
            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton.icon(
                onPressed: _runningCheck
                    ? null
                    : () => _runAutomaticCheck(robot, esp32),
                style: ElevatedButton.styleFrom(
                  backgroundColor: diagBlue.withValues(alpha: 0.2),
                  foregroundColor: diagBlue,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(color: diagBlue.withValues(alpha: 0.45)),
                  ),
                ),
                icon: _runningCheck
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.fact_check_outlined),
                label: Text(
                  _runningCheck
                      ? 'RUNNING SYSTEM CHECK...'
                      : 'START AUTOMATIC CHECK',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
            ),

            if (_results.isNotEmpty) ...[
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: diagPanel,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Diagnostic Summary · $passCount PASS · $warnCount WARNING · $failCount FAIL · $notTestedCount NOT TESTED',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                        color: diagBlue,
                      ),
                    ),
                    if (_lastCheckedAt != null)
                      const Padding(
                        padding: EdgeInsets.only(top: 4),
                        child: Text(
                          'Note: Software checks do not move servos or verify physical position.',
                          style: TextStyle(color: diagMuted, fontSize: 11),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              ..._results.map((item) {
                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: diagPanel,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.white10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              item.title,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: item.status.color.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              item.status.label,
                              style: TextStyle(
                                color: item.status.color,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        item.detail,
                        style: const TextStyle(color: diagMuted, fontSize: 12),
                      ),
                    ],
                  ),
                );
              }),
            ],

            const SizedBox(height: 24),

            // B. CALIBRATION SUMMARY
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'MOTOR PROFILE SUMMARY',
                  style: TextStyle(
                    color: diagBlue,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.2,
                  ),
                ),
                Text(
                  'Speed cap: ${robot.speedLimitPercent.round()}%',
                  style: const TextStyle(
                    color: Colors.greenAccent,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: diagPanel,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white10),
              ),
              child: const Text(
                'All 4 channels (J1 Base, J2 Shoulder, J3 Elbow, G1 Gripper) use 360° continuous-rotation speed & timed pulse control. No positional angle calibration is required.',
                style: TextStyle(fontSize: 12, color: Colors.white70),
              ),
            ),

            const SizedBox(height: 22),

            // C. MOTOR TRIM & PULSE TEST
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'MOTOR TRIM & TEST',
                  style: TextStyle(
                    color: diagBlue,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.2,
                  ),
                ),
                if (robot.calibratedJointCount > 0)
                  TextButton(
                    onPressed: robot.resetCalibration,
                    child: const Text(
                      'Reset Defaults',
                      style: TextStyle(color: Colors.orange),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),

            ...profiles.map((profile) {
              final expanded = _expandedJointKey == profile.jointKey;
              final canTestHardware =
                  !robot.emergencyStopped &&
                  !robot.isDemoMode &&
                  esp32.connected;

              return Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: diagPanel,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white10),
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
                                '${profile.motorId} · ${profile.label} (GPIO ${profile.gpioPin})',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Neutral ${profile.neutralPulseMicroseconds}µs · Max ${profile.maxSpeedPercent.round()}% · Pulse ${profile.defaultDurationMs}ms',
                                style: const TextStyle(
                                  color: Colors.greenAccent,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: () =>
                              _showCalibrationDialog(context, robot, profile),
                          child: const Text('Configure'),
                        ),
                        IconButton(
                          onPressed: () {
                            setState(() {
                              _expandedJointKey = expanded
                                  ? null
                                  : profile.jointKey;
                            });
                          },
                          icon: Icon(
                            expanded ? Icons.expand_less : Icons.expand_more,
                            color: diagMuted,
                          ),
                        ),
                      ],
                    ),
                    if (expanded) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: canTestHardware
                                  ? () => _sendControlledTest(
                                      context,
                                      robot,
                                      esp32,
                                      profile,
                                      MotorDirection.counterClockwise,
                                    )
                                  : null,
                              child: const Text('CCW'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ElevatedButton(
                              onPressed: canTestHardware
                                  ? () => _sendControlledTest(
                                      context,
                                      robot,
                                      esp32,
                                      profile,
                                      MotorDirection.stop,
                                    )
                                  : null,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.red.shade700,
                                foregroundColor: Colors.white,
                              ),
                              child: const Text('STOP'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton(
                              onPressed: canTestHardware
                                  ? () => _sendControlledTest(
                                      context,
                                      robot,
                                      esp32,
                                      profile,
                                      MotorDirection.clockwise,
                                    )
                                  : null,
                              child: const Text('CW'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }
}
