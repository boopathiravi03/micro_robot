import 'package:flutter/material.dart';
import '../services/esp32_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final Esp32Service service = Esp32Service();
  final TextEditingController ipController =
      TextEditingController(text: '192.168.4.1');

  bool connected = false;
  bool loading = false;

  Future<void> connectRobot() async {
    setState(() {
      loading = true;
      connected = false;
    });

    service.ipAddress = ipController.text.trim();

    final result = await service.connect();

    if (!mounted) return;

    setState(() {
      connected = result;
      loading = false;
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result
              ? 'ESP32 connected successfully!'
              : 'Connection failed. Check Wi-Fi and ESP32.',
        ),
      ),
    );
  }

  @override
  void dispose() {
    ipController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Device Connection',
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Connect Micro Robot to your ESP32 controller.',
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
                    connected ? Icons.wifi : Icons.wifi_off,
                    size: 65,
                    color: connected ? Colors.green : Colors.orange,
                  ),
                  const SizedBox(height: 15),
                  Text(
                    connected ? 'Connected' : 'Not Connected',
                    style: const TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    connected
                        ? 'ESP32 is responding'
                        : 'Waiting for ESP32 connection',
                    style: const TextStyle(color: Colors.white54),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 25),
            const Text(
              'Wi-Fi Instructions',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.bold,
              ),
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
                  Text('3. Connect to MicroRobot.'),
                  SizedBox(height: 9),
                  Text('4. Return to this application.'),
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
                onPressed: loading ? null : connectRobot,
                icon: loading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                        ),
                      )
                    : const Icon(Icons.wifi),
                label: Text(
                  loading ? 'Connecting...' : 'Connect to ESP32',
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (connected)
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: () {
                    setState(() => connected = false);
                  },
                  child: const Text('Disconnect App'),
                ),
              ),
            const SizedBox(height: 15),
            const Text(
              'Note: The ESP32 firmware must provide a /status endpoint '
              'before this connection test can succeed.',
              style: TextStyle(
                color: Colors.white54,
                fontSize: 12,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
