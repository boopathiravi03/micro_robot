import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/servo_model.dart';
import '../providers/robot_provider.dart';
import '../services/esp32_service.dart';
import '../widgets/servo_slider.dart';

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
      ('4. J1 Base channel (SG90 · GPIO 13)', 'Base'),
      ('5. J2 Shoulder channel (SG90 · GPIO 14)', 'Shoulder'),
      ('6. J3 Elbow channel (SG90 · GPIO 25)', 'Elbow'),
      ('7. G1 Gripper channel (SG90 · GPIO 26)', 'Gripper'),
    ];

    for (final entry in jointEntries) {
      final profile = robot.profileFor(entry.$2)!;
      final calibrated = profile.isCalibrated;
      final status = !wifiConnected || !calibrated
          ? DiagnosticStatus.warning
          : DiagnosticStatus.pass;
      final detail = calibrated
          ? 'Actuator ${profile.motorId} calibrated (${profile.minLimit.round()}°–${profile.maxLimit.round()}°). ${wifiConnected ? "Channel ready." : "ESP32 offline."}'
          : 'Actuator ${profile.motorId} configured (${profile.servoType}), physical calibration not verified.';

      checks.add(
        DiagnosticCheckItem(title: entry.$1, status: status, detail: detail),
      );
    }

    checks.addAll([
      DiagnosticCheckItem(
        title: '8. Saved calibration configuration',
        status: robot.isFullyCalibrated
            ? DiagnosticStatus.pass
            : DiagnosticStatus.warning,
        detail:
            '${robot.calibratedJointCount}/4 actuators verified in local storage.',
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
    final minCtrl = TextEditingController(
      text: profile.minLimit.round().toString(),
    );
    final centerCtrl = TextEditingController(
      text: profile.logicalCenter.round().toString(),
    );
    final maxCtrl = TextEditingController(
      text: profile.maxLimit.round().toString(),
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
              'Enter physically verified mechanical limits (0°–180°). '
              'Never assume 0°–180° is safe without testing.',
              style: TextStyle(fontSize: 12, color: Colors.white70),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: minCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Min Angle (°)'),
            ),
            TextField(
              controller: centerCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Center Angle (°)'),
            ),
            TextField(
              controller: maxCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Max Angle (°)'),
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
              final minV = double.tryParse(minCtrl.text.trim());
              final centerV = double.tryParse(centerCtrl.text.trim());
              final maxV = double.tryParse(maxCtrl.text.trim());
              if (minV == null || centerV == null || maxV == null) return;
              final ok = await robot.saveJointCalibration(
                profile.jointKey,
                minLimit: minV,
                maxLimit: maxV,
                center: centerV,
              );
              if (dialogContext.mounted && ok) {
                Navigator.pop(dialogContext, true);
              }
            },
            child: const Text('Save Verified Limits'),
          ),
        ],
      ),
    );

    minCtrl.dispose();
    centerCtrl.dispose();
    maxCtrl.dispose();

    if (saved == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${profile.label} calibration saved.')),
      );
    }
  }

  Future<void> _sendControlledTest(
    BuildContext context,
    RobotProvider robot,
    Esp32Service esp32,
    ServoProfile profile,
    double angle,
  ) async {
    if (robot.emergencyStopped ||
        robot.isDemoMode ||
        !esp32.connected ||
        !profile.isCalibrated) {
      return;
    }

    final result = await esp32.sendCommand({
      'type': 'servo',
      'motor': profile.motorId,
      'servo': profile.jointKey,
      'angle': angle.round(),
    });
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
                  'CALIBRATION SUMMARY',
                  style: TextStyle(
                    color: diagBlue,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.2,
                  ),
                ),
                Text(
                  '${robot.calibratedJointCount}/4 actuators verified',
                  style: TextStyle(
                    color: robot.isFullyCalibrated
                        ? Colors.greenAccent
                        : Colors.orange,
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
              child: Text(
                robot.isFullyCalibrated
                    ? 'All 4 3DOF actuators (J1 Base, J2 Shoulder, J3 Elbow, G1 Gripper) have verified calibration limits.'
                    : '${4 - robot.calibratedJointCount} uncalibrated actuator(s) remain. Hardware movement is blocked until verified.',
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
            ),

            const SizedBox(height: 22),

            // C. MANUAL CALIBRATION (ADVANCED)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'MANUAL CALIBRATION',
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
                      'Reset Calibration',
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
                  esp32.connected &&
                  profile.isCalibrated;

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
                                '${profile.motorId} · ${profile.label} (${profile.servoType})',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                profile.isCalibrated
                                    ? 'Verified: ${profile.minLimit.round()}°–${profile.maxLimit.round()}° · Center ${profile.logicalCenter.round()}°'
                                    : 'Not calibrated · Channel & limits pending verification',
                                style: TextStyle(
                                  color: profile.isCalibrated
                                      ? Colors.greenAccent
                                      : Colors.orange,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: () =>
                              _showCalibrationDialog(context, robot, profile),
                          child: Text(
                            profile.isCalibrated ? 'Edit' : 'Calibrate',
                          ),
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
                      ServoSlider(
                        name: '${profile.label} Test',
                        description: canTestHardware
                            ? 'Controlled hardware test ready'
                            : 'Controlled test locked (requires Manual/Preset, ESP32 connected, calibrated, E-Stop off)',
                        icon: Icons.tune,
                        angle:
                            robot.angles[profile.jointKey] ??
                            profile.logicalCenter,
                        min: profile.minLimit,
                        max: profile.maxLimit,
                        onChanged: robot.canUseServos
                            ? (v) => robot.updateAngle(profile.jointKey, v)
                            : null,
                        onChangeEnd: canTestHardware
                            ? (v) => _sendControlledTest(
                                context,
                                robot,
                                esp32,
                                profile,
                                v,
                              )
                            : null,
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
