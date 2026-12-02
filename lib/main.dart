import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'providers/robot_provider.dart';
import 'screens/diagnostics_screen.dart';
import 'screens/intro_screen.dart';
import 'screens/joystick_screen.dart';
import 'screens/presets_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/startup_self_test_screen.dart';
import 'services/esp32_service.dart';
import 'services/present_service.dart';

void main() {
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => RobotProvider()),
        ChangeNotifierProvider(create: (_) => Esp32Service()),
        ChangeNotifierProvider(create: (_) => PresentService()),
      ],
      child: const MicroRobotApp(),
    ),
  );
}

const Color bg = Color(0xFF0B1220);
const Color panel = Color(0xFF151F30);
const Color blue = Color(0xFF38BDF8);
const Color muted = Color(0xFF94A3B8);

class MicroRobotApp extends StatelessWidget {
  final bool showIntro;

  const MicroRobotApp({super.key, this.showIntro = true});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Micro Robot',
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: bg,
        colorScheme: ColorScheme.fromSeed(
          seedColor: blue,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: showIntro ? const IntroScreen() : const MainScreen(),
    );
  }
}

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int selectedIndex = 0;

  Future<void> _selectTab(int index) async {
    setState(() => selectedIndex = index);

    await SystemChrome.setPreferredOrientations(
      index == 1
          ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
          : [DeviceOrientation.portraitUp],
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<Widget> screens = [
      DashboardScreen(onNavigate: _selectTab),
      JoystickScreen(onExit: () => _selectTab(0)),
      const SettingsScreen(),
      const PresetsScreen(),
    ];

    return Scaffold(
      body: SafeArea(child: screens[selectedIndex]),
      bottomNavigationBar: selectedIndex == 1
          ? null
          : NavigationBar(
              backgroundColor: panel,
              indicatorColor: blue.withValues(alpha: 0.18),
              selectedIndex: selectedIndex,
              onDestinationSelected: _selectTab,
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.dashboard_outlined),
                  selectedIcon: Icon(Icons.dashboard),
                  label: 'Home',
                ),
                NavigationDestination(
                  icon: Icon(Icons.gamepad_outlined),
                  selectedIcon: Icon(Icons.gamepad),
                  label: 'Control',
                ),
                NavigationDestination(
                  icon: Icon(Icons.settings_outlined),
                  selectedIcon: Icon(Icons.settings),
                  label: 'Settings',
                ),
                NavigationDestination(
                  icon: Icon(Icons.bookmark_outline),
                  selectedIcon: Icon(Icons.bookmark),
                  label: 'Presets',
                ),
              ],
            ),
    );
  }
}

enum EngineInitStatus {
  ready('READY', Colors.greenAccent),
  warning('WARNING', Colors.orange),
  failed('FAILED', Colors.redAccent);

  final String label;
  final Color color;
  const EngineInitStatus(this.label, this.color);
}

class DashboardScreen extends StatefulWidget {
  final ValueChanged<int> onNavigate;

  const DashboardScreen({super.key, required this.onNavigate});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  bool _startingEngine = false;
  bool _engineButtonPressed = false;
  EngineInitStatus? _lastEngineStatus;
  String? _lastEngineMessage;

