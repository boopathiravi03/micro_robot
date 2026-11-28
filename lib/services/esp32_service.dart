import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;

class Esp32Service {
  String ipAddress = '192.168.4.1';

  String get baseUrl => 'http://$ipAddress';

  Future<bool> connect() async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl/status'))
          .timeout(const Duration(seconds: 4));

      return response.statusCode == 200;
    } on TimeoutException {
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<void> sendCommand(Map<String, dynamic> command) async {
    final response = await http
        .post(
          Uri.parse('$baseUrl/control'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(command),
        )
        .timeout(const Duration(seconds: 3));

    if (response.statusCode != 200) {
      throw Exception('ESP32 command failed');
    }
  }
}
