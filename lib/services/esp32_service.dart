import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class Esp32Service extends ChangeNotifier {
  static const String defaultIp = '192.168.4.1';
  static const String _ipKey = 'micro_robot_esp32_ip';

  String ipAddress = defaultIp;
  bool connected = false;
  bool loading = false;
  String? errorMessage;

  String get baseUrl => 'http://$ipAddress';

  Esp32Service() {
    _loadSavedIp();
  }

  Future<void> _loadSavedIp() async {
    final prefs = await SharedPreferences.getInstance();
    ipAddress = prefs.getString(_ipKey) ?? defaultIp;
    notifyListeners();
  }

  Future<bool> updateIpAddress(String value) async {
    final newIp = value.trim();

    if (InternetAddress.tryParse(newIp) == null) {
      errorMessage = 'Enter a valid IP address.';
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
      final response = await http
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

  Future<void> sendCommand(Map<String, dynamic> command) async {
    if (!connected) {
      throw Exception('ESP32 is not connected.');
    }

    final response = await http
        .post(
          Uri.parse('$baseUrl/control'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(command),
        )
        .timeout(const Duration(seconds: 3));

    if (response.statusCode != 200) {
      connected = false;
      errorMessage = 'Connection lost while sending command.';
      notifyListeners();
      throw Exception(errorMessage);
    }
  }
}
