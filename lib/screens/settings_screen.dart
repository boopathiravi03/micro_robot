import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/robot_provider.dart';
import '../services/esp32_service.dart';

const Color _settingsPanel = Color(0xFF151F30);
const Color _settingsBlue = Color(0xFF38BDF8);
const Color _settingsMuted = Color(0xFF94A3B8);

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

  Widget _sectionHeading(String title) {
    return Text(
      title,
      style: const TextStyle(
        color: _settingsBlue,
        fontSize: 13,
        fontWeight: FontWeight.bold,
        letterSpacing: 1.4,
      ),
    );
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
              'Settings',
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            const Text(
              'Connection, operating modes, safety, and app info',
              style: TextStyle(color: _settingsMuted),
            ),
            const SizedBox(height: 24),

            // 1. CONNECTION SETTINGS
            _sectionHeading('CONNECTION SETTINGS'),
            const SizedBox(height: 12),

            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: _settingsPanel,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.white10),
              ),
              child: Column(
                children: [
                  Icon(
                    service.loading
                        ? Icons.sync
                        : service.connected
                        ? Icons.wifi
                        : Icons.wifi_off,
                    size: 54,
                    color: service.connected
                        ? Colors.green
                        : service.loading
                        ? _settingsBlue
                        : Colors.orange,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    service.loading
                        ? 'Connecting...'
                        : service.connected
                        ? 'Connected'
                        : 'Disconnected',
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    service.connected
                        ? 'ESP32 is responding at ${service.ipAddress}'
                        : service.loading
                        ? 'Checking ESP32 /status endpoint'
                        : 'Waiting for ESP32 connection',
                    style: const TextStyle(color: _settingsMuted, fontSize: 13),
                  ),
                  if (service.errorMessage != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      service.errorMessage!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.orange,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: _settingsPanel,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white10),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Planned ESP32 Wi-Fi AP Configuration',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  SizedBox(height: 8),
                  Text('SSID: MicroRobot', style: TextStyle(fontSize: 12)),
                  SizedBox(height: 4),
                  Text(
                    'Password: MicroRobot@2026',
                    style: TextStyle(fontSize: 12),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'Default IP: 192.168.4.1',
                    style: TextStyle(fontSize: 12),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: ipController,
              keyboardType: TextInputType.url,
              enabled: !service.loading,
              onChanged: (_) => _hasEditedIp = true,
              decoration: InputDecoration(
                labelText: 'ESP32 IP Address',
                hintText: '192.168.4.1',
                prefixIcon: const Icon(Icons.router),
                filled: true,
                fillColor: _settingsPanel,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 50,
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
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: service.disconnect,
                  icon: const Icon(Icons.link_off),
                  label: const Text('Disconnect'),
                ),
              ),
            ],

            const SizedBox(height: 26),

            // 2. OPERATING MODES
            _sectionHeading('OPERATING MODES'),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: _settingsPanel,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white10),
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
                        'Manual Mode: Control joints with dual joysticks (requires ESP32 connection and calibration).',
                      RobotMode.preset =>
                        'Preset Mode: Apply built-in or custom saved robot positions; joysticks are locked.',
                      RobotMode.demo =>
                        'Demo Mode: Explore simulated movements only; never sends physical hardware commands.',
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

            const SizedBox(height: 26),

            // 3. SAFETY SETTINGS (Mandatory, Read-Only Overview)
            _sectionHeading('SAFETY SETTINGS'),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: _settingsPanel,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _safetyRow(
                    'Software Emergency Stop',
                    robot.emergencyStopped
                        ? 'ACTIVE (LOCKED)'
                        : 'Armed / Ready',
                    robot.emergencyStopped
                        ? Colors.redAccent
                        : Colors.greenAccent,
                  ),
                  const SizedBox(height: 10),
                  _safetyRow(
                    'Calibration Requirement',
                    '${robot.calibratedJointCount}/4 actuators verified (Mandatory)',
                    robot.isFullyCalibrated
                        ? Colors.greenAccent
                        : Colors.orange,
                  ),
                  const SizedBox(height: 10),
                  _safetyRow(
                    'Movement Restrictions',
                    robot.isDemoMode
                        ? 'Demo Mode: Physical commands blocked'
                        : 'Uncalibrated & offline movement blocked',
                    _settingsBlue,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Mandatory safety restrictions cannot be disabled. A physical emergency power cutoff is required independently of the app.',
                    style: TextStyle(color: _settingsMuted, fontSize: 11),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 26),

            // 4. APP INFORMATION
            _sectionHeading('APP INFORMATION'),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: _settingsPanel,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white10),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Micro Robot · Smart Robotic Arm – 3DOF (v1.0.0+1)',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  SizedBox(height: 6),
                  Text(
                    'Project: Smart Robotic Arm with Web-Based Control',
                    style: TextStyle(color: _settingsMuted, fontSize: 12),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'Actuators: 3 × MG996R (J1–J3) + 1 × MG90S (G1) · ESP32 DevKit V1',
                    style: TextStyle(color: _settingsMuted, fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _safetyRow(String title, String value, Color color) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            title,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: color,
          ),
        ),
      ],
    );
  }
}
