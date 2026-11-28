import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'providers/robot_provider.dart';
import 'screens/joystick_screen.dart';
import 'screens/presets_screen.dart';
import 'screens/servo_screen.dart';
import 'screens/settings_screen.dart';
import 'services/esp32_service.dart';

void main() {
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(
          create: (_) => RobotProvider(),
        ),
        ChangeNotifierProvider(
          create: (_) => Esp32Service(),
        ),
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
    await SystemChrome.setPreferredOrientations(
      index == 1
          ? [
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ]
          : [
              DeviceOrientation.portraitUp,
            ],
    );

    if (!mounted) return;

    setState(() => selectedIndex = index);
  }

  @override
  Widget build(BuildContext context) {
    final List<Widget> screens = [
      DashboardScreen(
        onNavigate: _selectTab,
      ),
      JoystickScreen(
        onExit: () => _selectTab(0),
      ),
      const ServoScreen(),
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
            icon: Icon(Icons.tune),
            label: 'Servos',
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

  const DashboardScreen({
    super.key,
    required this.onNavigate,
  });

  Widget heading(String title, String subtitle) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title,
            style: const TextStyle(
                fontSize: 20, fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        Text(subtitle, style: const TextStyle(color: muted)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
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
                    Text('MICRO ROBOT',
                        style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.5)),
                    Text('Robotic Arm Controller',
                        style: TextStyle(color: muted, fontSize: 12)),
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

          const Text('Hello, Operator 👋',
              style: TextStyle(fontSize: 25, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          const Text('Ready to control your robotic arm?',
              style: TextStyle(color: muted)),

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
                  const Icon(Icons.wifi_off, color: Colors.orange, size: 30),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('ESP32 Disconnected',
                            style: TextStyle(fontWeight: FontWeight.bold)),
                        SizedBox(height: 4),
                        Text('Connect to Micro Robot Wi-Fi',
                            style: TextStyle(color: muted, fontSize: 12)),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right, color: muted),
                ],
              ),
            ),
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
                Icon(Icons.settings, size: 145,
                    color: blue.withValues(alpha: 0.07)),
                const Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.precision_manufacturing,
                        size: 85, color: blue),
                    SizedBox(height: 12),
                    Text('ROBOTIC ARM',
                        style: TextStyle(
                            letterSpacing: 2,
                            fontWeight: FontWeight.bold)),
                    Text('Awaiting connection',
                        style: TextStyle(color: muted, fontSize: 12)),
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
                  icon: Icons.tune,
                  title: 'Servo Control',
                  subtitle: 'Motor angles',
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
            Text(title,
                style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text(subtitle,
                style: const TextStyle(color: muted, fontSize: 11)),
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
      child: Text('Joystick Control - Coming Next',
          style: TextStyle(fontSize: 18)),
    );
  }
}


