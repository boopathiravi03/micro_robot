import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'providers/robot_provider.dart';
import 'screens/diagnostics_screen.dart';
import 'screens/joystick_screen.dart';
import 'screens/presets_screen.dart';
import 'screens/settings_screen.dart';
import 'services/esp32_service.dart';

void main() {
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => RobotProvider()),
        ChangeNotifierProvider(create: (_) => Esp32Service()),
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
  const MicroRobotApp({super.key});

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
      home: const MainScreen(),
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
      const DiagnosticsScreen(),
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
                  icon: Icon(Icons.health_and_safety_outlined),
                  selectedIcon: Icon(Icons.health_and_safety),
                  label: 'Diagnostics',
                ),
                NavigationDestination(
                  icon: Icon(Icons.settings_outlined),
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

class DashboardScreen extends StatelessWidget {
  final ValueChanged<int> onNavigate;

  const DashboardScreen({super.key, required this.onNavigate});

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

  @override
  Widget build(BuildContext context) {
    final esp32 = context.watch<Esp32Service>();
    final robot = context.watch<RobotProvider>();

    final String statusTitle;
    final String statusSubtitle;
    final IconData statusIcon;
    final Color statusColor;

    switch (esp32.connectionState) {
      case Esp32ConnectionState.connecting:
        statusTitle = 'Connecting to ESP32...';
        statusSubtitle = 'IP: ${esp32.ipAddress} · Checking /status';
        statusIcon = Icons.sync;
        statusColor = blue;
      case Esp32ConnectionState.connected:
        statusTitle = 'ESP32 Connected';
        statusSubtitle = 'IP: ${esp32.ipAddress} · Ready for commands';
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
        ? 'Not calibrated (${robot.calibratedJointCount}/5)'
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
            onTap: () => onNavigate(3),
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
                      ],
                    ),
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
                  onTap: () => onNavigate(3),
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
                  onTap: () => onNavigate(1),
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
                  onTap: () => onNavigate(2),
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

          const SizedBox(height: 25),

          heading('Quick Controls', 'Access your robot functions'),
          const SizedBox(height: 14),

          Row(
            children: [
              Expanded(
                child: QuickCard(
                  icon: Icons.gamepad,
                  title: 'Joystick',
                  subtitle: 'Movement',
                  onTap: () => onNavigate(1),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: QuickCard(
                  icon: Icons.health_and_safety_outlined,
                  title: 'Diagnostics',
                  subtitle: 'Checks & calibration',
                  onTap: () => onNavigate(2),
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
                  onTap: () => onNavigate(4),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: QuickCard(
                  icon: Icons.wifi,
                  title: 'Connection',
                  subtitle: 'ESP32 setup',
                  onTap: () => onNavigate(3),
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
