import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

enum Esp32ConnectionState { disconnected, connecting, connected, error }

class Esp32Status {
  final String device;
  final String status;
  final String wifi;
  final String ip;
  final String mode;
  final int servoCount;
  final bool hardwareConnected;

  const Esp32Status({
    required this.device,
    required this.status,
    required this.wifi,
    required this.ip,
    required this.mode,
    required this.servoCount,
    required this.hardwareConnected,
  });

  factory Esp32Status.fromJson(Map<String, dynamic> json) {
    final device = json['device'];
    final status = json['status'];
    final wifi = json['wifi'];
    final ip = json['ip'];
    final mode = json['mode'];
    final servoCount = json['servo_count'];
    final hardwareConnected = json['hardware_connected'];

    if (device is! String ||
        device.trim().isEmpty ||
        status is! String ||
        status.trim().isEmpty) {
      throw const FormatException('Missing required ESP32 device or status.');
    }

    return Esp32Status(
      device: device.trim(),
      status: status.trim(),
      wifi: wifi is String ? wifi.trim() : 'unknown',
      ip: ip is String ? ip.trim() : Esp32Service.defaultIp,
      mode: mode is String ? mode.trim() : 'unknown',
      servoCount: servoCount is num ? servoCount.toInt() : 4,
      hardwareConnected: hardwareConnected is bool ? hardwareConnected : false,
    );
  }
}

class CommandResult {
  final bool success;
  final String message;

  const CommandResult({required this.success, required this.message});
}

void showCommandFeedback(BuildContext context, CommandResult result) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(result.message),
        backgroundColor: result.success
            ? Colors.green.shade800
            : Colors.red.shade800,
      ),
    );
}

class Esp32Service extends ChangeNotifier {
  static const String defaultIp = '192.168.4.1';
  static const String expectedDeviceName = 'Micro Robot ESP32';
  static const String _ipKey = 'micro_robot_esp32_ip';
  static const MethodChannel _networkChannel = MethodChannel(
    'micro_robot/network',
  );

  final http.Client _client;

  String ipAddress = defaultIp;
  bool connected = false;
  bool loading = false;
  bool sendingCommand = false;
  String? errorMessage;
  Esp32Status? lastStatus;
  DateTime? lastConnectedAt;

  String get baseUrl => 'http://$ipAddress';

  Esp32ConnectionState get connectionState {
    if (loading) return Esp32ConnectionState.connecting;
    if (connected) return Esp32ConnectionState.connected;
    if (errorMessage != null) return Esp32ConnectionState.error;
    return Esp32ConnectionState.disconnected;
  }

  Esp32Service({http.Client? client}) : _client = client ?? http.Client() {
    _loadSavedIp();
  }

  Future<void> _loadSavedIp() async {
    final prefs = await SharedPreferences.getInstance();
    ipAddress = prefs.getString(_ipKey) ?? defaultIp;
    notifyListeners();
  }

  Future<void> _bindWifiNetworkIfAndroid() async {
    if (kIsWeb) return;
    try {
      if (Platform.isAndroid) {
        await _networkChannel.invokeMethod<bool>('bindWifiNetwork');
      }
    } catch (_) {
      // Safe no-op when platform channel is unavailable (e.g. unit tests).
    }
  }

  Future<void> _unbindWifiNetworkIfAndroid() async {
    if (kIsWeb) return;
    try {
      if (Platform.isAndroid) {
        await _networkChannel.invokeMethod<bool>('unbindNetwork');
      }
    } catch (_) {
      // Safe no-op when platform channel is unavailable.
    }
  }

  Future<bool> updateIpAddress(String value) async {
    final newIp = value.trim();
    final parsed = InternetAddress.tryParse(newIp);

    if (parsed == null || parsed.type != InternetAddressType.IPv4) {
      errorMessage = 'Enter a valid IPv4 address (e.g. 192.168.4.1).';
      notifyListeners();
      return false;
    }

    ipAddress = newIp;
    connected = false;
    errorMessage = null;
    lastStatus = null;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_ipKey, newIp);

    notifyListeners();
    return true;
  }

  Future<bool> connect() async {
    loading = true;
    connected = false;
    errorMessage = null;
    notifyListeners();

    try {
      await _bindWifiNetworkIfAndroid();

      final response = await _client
          .get(Uri.parse('$baseUrl/status'))
          .timeout(const Duration(seconds: 4));

      if (response.statusCode != 200) {
        errorMessage = 'ESP32 responded with status ${response.statusCode}.';
        return false;
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        errorMessage = 'Malformed status response from ESP32.';
        return false;
      }

      final parsedStatus = Esp32Status.fromJson(decoded);
      if (parsedStatus.device != expectedDeviceName ||
          parsedStatus.status.toLowerCase() != 'online') {
        errorMessage =
            'Unexpected ESP32 device (${parsedStatus.device}) or status (${parsedStatus.status}).';
        return false;
      }

      lastStatus = parsedStatus;
      lastConnectedAt = DateTime.now();
      connected = true;
      errorMessage = null;
      return true;
    } on TimeoutException {
      errorMessage = 'Connection timed out. Check Wi-Fi and ESP32.';
      return false;
    } on SocketException {
      errorMessage = 'Could not reach ESP32. Check your Wi-Fi connection.';
      return false;
    } on http.ClientException {
      errorMessage = 'HTTP communication error with ESP32.';
      return false;
    } on FormatException {
      errorMessage = 'Malformed status response from ESP32.';
      return false;
    } catch (_) {
      errorMessage = 'Unable to connect. Check the IP address and ESP32.';
      return false;
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  /// Safe connection test using GET /status only (never sends motor commands).
  Future<bool> testConnection() => connect();

  /// Reconnects safely using GET /status only.
  Future<bool> reconnect() => connect();

  void disconnect() {
    connected = false;
    errorMessage = null;
    unawaited(_unbindWifiNetworkIfAndroid());
    notifyListeners();
  }

  Future<CommandResult> sendCommand(Map<String, dynamic> command) async {
    if (!connected) {
      return const CommandResult(
        success: false,
        message: 'ESP32 is not connected.',
      );
    }

    sendingCommand = true;
    notifyListeners();

    try {
      await _bindWifiNetworkIfAndroid();

      final response = await _client
          .post(
            Uri.parse('$baseUrl/control'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(command),
          )
          .timeout(const Duration(seconds: 3));

      if (response.statusCode == 200) {
        errorMessage = null;
        return const CommandResult(
          success: true,
          message: 'Command confirmed by ESP32.',
        );
      }

      connected = false;
      errorMessage =
          'ESP32 returned status ${response.statusCode}. Connection lost.';
      return CommandResult(success: false, message: errorMessage!);
    } on TimeoutException {
      connected = false;
      errorMessage = 'Command timed out. Check Wi-Fi and ESP32.';
      return CommandResult(success: false, message: errorMessage!);
    } on SocketException {
      connected = false;
      errorMessage = 'Could not reach ESP32. Connection lost.';
      return CommandResult(success: false, message: errorMessage!);
    } on http.ClientException {
      connected = false;
      errorMessage = 'HTTP communication error. Connection lost.';
      return CommandResult(success: false, message: errorMessage!);
    } catch (_) {
      connected = false;
      errorMessage = 'Command failed. Check ESP32 connection.';
      return CommandResult(success: false, message: errorMessage!);
    } finally {
      sendingCommand = false;
      notifyListeners();
    }
  }
}
