import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/robot_provider.dart';
import '../services/esp32_service.dart';
import 'diagnostics_screen.dart';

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

  String _formatTimestamp(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    final s = dt.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  Future<void> connectRobot({bool isTest = false}) async {
    final service = context.read<Esp32Service>();

    final saved = await service.updateIpAddress(ipController.text);

    if (!mounted) return;

    if (!saved) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(service.errorMessage ?? 'Invalid IP address')),
      );
      return;
    }

    final ok = isTest
        ? await service.testConnection()
        : await service.connect();

    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? (isTest
                    ? 'ESP32 /status check succeeded!'
                    : 'ESP32 connected successfully!')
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
                    switch (service.connectionState) {
                      Esp32ConnectionState.connecting => Icons.sync,
                      Esp32ConnectionState.connected => Icons.wifi,
                      Esp32ConnectionState.error => Icons.error_outline,
                      Esp32ConnectionState.disconnected => Icons.wifi_off,
                    },
                    size: 54,
                    color: switch (service.connectionState) {
                      Esp32ConnectionState.connecting => _settingsBlue,
                      Esp32ConnectionState.connected => Colors.green,
                      Esp32ConnectionState.error => Colors.redAccent,
                      Esp32ConnectionState.disconnected => Colors.orange,
                    },
                  ),
                  const SizedBox(height: 12),
                  Text(
                    switch (service.connectionState) {
                      Esp32ConnectionState.connecting => 'Connecting...',
                      Esp32ConnectionState.connected => 'Connected',
                      Esp32ConnectionState.error => 'Connection Error',
                      Esp32ConnectionState.disconnected => 'Disconnected',
                    },
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    switch (service.connectionState) {
                      Esp32ConnectionState.connecting =>
                        'Checking ${service.baseUrl}/status',
                      Esp32ConnectionState.connected =>
                        '${service.lastStatus?.device ?? "ESP32"} at ${service.lastStatus?.ip ?? service.ipAddress}',
                      Esp32ConnectionState.error =>
                        'Failed to reach ${service.baseUrl}',
                      Esp32ConnectionState.disconnected =>
                        'Waiting for ESP32 connection (${service.ipAddress})',
                    },
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: _settingsMuted, fontSize: 13),
                  ),
                  if (service.lastStatus != null && service.connected) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Wi-Fi: ${service.lastStatus!.wifi} · Mode: ${service.lastStatus!.mode} · Servos: ${service.lastStatus!.hardwareConnected ? "Connected" : "Not connected"} (${service.lastStatus!.servoCount} ch)',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                  ],
                  if (service.lastConnectedAt != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Last successful connection: ${_formatTimestamp(service.lastConnectedAt!)}',
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 11,
                      ),
                    ),
                  ],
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
                    'ESP32 Wi-Fi AP Configuration',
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
                    'Server URL: http://192.168.4.1 (Port 80)',
                    style: TextStyle(fontSize: 12),
                  ),
                  SizedBox(height: 6),
                  Text(
                    'Note: MicroRobot AP has no internet; Android requests to 192.168.4.1 are bound to Wi-Fi.',
                    style: TextStyle(fontSize: 11, color: _settingsMuted),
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
                onPressed: service.loading ? null : () => connectRobot(),
                icon: service.loading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.wifi),
                label: Text(
                  service.loading
                      ? 'Connecting...'
                      : service.connected ||
                            service.connectionState ==
                                Esp32ConnectionState.error
                      ? 'Reconnect to ESP32'
                      : 'Connect to ESP32',
                ),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const ValueKey('settings_test_connection_button'),
                onPressed: service.loading
                    ? null
                    : () => connectRobot(isTest: true),
                icon: const Icon(Icons.network_check),
                label: const Text('Test Connection (/status)'),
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
                        'Manual Mode: Control J1–J3 & G1 with continuous speed & timed pulses (requires ESP32 connection).',
                      RobotMode.preset =>
                        'Preset Mode: Execute Saved Presents and timed sequences; manual joystick controls are locked.',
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
                    'Servo Mode',
                    '360° Continuous (Direction, Speed & Timed)',
                    Colors.greenAccent,
                  ),
                  const SizedBox(height: 10),
                  _safetyRow(
                    'Joystick Speed Cap',
                    '${robot.speedLimitPercent.round()}% (Conservative default: 35%)',
                    _settingsBlue,
                  ),
                  Slider(
                    value: robot.speedLimitPercent,
                    min: 10,
                    max: 100,
                    divisions: 18,
                    activeColor: _settingsBlue,
                    onChanged: (v) => robot.setSpeedLimitPercent(v),
                  ),
                  const SizedBox(height: 6),
                  _safetyRow(
                    'Movement Restrictions',
                    robot.isDemoMode
                        ? 'Demo Mode: Physical commands blocked'
                        : 'Offline & E-Stop movement blocked',
                    _settingsBlue,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Mandatory safety restrictions cannot be disabled. A physical emergency power cutoff is required independently of the app.',
                    style: TextStyle(color: _settingsMuted, fontSize: 11),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      key: const ValueKey('settings_calibration_button'),
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => Scaffold(
                              appBar: AppBar(
                                backgroundColor: const Color(0xFF0B1220),
                                title: const Text('Motor Diagnostics & Trim'),
                              ),
                              body: const DiagnosticsScreen(),
                            ),
                          ),
                        );
                      },
                      icon: const Icon(Icons.tune),
                      label: const Text('Open Motor Diagnostics & Trim'),
                    ),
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
                    'Actuators: 4 × SG90 (J1–J3, G1) · ESP32 DevKit V1',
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