  Future<void> _runStartEngine(RobotProvider robot, Esp32Service esp32) async {
    if (_startingEngine) return;
    setState(() => _startingEngine = true);

    final completed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => const StartupSelfTestScreen()),
    );

    if (!mounted) return;
    setState(() {
      _startingEngine = false;
      if (completed == true) {
        _lastEngineStatus = EngineInitStatus.ready;
        _lastEngineMessage = 'Command sequence completed.';
      } else if (robot.emergencyStopped) {
        _lastEngineStatus = EngineInitStatus.failed;
        _lastEngineMessage = 'Emergency Stop active.';
      } else {
        _lastEngineStatus = EngineInitStatus.warning;
        _lastEngineMessage = esp32.errorMessage ?? 'Startup test interrupted.';
      }
    });
  }

  void _openAdvancedCalibration() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(
            backgroundColor: bg,
            title: const Text('Calibration & Diagnostics'),
          ),
          body: const DiagnosticsScreen(),
        ),
      ),
    );
  }

  Widget heading(String title, String subtitle) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 4),
        Text(subtitle, style: const TextStyle(color: muted)),
      ],
    );
  }

  String _formatTimestamp(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    final s = dt.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final esp32 = context.watch<Esp32Service>();
    final robot = context.watch<RobotProvider>();

    final String statusTitle;
    final String statusSubtitle;
    final IconData statusIcon;
    final Color statusColor;
    final String? lastConnectedLabel = esp32.lastConnectedAt != null
        ? 'Last connected: ${_formatTimestamp(esp32.lastConnectedAt!)}'
        : null;

    switch (esp32.connectionState) {
      case Esp32ConnectionState.connecting:
        statusTitle = 'Connecting to ESP32...';
        statusSubtitle = 'IP: ${esp32.ipAddress} · Checking /status';
        statusIcon = Icons.sync;
        statusColor = blue;
      case Esp32ConnectionState.connected:
        final st = esp32.lastStatus;
        final hwText = (st?.hardwareConnected ?? false)
            ? 'Servos connected'
            : 'Dry-run / Communication only (Servos not connected)';
        statusTitle = 'ESP32 Connected';
        statusSubtitle =
            'IP: ${st?.ip ?? esp32.ipAddress} · Wi-Fi: ${st?.wifi ?? "connected"} · $hwText';
        statusIcon = Icons.wifi;
        statusColor = Colors.green;
      case Esp32ConnectionState.error:
        statusTitle = 'Connection Error';
        statusSubtitle =
            'IP: ${esp32.ipAddress} · ${esp32.errorMessage ?? "Check Wi-Fi"}';
        statusIcon = Icons.error_outline;
        statusColor = Colors.redAccent;
      case Esp32ConnectionState.disconnected:
        statusTitle = 'ESP32 Disconnected';
        statusSubtitle = 'IP: ${esp32.ipAddress} · Tap to configure';
        statusIcon = Icons.wifi_off;
        statusColor = Colors.orange;
    }

    final modeLabel = switch (robot.mode) {
      RobotMode.manual => 'Manual Mode',
      RobotMode.preset => 'Preset Mode',
      RobotMode.demo => 'Demo Mode',
    };

    final bool isHardwareReady =
        !robot.emergencyStopped &&
        !robot.isDemoMode &&
        esp32.connected &&
        robot.isFullyCalibrated;

    final String readinessTitle = isHardwareReady ? 'Ready' : 'Not Ready';
    final String readinessDetail = robot.emergencyStopped
        ? 'Emergency Stop active'
        : robot.isDemoMode
        ? 'Demo Mode (Simulated only)'
        : !esp32.connected
        ? 'ESP32 Disconnected'
        : !robot.isFullyCalibrated
        ? 'Not calibrated (${robot.calibratedJointCount}/4)'
        : 'All safety checks passed';

    final armStatusSubtitle = robot.emergencyStopped
        ? 'Emergency Stop active · Controls Locked'
        : robot.isDemoMode
        ? 'Demo Mode · Simulated only'
        : isHardwareReady
        ? 'Ready · $modeLabel'
        : 'Not Ready · $readinessDetail';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: blue.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(Icons.smart_toy, color: blue, size: 30),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'MICRO ROBOT',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.5,
                      ),
                    ),
                    Text(
                      'Smart Robotic Arm – 3DOF (4 Actuators)',
                      style: TextStyle(color: muted, fontSize: 12),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: () {},
                icon: const Icon(Icons.notifications_none),
              ),
            ],
          ),

          const SizedBox(height: 30),

          const Text(
            'Hello, Operator 👋',
            style: TextStyle(fontSize: 25, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          const Text(
            'Ready to control your robotic arm?',
            style: TextStyle(color: muted),
          ),

          const SizedBox(height: 24),

          InkWell(
            onTap: () => widget.onNavigate(2),
            borderRadius: BorderRadius.circular(20),
            child: Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: panel,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.white10),
              ),
              child: Row(
                children: [
                  Icon(statusIcon, color: statusColor, size: 30),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          statusTitle,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          statusSubtitle,
                          style: const TextStyle(color: muted, fontSize: 12),
                        ),
                        if (lastConnectedLabel != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            lastConnectedLabel,
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('dashboard_reconnect_button'),
                    tooltip: 'Test / Reconnect ESP32',
                    onPressed: esp32.loading ? null : () => esp32.reconnect(),
                    icon: const Icon(Icons.refresh, color: blue),
                  ),
                  const Icon(Icons.chevron_right, color: muted),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: () => widget.onNavigate(2),
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: panel,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Colors.white10),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          robot.isManualMode
                              ? Icons.gamepad
                              : robot.isPresetMode
                              ? Icons.bookmark
                              : Icons.play_circle_outline,
                          color: blue,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Operating Mode',
                                style: TextStyle(color: muted, fontSize: 11),
                              ),
                              Text(
                                modeLabel,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: InkWell(
                  onTap: () => widget.onNavigate(1),
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: panel,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: robot.emergencyStopped
                            ? Colors.redAccent.withValues(alpha: 0.45)
                            : Colors.white10,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          robot.emergencyStopped
                              ? Icons.emergency
                              : Icons.verified_user_outlined,
                          color: robot.emergencyStopped
                              ? Colors.redAccent
                              : Colors.green,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Emergency Stop',
                                style: TextStyle(color: muted, fontSize: 11),
                              ),
                              Text(
                                robot.emergencyStopped ? 'Locked' : 'Ready',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                  color: robot.emergencyStopped
                                      ? Colors.redAccent
                                      : Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 12),

          Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: _openAdvancedCalibration,
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: panel,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Colors.white10),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          robot.isFullyCalibrated ? Icons.verified : Icons.tune,
                          color: robot.isFullyCalibrated
                              ? Colors.green
                              : Colors.orange,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Calibration',
                                style: TextStyle(color: muted, fontSize: 11),
                              ),
                              Text(
                                robot.isFullyCalibrated
                                    ? 'Calibrated (4/4)'
                                    : 'Not calibrated (${robot.calibratedJointCount}/4)',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                  color: robot.isFullyCalibrated
                                      ? Colors.green
                                      : Colors.orange,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: panel,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: isHardwareReady
                          ? Colors.green.withValues(alpha: 0.4)
                          : Colors.white10,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        isHardwareReady
                            ? Icons.check_circle_outline
                            : Icons.info_outline,
                        color: isHardwareReady ? Colors.green : Colors.orange,
                        size: 20,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Robot Status',
                              style: TextStyle(color: muted, fontSize: 11),
                            ),
                            Text(
                              readinessTitle,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                                color: isHardwareReady
                                    ? Colors.green
                                    : Colors.orange,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 25),

          heading('Robotic Arm', 'Your robot at a glance'),
          const SizedBox(height: 14),

          Container(
            height: 210,
            width: double.infinity,
            decoration: BoxDecoration(
              color: panel,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.white10),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Icon(
                  Icons.settings,
                  size: 145,
                  color: blue.withValues(alpha: 0.07),
                ),
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(
                      Icons.precision_manufacturing,
                      size: 85,
                      color: blue,
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'SMART ROBOTIC ARM · 3DOF',
                      style: TextStyle(
                        letterSpacing: 1.6,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      armStatusSubtitle,
                      style: const TextStyle(color: muted, fontSize: 12),
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),

          // START ROBOT BUTTON
          GestureDetector(
            onTapDown: (_) => setState(() => _engineButtonPressed = true),
            onTapUp: (_) => setState(() => _engineButtonPressed = false),
            onTapCancel: () => setState(() => _engineButtonPressed = false),
            child: AnimatedScale(
              scale: _engineButtonPressed ? 0.98 : 1.0,
              duration: const Duration(milliseconds: 90),
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: _startingEngine
                        ? [
                            blue.withValues(alpha: 0.25),
                            const Color(0xFF0F1D33),
                          ]
                        : [
                            blue.withValues(alpha: 0.22),
                            const Color(0xFF0E1B30),
                          ],
                  ),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: blue.withValues(alpha: _startingEngine ? 0.45 : 0.8),
                    width: 1.6,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: blue.withValues(
                        alpha: _startingEngine ? 0.12 : 0.26,
                      ),
                      blurRadius: 16,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    key: const ValueKey('start_robot_button'),
                    borderRadius: BorderRadius.circular(20),
                    onTap: _startingEngine
                        ? null
                        : () => _runStartEngine(robot, esp32),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 18,
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: blue.withValues(alpha: 0.18),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: blue.withValues(alpha: 0.6),
                              ),
                            ),
                            child: _startingEngine
                                ? const SizedBox(
                                    width: 28,
                                    height: 28,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.5,
                                      color: blue,
                                    ),
                                  )
                                : const Icon(
                                    Icons.power_settings_new,
                                    color: blue,
                                    size: 28,
                                  ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _startingEngine
                                      ? 'INITIALIZING...'
                                      : 'START ROBOT',
                                  style: const TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 1.8,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                const Text(
                                  'SYSTEM CHECK & INITIALIZATION',
                                  style: TextStyle(
                                    color: blue,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 1.1,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Icon(
                            Icons.chevron_right,
                            color: blue,
                            size: 26,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),

          if (_lastEngineStatus != null && _lastEngineMessage != null) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: _lastEngineStatus!.color.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: _lastEngineStatus!.color.withValues(alpha: 0.4),
                ),
              ),
              child: Text(
                _lastEngineMessage!,
                style: TextStyle(
                  color: _lastEngineStatus!.color,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],

          const SizedBox(height: 24),

          heading('Quick Controls', 'Access your robot functions'),
          const SizedBox(height: 14),

          Row(
            children: [
              Expanded(
                child: QuickCard(
                  icon: Icons.gamepad,
                  title: 'Control',
                  subtitle: 'Joystick & elbow',
                  onTap: () => widget.onNavigate(1),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: QuickCard(
                  icon: Icons.tune,
                  title: 'Calibration',
                  subtitle: 'Advanced setup',
                  onTap: _openAdvancedCalibration,
                ),
              ),
            ],
          ),

          const SizedBox(height: 12),

          Row(
            children: [
              Expanded(
                child: QuickCard(
                  icon: Icons.bookmark_outline,
                  title: 'Presets',
                  subtitle: 'Saved positions',
                  onTap: () => widget.onNavigate(3),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: QuickCard(
                  icon: Icons.wifi,
                  title: 'Settings',
                  subtitle: 'ESP32 & modes',
                  onTap: () => widget.onNavigate(2),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class QuickCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const QuickCard({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: panel,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: blue, size: 27),
            const SizedBox(height: 15),
            Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text(subtitle, style: const TextStyle(color: muted, fontSize: 11)),
          ],
        ),
      ),
    );
  }
}

class ControlScreen extends StatelessWidget {
  const ControlScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Text(
        'Joystick Control - Coming Next',
        style: TextStyle(fontSize: 18),
      ),
    );
  }
}
