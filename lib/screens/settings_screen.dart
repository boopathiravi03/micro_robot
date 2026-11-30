import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/servo_model.dart';
import '../providers/robot_provider.dart';
import '../services/esp32_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController ipController;
  Esp32Service? _service;
  bool _hasEditedIp = false;

  @override
  void initState() {
    super.initState();

    _service = context.read<Esp32Service>();
    ipController = TextEditingController(text: _service!.ipAddress);
    _service!.addListener(_syncLoadedIp);
  }

  void _syncLoadedIp() {
    if (!mounted || _hasEditedIp || _service == null) return;
    if (ipController.text != _service!.ipAddress) {
      ipController.text = _service!.ipAddress;
    }
  }

  Future<void> connectRobot() async {
    final service = context.read<Esp32Service>();

    final saved = await service.updateIpAddress(ipController.text);

    if (!mounted) return;

    if (!saved) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(service.errorMessage ?? 'Invalid IP address')),
      );
      return;
    }

    await service.connect();

    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          service.connected
              ? 'ESP32 connected successfully!'
              : service.errorMessage ?? 'Connection failed.',
        ),
      ),
    );
  }

  @override
  void dispose() {
    _service?.removeListener(_syncLoadedIp);
    ipController.dispose();
    super.dispose();
  }

  Future<void> _showCalibrationDialog(
    BuildContext context,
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
        backgroundColor: const Color(0xFF151F30),
        title: Text(
          '${profile.motorId} · ${profile.label} (${profile.servoType})',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Enter verified mechanical limits (0°–180°) after physical ESP32 testing:',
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
              final ok = await context
                  .read<RobotProvider>()
                  .saveJointCalibration(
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

  @override
  Widget build(BuildContext context) {
    final service = context.watch<Esp32Service>();
    final robot = context.watch<RobotProvider>();

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Device Connection',
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            const Text(
              'Manage your Micro Robot ESP32 connection.',
              style: TextStyle(color: Colors.white54),
            ),
            const SizedBox(height: 28),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: const Color(0xFF151F30),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                children: [
                  Icon(
                    service.loading
                        ? Icons.sync
                        : service.connected
                        ? Icons.wifi
                        : Icons.wifi_off,
                    size: 65,
                    color: service.connected
                        ? Colors.green
                        : service.loading
                        ? Colors.blue
                        : Colors.orange,
                  ),
                  const SizedBox(height: 15),
                  Text(
                    service.loading
                        ? 'Connecting...'
                        : service.connected
                        ? 'Connected'
                        : 'Disconnected',
                    style: const TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    service.connected
                        ? 'ESP32 is responding'
                        : service.loading
                        ? 'Checking ESP32 status'
                        : 'Waiting for ESP32 connection',
                    style: const TextStyle(color: Colors.white54),
                  ),
                  if (service.errorMessage != null) ...[
                    const SizedBox(height: 14),
                    Text(
                      service.errorMessage!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.orange),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 25),
            const Text(
              'Wi-Fi Instructions',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF151F30),
                borderRadius: BorderRadius.circular(16),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('1. Power on the ESP32.'),
                  SizedBox(height: 9),
                  Text('2. Open your phone Wi-Fi settings.'),
                  SizedBox(height: 9),
                  Text('3. Connect to the MicroRobot Wi-Fi network.'),
                  SizedBox(height: 9),
                  Text('4. Return to this application.'),
                  SizedBox(height: 9),
                  Text('5. Tap Connect to ESP32.'),
                ],
              ),
            ),
            const SizedBox(height: 25),
            const Text(
              'Robot Operating Mode',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF151F30),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<RobotMode>(
                      segments: const [
                        ButtonSegment(
                          value: RobotMode.manual,
                          label: Text('Manual'),
                          icon: Icon(Icons.gamepad),
                        ),
                        ButtonSegment(
                          value: RobotMode.preset,
                          label: Text('Preset'),
                          icon: Icon(Icons.bookmark),
                        ),
                        ButtonSegment(
                          value: RobotMode.demo,
                          label: Text('Demo'),
                          icon: Icon(Icons.play_circle_outline),
                        ),
                      ],
                      selected: {robot.mode},
                      onSelectionChanged: (selection) {
                        robot.setMode(selection.first);
                      },
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    switch (robot.mode) {
                      RobotMode.manual =>
                        'Manual Mode: Use the joystick and servo sliders to control individual movements.',
                      RobotMode.preset =>
                        'Preset Mode: Choose built-in or custom saved robot positions.',
                      RobotMode.demo =>
                        'Demo Mode: Explore simulated movements without controlling physical hardware.',
                    },
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 13,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 25),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'v4 Servo Calibration',
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
                ),
                Text(
                  '${robot.calibratedJointCount}/5 verified',
                  style: TextStyle(
                    color: robot.isFullyCalibrated
                        ? Colors.green
                        : Colors.orange,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF151F30),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Hardware movement in Manual/Preset modes is blocked until physical servo limits are verified.',
                    style: TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    GripperReferenceTargets.disclaimer,
                    style: TextStyle(color: Colors.white54, fontSize: 11),
                  ),
                  const SizedBox(height: 12),
                  ...robot.servoProfiles.values.map((profile) {
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(
                        '${profile.motorId} · ${profile.label} (${profile.servoType})',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: Text(
                        profile.isCalibrated
                            ? 'Calibrated: ${profile.minLimit.round()}°–${profile.maxLimit.round()}° (Center ${profile.logicalCenter.round()}°)'
                            : 'Uncalibrated · Demo range only',
                        style: TextStyle(
                          color: profile.isCalibrated
                              ? Colors.green
                              : Colors.orange,
                          fontSize: 12,
                        ),
                      ),
                      trailing: TextButton(
                        onPressed: () =>
                            _showCalibrationDialog(context, profile),
                        child: Text(
                          profile.isCalibrated ? 'Edit' : 'Calibrate',
                        ),
                      ),
                    );
                  }),
                  if (robot.calibratedJointCount > 0)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: robot.resetCalibration,
                        child: const Text(
                          'Reset All Calibration',
                          style: TextStyle(color: Colors.orange),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 25),
            const Text(
              'ESP32 IP Address',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: ipController,
              keyboardType: TextInputType.url,
              enabled: !service.loading,
              onChanged: (_) => _hasEditedIp = true,
              decoration: InputDecoration(
                hintText: '192.168.4.1',
                prefixIcon: const Icon(Icons.router),
                filled: true,
                fillColor: const Color(0xFF151F30),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              height: 54,
              child: ElevatedButton.icon(
                onPressed: service.loading ? null : connectRobot,
                icon: service.loading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.wifi),
                label: Text(
                  service.loading ? 'Connecting...' : 'Connect to ESP32',
                ),
              ),
            ),
            if (service.connected) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: service.disconnect,
                  icon: const Icon(Icons.link_off),
                  label: const Text('Disconnect'),
                ),
              ),
            ],
            const SizedBox(height: 18),
            const Center(
              child: Text(
                'The ESP32 must provide a working /status endpoint '
                'for the connection test to succeed.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
