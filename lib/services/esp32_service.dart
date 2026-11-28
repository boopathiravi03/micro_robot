import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

enum Esp32ConnectionState { disconnected, connecting, connected, error }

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
  static const String _ipKey = 'micro_robot_esp32_ip';

  final http.Client _client;

  String ipAddress = defaultIp;
  bool connected = false;
  bool loading = false;
  bool sendingCommand = false;
  String? errorMessage;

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
      final response = await _client
          .get(Uri.parse('$baseUrl/status'))
          .timeout(const Duration(seconds: 4));

      if (response.statusCode == 200) {
        connected = true;
        errorMessage = null;
        return true;
      }

      errorMessage = 'ESP32 responded with status ${response.statusCode}.';
      return false;
    } on TimeoutException {
      errorMessage = 'Connection timed out. Check Wi-Fi and ESP32.';
      return false;
    } on SocketException {
      errorMessage = 'Could not reach ESP32. Check your Wi-Fi connection.';
      return false;
    } catch (_) {
      errorMessage = 'Unable to connect. Check the IP address and ESP32.';
      return false;
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  void disconnect() {
    connected = false;
    errorMessage = null;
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
