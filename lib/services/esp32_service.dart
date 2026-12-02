import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/servo_model.dart';

enum Esp32ConnectionState { disconnected, connecting, connected, error }

class ServoChannelStatus {
  final String id;
  final String name;
  final String model;
  final int gpio;
  final int minAngle;
  final int maxAngle;
  final int currentAngle;
  final int targetAngle;
  final bool attached;
  final bool configured;
  final bool outputEnabled;
  final bool verified;
  final int? lastTestedMs;

  const ServoChannelStatus({
    required this.id,
    required this.name,
    required this.model,
    required this.gpio,
    this.minAngle = 0,
    this.maxAngle = 180,
    this.currentAngle = 90,
    this.targetAngle = 90,
    this.attached = false,
    required this.configured,
    required this.outputEnabled,
    required this.verified,
    this.lastTestedMs,
  });

  static String _defaultNameForId(String id) {
    return switch (id.toUpperCase()) {
      'J1' => 'Base',
      'J2' => 'Shoulder',
      'J3' => 'Elbow',
      'G1' => 'Gripper',
      _ => id,
    };
  }

  factory ServoChannelStatus.fromJson(Map<String, dynamic> json) {
    final id = (json['id'] as String? ?? '').trim();
    final rawName = (json['name'] as String? ?? '').trim();
    final gpio = (json['gpio'] as num?)?.toInt() ?? -1;
    return ServoChannelStatus(
      id: id,
      name: rawName.isNotEmpty ? rawName : _defaultNameForId(id),
      model: (json['model'] as String? ?? 'SG90').trim(),
      gpio: gpio,
      minAngle: (json['min_angle'] as num?)?.toInt() ?? 0,
      maxAngle: (json['max_angle'] as num?)?.toInt() ?? 180,
      currentAngle: (json['current_angle'] as num?)?.toInt() ?? 90,
      targetAngle: (json['target_angle'] as num?)?.toInt() ?? 90,
      attached: json['attached'] as bool? ?? false,
      configured: json['configured'] as bool? ?? (gpio >= 0),
      outputEnabled: json['output_enabled'] as bool? ?? false,
      verified: json['verified'] as bool? ?? false,
      lastTestedMs: (json['last_tested_ms'] as num?)?.toInt(),
    );
  }
}

class Esp32Status {
  final bool online;
  final String device;
  final String robot;
  final String status;
  final String wifi;
  final String ssid;
  final String ip;
  final String mode;
  final int servoCount;
  final int verifiedServoCount;
  final bool hardwareConnected;
  final bool outputEnabled;
  final bool emergencyStopped;
  final bool motionActive;
  final bool selfTestActive;
  final bool selfTestCompleted;
  final String selfTestState;
  final String selfTestCurrentServo;
  final int selfTestProgress;
  final String lastCommand;
  final List<ServoChannelStatus> servoChannels;
  final Map<String, double> angles;
  final Map<String, double> targets;

  const Esp32Status({
    this.online = true,
    required this.device,
    this.robot = '3DOF + Gripper',
    required this.status,
    required this.wifi,
    this.ssid = 'MicroRobot',
    required this.ip,
    required this.mode,
    required this.servoCount,
    this.verifiedServoCount = 0,
    required this.hardwareConnected,
    this.outputEnabled = false,
    this.emergencyStopped = false,
    this.motionActive = false,
    this.selfTestActive = false,
    this.selfTestCompleted = false,
    this.selfTestState = 'idle',
    this.selfTestCurrentServo = '',
    this.selfTestProgress = 0,
    this.lastCommand = 'none',
    this.servoChannels = const [],
    this.angles = const {},
    this.targets = const {},
  });

  static Map<String, double> _parseAngleMap(dynamic raw) {
    if (raw is List) {
      const keys = ['Base', 'Shoulder', 'Elbow', 'Gripper'];
      final out = <String, double>{};
      for (int i = 0; i < raw.length && i < keys.length; i++) {
        if (raw[i] is num) {
          out[keys[i]] = (raw[i] as num).toDouble();
        }
      }
      return Map.unmodifiable(out);
    }
    if (raw is! Map) return const {};
    final out = <String, double>{};
    for (final entry in raw.entries) {
      if (entry.key is String && entry.value is num) {
        out[entry.key as String] = (entry.value as num).toDouble();
      }
    }
    return Map.unmodifiable(out);
  }

  static List<ServoChannelStatus> _parseChannels(dynamic raw) {
    if (raw == null) return const [];
    if (raw is! List) {
      throw const FormatException('Invalid servo_channels array.');
    }
    final out = <ServoChannelStatus>[];
    for (final item in raw) {
      if (item is Map<String, dynamic>) {
        out.add(ServoChannelStatus.fromJson(item));
      } else if (item is Map) {
        out.add(ServoChannelStatus.fromJson(Map<String, dynamic>.from(item)));
      } else {
        throw const FormatException('Invalid servo_channels entry.');
      }
    }
    return List.unmodifiable(out);
  }

  factory Esp32Status.fromJson(Map<String, dynamic> json) {
    final rawDevice = json['device'];
    final device = rawDevice is String && rawDevice.trim().isNotEmpty
        ? rawDevice.trim()
        : throw const FormatException('Missing required "device" string.');

    final rawOnline = json['online'];
    final rawStatus = json['status'];
    if (rawOnline != null && rawOnline is! bool) {
      throw const FormatException('Invalid "online" boolean.');
    }
    if (rawStatus != null && rawStatus is! String) {
      throw const FormatException('Invalid "status" string.');
    }

    final statusStr = rawStatus is String && rawStatus.trim().isNotEmpty
        ? rawStatus.trim()
        : (rawOnline == true ? 'online' : 'offline');
    final isOnline = rawOnline == true || statusStr.toLowerCase() == 'online';
    if (rawOnline == null && rawStatus == null) {
      throw const FormatException('Missing required "online" or "status".');
    }

    final robot = json['robot'] is String
        ? (json['robot'] as String).trim()
        : '3DOF + Gripper';
    final wifi = json['wifi'] is String
        ? (json['wifi'] as String).trim()
        : (isOnline ? 'connected' : 'disconnected');
    final ssid = json['ssid'] is String
        ? (json['ssid'] as String).trim()
        : 'MicroRobot';
    final ip = json['ip'] is String
        ? (json['ip'] as String).trim()
        : Esp32Service.defaultIp;
    final mode = json['mode'] is String
        ? (json['mode'] as String).trim()
        : 'manual';
    final servoCount = json['servo_count'] is num
        ? (json['servo_count'] as num).toInt()
        : 4;
    final hardwareConnected = json['hardware_connected'] is bool
        ? json['hardware_connected'] as bool
        : false;
    final outputEnabled =
        (json['servo_output_enabled'] as bool?) ??
        (json['output_enabled'] as bool?) ??
        false;
    final emergencyStopped =
        (json['emergency_stop'] as bool?) ??
        (json['emergency_stopped'] as bool?) ??
        false;
    final motionActive = json['motion_active'] is bool
        ? json['motion_active'] as bool
        : false;
    final selfTestActive = json['self_test_active'] is bool
        ? json['self_test_active'] as bool
        : false;
    final selfTestCompleted = json['self_test_completed'] is bool
        ? json['self_test_completed'] as bool
        : false;
    final selfTestState = json['self_test_state'] is String
        ? (json['self_test_state'] as String).trim()
        : 'idle';
    final selfTestCurrentServo = json['self_test_current_servo'] is String
        ? (json['self_test_current_servo'] as String).trim()
        : '';
    final selfTestProgress = json['self_test_progress'] is num
        ? (json['self_test_progress'] as num).toInt()
        : 0;
    final lastCommand = json['last_command'] is String
        ? (json['last_command'] as String).trim()
        : 'none';
    final channels = _parseChannels(json['servo_channels']);
    final verifiedCountRaw = json['verified_servo_count'];
    final verifiedCount = verifiedCountRaw is num
        ? verifiedCountRaw.toInt()
        : channels.where((c) => c.verified).length;

    return Esp32Status(
      online: isOnline,
      device: device,
      robot: robot,
      status: statusStr,
      wifi: wifi,
      ssid: ssid,
      ip: ip,
      mode: mode,
      servoCount: servoCount,
      verifiedServoCount: verifiedCount,
      hardwareConnected: hardwareConnected,
      outputEnabled: outputEnabled,
      emergencyStopped: emergencyStopped,
      motionActive: motionActive,
      selfTestActive: selfTestActive,
      selfTestCompleted: selfTestCompleted,
      selfTestState: selfTestState,
      selfTestCurrentServo: selfTestCurrentServo,
      selfTestProgress: selfTestProgress,
      lastCommand: lastCommand,
      servoChannels: channels,
      angles: _parseAngleMap(json['angles']),
      targets: _parseAngleMap(json['targets']),
    );
  }
}

class CommandResult {
  final bool success;
  final bool accepted;
  final bool executed;
  final bool dryRun;
  final String? errorCode;
  final String message;

  const CommandResult({
    required this.success,
    this.accepted = false,
    this.executed = false,
    this.dryRun = false,
    this.errorCode,
    required this.message,
  });
}

void showCommandFeedback(BuildContext context, CommandResult result) {
  if (!context.mounted) return;
  final isDryRunInfo = result.success && result.dryRun && !result.executed;
  final displayMessage = isDryRunInfo
      ? '${result.message} (Dry-run only · no physical motion)'
      : result.message;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(displayMessage),
        backgroundColor: !result.success
            ? Colors.red.shade800
            : isDryRunInfo
            ? Colors.blueGrey.shade800
            : Colors.green.shade800,
      ),
    );
}

class Esp32Service extends ChangeNotifier {
  static const String defaultIp = '192.168.4.1';
  static const String expectedDeviceName = 'Micro Robot';
  static const Set<String> acceptedDeviceNames = {
    'Micro Robot',
    'Micro Robot ESP32',
  };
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
  String? lastRawStatusBody;
  Esp32Status? lastStatus;
  DateTime? lastConnectedAt;

  bool _joystickInFlight = false;
  Map<String, dynamic>? _pendingJoystickPayload;
  Completer<CommandResult>? _pendingJoystickCompleter;
  bool _joystickReleasePending = false;
  DateTime? _lastJoystickStopAt;

  bool _elbowInFlight = false;
  Map<String, dynamic>? _pendingElbowPayload;
  Completer<CommandResult>? _pendingElbowCompleter;
  bool _elbowStopPending = false;
  DateTime? _lastElbowStopAt;

  String get baseUrl => 'http://$ipAddress';

  List<ServoChannelStatus> get servoChannels {
    final channels = lastStatus?.servoChannels;
    if (channels != null && channels.isNotEmpty) {
      return channels;
    }
    return [
      for (final j in RobotJoint.values)
        ServoChannelStatus(
          id: j.motorId,
          name: j.key,
          model: j.servoType,
          gpio: j.defaultGpio,
          configured: false,
          outputEnabled: false,
          verified: false,
        ),
    ];
  }

  int get verifiedServoCount {
    if (!connected || lastStatus == null) return 0;
    if (lastStatus!.servoChannels.isNotEmpty) {
      return lastStatus!.servoChannels.where((c) => c.verified).length;
    }
    return lastStatus!.verifiedServoCount;
  }

  bool get allServosVerified => verifiedServoCount >= RobotJoint.values.length;

  bool get selfTestActive => connected && (lastStatus?.selfTestActive ?? false);

  Future<bool> _fetchAndParseStatus({
    required Duration timeout,
    required String timeoutMsg,
    required String socketMsg,
  }) async {
    try {
      await _bindWifiNetworkIfAndroid();

      final response = await _client
          .get(Uri.parse('$baseUrl/status'))
          .timeout(timeout);
      lastRawStatusBody = response.body;
      debugPrint(
        '[Esp32Service] GET $baseUrl/status (${response.statusCode}): ${response.body}',
      );

      if (response.statusCode != 200) {
        connected = false;
        errorMessage = 'ESP32 responded with status ${response.statusCode}.';
        notifyListeners();
        return false;
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        connected = false;
        errorMessage =
            'Malformed status response from ESP32 (expected JSON object, got: ${response.body}).';
        notifyListeners();
        return false;
      }

      final parsedStatus = Esp32Status.fromJson(decoded);
      if (!acceptedDeviceNames.contains(parsedStatus.device) ||
          !parsedStatus.online) {
        connected = false;
        errorMessage =
            'Unexpected ESP32 device (${parsedStatus.device}) or offline status (${parsedStatus.status}).';
        notifyListeners();
        return false;
      }

      lastStatus = parsedStatus;
      lastConnectedAt = DateTime.now();
      connected = true;
      errorMessage = null;
      notifyListeners();
      return true;
    } on TimeoutException {
      connected = false;
      errorMessage = timeoutMsg;
      notifyListeners();
      return false;
    } on SocketException {
      connected = false;
      errorMessage = socketMsg;
      notifyListeners();
      return false;
    } on http.ClientException {
      connected = false;
      errorMessage = 'HTTP communication error with ESP32.';
      notifyListeners();
      return false;
    } on FormatException catch (e, st) {
      debugPrint(
        '[Esp32Service] FormatException parsing /status: $e\nRaw: $lastRawStatusBody\n$st',
      );
      connected = false;
      final preview = (lastRawStatusBody ?? '').trim();
      final snippet = preview.length > 120
          ? '${preview.substring(0, 120)}...'
          : preview;
      errorMessage =
          'Malformed status response from ESP32 (${e.message})${snippet.isNotEmpty ? ": $snippet" : "."}';
      notifyListeners();
      return false;
    } catch (e, st) {
      debugPrint(
        '[Esp32Service] Unexpected /status error: $e\nRaw: $lastRawStatusBody\n$st',
      );
      connected = false;
      errorMessage = 'Unable to connect. Check the IP address and ESP32.';
      notifyListeners();
      return false;
    }
  }

  /// Lightweight GET /status poll used during startup self-test monitoring
  /// without flickering the connection state to "connecting".
  Future<bool> pollStatus() {
    return _fetchAndParseStatus(
      timeout: const Duration(seconds: 3),
      timeoutMsg: 'Connection timed out while monitoring startup self-test.',
      socketMsg: 'Connection lost while monitoring startup self-test.',
    );
  }

  /// Sends the sequential ESP32 startup self-test command.
  Future<CommandResult> startSelfTest({
    int delta = 3,
    int dwellMs = 250,
  }) async {
    return sendCommand({
      'type': 'self_test',
      'delta': delta,
      'dwell_ms': dwellMs,
    });
  }

  /// Sends conservative individual servo test signal (never marks verified automatically).
  Future<CommandResult> testServo(String motorId) async {
    return sendCommand({'type': 'servo_test', 'motor': motorId});
  }

  /// Persists explicit manual user observation for a single servo channel.
  Future<CommandResult> verifyServo(
    String motorId, {
    required bool verified,
  }) async {
    final res = await sendCommand({
      'type': 'servo_verify',
      'motor': motorId,
      'verified': verified,
    });
    if (res.success) {
      await connect();
    }
    return res;
  }

  /// Clears all channel verifications on ESP32 and refreshes /status.
  Future<CommandResult> clearAllServoVerifications() async {
    final res = await sendCommand({'type': 'servo_verify_clear_all'});
    if (res.success) {
      await connect();
    }
    return res;
  }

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
      return await _fetchAndParseStatus(
        timeout: const Duration(seconds: 4),
        timeoutMsg: 'Connection timed out. Check Wi-Fi and ESP32.',
        socketMsg: 'Could not reach ESP32. Check your Wi-Fi connection.',
      );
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
    cancelPendingJoystickCommands();
    cancelPendingElbowCommands();
    connected = false;
    errorMessage = null;
    unawaited(_unbindWifiNetworkIfAndroid());
    notifyListeners();
  }

  /// Cancels any queued Elbow movement that has not yet been dispatched.
  void cancelPendingElbowCommands() {
    _pendingElbowPayload = null;
    _elbowStopPending = false;
    final completer = _pendingElbowCompleter;
    _pendingElbowCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete(
        const CommandResult(
          success: false,
          accepted: false,
          executed: false,
          errorCode: 'cancelled',
          message: 'Elbow command cancelled.',
        ),
      );
    }
  }

  /// Stops a single motor (`{"type":"stop","motor":motorId}`).
  /// For J3 Elbow, routes through the serialized Elbow queue so any in-flight
  /// Elbow request finishes first and queued steps cannot override the stop.
  Future<CommandResult> stopMotor(String motorId) async {
    final payload = <String, dynamic>{'type': 'stop', 'motor': motorId};
    debugPrint('[Esp32Service] STOP request: $payload');
    final result = motorId.toUpperCase() == 'J3'
        ? await sendElbowCommand(payload)
        : await sendCommand(payload);
    debugPrint(
      '[Esp32Service] STOP response ($motorId): ok=${result.success} msg=${result.message}',
    );
    return result;
  }

  /// Stops a list of motors (`{"type":"stop","motors":motorIds}`).
  /// For J1/J2, routes through the serialized joystick queue so any in-flight
  /// joystick request finishes first and queued movements cannot override stop.
  Future<CommandResult> stopMotors(List<String> motorIds) async {
    final payload = <String, dynamic>{'type': 'stop', 'motors': motorIds};
    debugPrint('[Esp32Service] STOP request: $payload');
    final isJoystickMotors = motorIds.any(
      (id) => id.toUpperCase() == 'J1' || id.toUpperCase() == 'J2',
    );
    final result = isJoystickMotors
        ? await sendJoystickCommand(payload)
        : await sendCommand(payload);
    debugPrint(
      '[Esp32Service] STOP response ($motorIds): ok=${result.success} msg=${result.message}',
    );
    return result;
  }

  /// Serialized single-flight queue for J3 Elbow hold commands and J3 STOP.
  Future<CommandResult> sendElbowCommand(Map<String, dynamic> payload) {
    if (!connected) {
      return Future.value(
        const CommandResult(
          success: false,
          accepted: false,
          executed: false,
          errorCode: 'not_connected',
          message: 'ESP32 is not connected.',
        ),
      );
    }

    final isStop = payload['type'] == 'stop';
    if (isStop) {
      final oldCompleter = _pendingElbowCompleter;
      if (oldCompleter != null && !oldCompleter.isCompleted) {
        oldCompleter.complete(
          const CommandResult(
            success: false,
            accepted: false,
            executed: false,
            errorCode: 'superseded_by_release',
            message: 'Elbow movement superseded by stop.',
          ),
        );
      }
      _pendingElbowPayload = Map<String, dynamic>.from(payload);
      _pendingElbowCompleter = Completer<CommandResult>();
      _elbowStopPending = true;
    } else {
      if (_elbowStopPending) {
        debugPrint(
          '[Esp32Service] Elbow movement rejected while stop pending: $payload',
        );
        return Future.value(
          const CommandResult(
            success: false,
            accepted: false,
            executed: false,
            errorCode: 'superseded_by_release',
            message: 'Elbow movement ignored while stop is pending.',
          ),
        );
      }
      if (_lastElbowStopAt != null) {
        final dtMs = DateTime.now().difference(_lastElbowStopAt!).inMilliseconds;
        debugPrint(
          '[Esp32Service] Later Elbow movement after stop (dt=${dtMs}ms): $payload',
        );
        _lastElbowStopAt = null;
      }
      debugPrint('[Esp32Service] Elbow movement queued: $payload');
      _pendingElbowPayload = Map<String, dynamic>.from(payload);
      _pendingElbowCompleter ??= Completer<CommandResult>();
    }

    final future = _pendingElbowCompleter!.future;
    if (!_elbowInFlight) {
      unawaited(_drainElbowQueue());
    }
    return future;
  }

  Future<void> _drainElbowQueue() async {
    if (_elbowInFlight) return;
    _elbowInFlight = true;
    try {
      while (_pendingElbowPayload != null && connected) {
        final payload = _pendingElbowPayload!;
        final completer = _pendingElbowCompleter;
        final isStop = payload['type'] == 'stop';

        _pendingElbowPayload = null;
        _pendingElbowCompleter = null;
        _elbowStopPending = isStop;

        final result = await sendCommand(payload);
        if (isStop) {
          _lastElbowStopAt = DateTime.now();
          if (_pendingElbowPayload == null) {
            _elbowStopPending = false;
          }
        }
        if (completer != null && !completer.isCompleted) {
          completer.complete(result);
        }
      }
    } finally {
      final leftover = _pendingElbowCompleter;
      _pendingElbowPayload = null;
      _pendingElbowCompleter = null;
      if (leftover != null && !leftover.isCompleted) {
        leftover.complete(
          const CommandResult(
            success: false,
            accepted: false,
            executed: false,
            errorCode: 'not_connected',
            message: 'ESP32 disconnected before queued Elbow command ran.',
          ),
        );
      }
      _elbowStopPending = false;
      _elbowInFlight = false;
    }
  }

  /// Cancels any queued non-neutral joystick movement that has not yet been
  /// dispatched to the ESP32 (used on Emergency Stop, disconnect, or release).
  void cancelPendingJoystickCommands() {
    _pendingJoystickPayload = null;
    _joystickReleasePending = false;
    final completer = _pendingJoystickCompleter;
    _pendingJoystickCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete(
        const CommandResult(
          success: false,
          accepted: false,
          executed: false,
          errorCode: 'cancelled',
          message: 'Joystick command cancelled.',
        ),
      );
    }
  }

  /// Sends joystick commands through a serialized, latest-value-wins queue so
  /// concurrent HTTP requests cannot arrive out of order and a release (0,0)
  /// always executes after any already in-flight movement without being
  /// overwritten by older drag values.
  Future<CommandResult> sendJoystickCommand(Map<String, dynamic> payload) {
    if (!connected) {
      return Future.value(
        const CommandResult(
          success: false,
          accepted: false,
          executed: false,
          errorCode: 'not_connected',
          message: 'ESP32 is not connected.',
        ),
      );
    }

    final x = (payload['x'] as num?)?.toDouble() ?? 0.0;
    final y = (payload['y'] as num?)?.toDouble() ?? 0.0;
    final isRelease =
        payload['type'] == 'stop' || (x.abs() < 0.001 && y.abs() < 0.001);

    if (isRelease) {
      final oldCompleter = _pendingJoystickCompleter;
      if (oldCompleter != null && !oldCompleter.isCompleted) {
        oldCompleter.complete(
          const CommandResult(
            success: false,
            accepted: false,
            executed: false,
            errorCode: 'superseded_by_release',
            message: 'Joystick movement superseded by release.',
          ),
        );
      }
      _pendingJoystickPayload = Map<String, dynamic>.from(payload);
      _pendingJoystickCompleter = Completer<CommandResult>();
      _joystickReleasePending = true;
    } else {
      if (_joystickReleasePending) {
        debugPrint(
          '[Esp32Service] Joystick movement rejected while stop/release pending: $payload',
        );
        return Future.value(
          const CommandResult(
            success: false,
            accepted: false,
            executed: false,
            errorCode: 'superseded_by_release',
            message: 'Joystick movement ignored while release is pending.',
          ),
        );
      }
      if (_lastJoystickStopAt != null) {
        final dtMs = DateTime.now()
            .difference(_lastJoystickStopAt!)
            .inMilliseconds;
        debugPrint(
          '[Esp32Service] Later joystick movement after stop (dt=${dtMs}ms): $payload',
        );
        _lastJoystickStopAt = null;
      }
      debugPrint('[Esp32Service] Joystick movement queued: $payload');
      _pendingJoystickPayload = Map<String, dynamic>.from(payload);
      _pendingJoystickCompleter ??= Completer<CommandResult>();
    }

    final future = _pendingJoystickCompleter!.future;
    if (!_joystickInFlight) {
      unawaited(_drainJoystickQueue());
    }
    return future;
  }

  Future<void> _drainJoystickQueue() async {
    if (_joystickInFlight) return;
    _joystickInFlight = true;
    try {
      while (_pendingJoystickPayload != null && connected) {
        final payload = _pendingJoystickPayload!;
        final completer = _pendingJoystickCompleter;
        final isRelease =
            payload['type'] == 'stop' ||
            (((payload['x'] as num?)?.toDouble() ?? 0.0).abs() < 0.001 &&
                ((payload['y'] as num?)?.toDouble() ?? 0.0).abs() < 0.001);

        _pendingJoystickPayload = null;
        _pendingJoystickCompleter = null;
        _joystickReleasePending = isRelease;

        final result = await sendCommand(payload);
        if (isRelease) {
          _lastJoystickStopAt = DateTime.now();
          if (_pendingJoystickPayload == null) {
            _joystickReleasePending = false;
          }
        }
        if (completer != null && !completer.isCompleted) {
          completer.complete(result);
        }
      }
    } finally {
      final leftover = _pendingJoystickCompleter;
      _pendingJoystickPayload = null;
      _pendingJoystickCompleter = null;
      if (leftover != null && !leftover.isCompleted) {
        leftover.complete(
          const CommandResult(
            success: false,
            accepted: false,
            executed: false,
            errorCode: 'not_connected',
            message: 'ESP32 disconnected before queued joystick command ran.',
          ),
        );
      }
      _joystickReleasePending = false;
      _joystickInFlight = false;
    }
  }

  Future<CommandResult> sendCommand(Map<String, dynamic> command) async {
    final type = (command['type'] as String? ?? '').toLowerCase();
    if (type == 'emergency_stop' || type == 'estop') {
      cancelPendingJoystickCommands();
      cancelPendingElbowCommands();
    }
    if (!connected) {
      return const CommandResult(
        success: false,
        accepted: false,
        executed: false,
        errorCode: 'not_connected',
        message: 'ESP32 is not connected.',
      );
    }

    sendingCommand = true;
    notifyListeners();

    try {
      await _bindWifiNetworkIfAndroid();

      final encodedBody = jsonEncode(command);
      if (type == 'stop' ||
          type == 'joystick' ||
          type == 'servo' ||
          type == 'gripper') {
        debugPrint('[Esp32Service] HTTP POST /control ($type): $encodedBody');
      }

      final response = await _client
          .post(
            Uri.parse('$baseUrl/control'),
            headers: {'Content-Type': 'application/json'},
            body: encodedBody,
          )
          .timeout(const Duration(seconds: 3));

      if (type == 'stop' ||
          type == 'joystick' ||
          type == 'servo' ||
          type == 'gripper') {
        debugPrint(
          '[Esp32Service] HTTP response ($type): status=${response.statusCode} body=${response.body}',
        );
      }

      Map<String, dynamic>? bodyJson;
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          bodyJson = decoded;
        }
      } catch (_) {
        // Non-JSON responses (e.g. plain-text 'ok' in unit mocks) are handled below.
      }

      if (response.statusCode == 200) {
        final ok = bodyJson == null ? true : (bodyJson['ok'] as bool? ?? true);
        final accepted = bodyJson?['accepted'] as bool? ?? ok;
        final executed = bodyJson?['executed'] as bool? ?? false;
        final dryRun =
            bodyJson?['dry_run'] as bool? ??
            ((bodyJson?['hardware_connected'] as bool?) == false);
        final msg =
            bodyJson?['message'] as String? ??
            (ok ? 'Command accepted by ESP32.' : 'Command rejected by ESP32.');

        errorMessage = ok ? null : msg;
        return CommandResult(
          success: ok,
          accepted: accepted,
          executed: executed,
          dryRun: dryRun,
          errorCode: ok ? null : bodyJson['error'] as String?,
          message: msg,
        );
      }

      // Structured 4xx protocol/safety rejections mean the ESP32 IS still reachable;
      // do not mark the device disconnected for dry-run, E-stop, or validation errors.
      if (response.statusCode >= 400 && response.statusCode < 500) {
        final isEstop =
            response.statusCode == 423 ||
            (bodyJson?['emergency_stop'] as bool? ?? false);
        final errCode =
            bodyJson?['error'] as String? ??
            (isEstop ? 'emergency_stop_active' : 'http_${response.statusCode}');
        final msg =
            bodyJson?['message'] as String? ??
            'ESP32 rejected command (status ${response.statusCode}).';
        final dryRun = bodyJson?['dry_run'] as bool? ?? false;
        errorMessage = msg;
        return CommandResult(
          success: false,
          accepted: bodyJson?['accepted'] as bool? ?? false,
          executed: bodyJson?['executed'] as bool? ?? false,
          dryRun: dryRun,
          errorCode: errCode,
          message: msg,
        );
      }

      connected = false;
      errorMessage =
          'ESP32 returned status ${response.statusCode}. Connection lost.';
      return CommandResult(
        success: false,
        accepted: false,
        executed: false,
        errorCode: 'http_${response.statusCode}',
        message: errorMessage!,
      );
    } on TimeoutException {
      connected = false;
      errorMessage = 'Command timed out. Check Wi-Fi and ESP32.';
      return CommandResult(
        success: false,
        errorCode: 'timeout',
        message: errorMessage!,
      );
    } on SocketException {
      connected = false;
      errorMessage = 'Could not reach ESP32. Connection lost.';
      return CommandResult(
        success: false,
        errorCode: 'socket_error',
        message: errorMessage!,
      );
    } on http.ClientException {
      connected = false;
      errorMessage = 'HTTP communication error. Connection lost.';
      return CommandResult(
        success: false,
        errorCode: 'client_error',
        message: errorMessage!,
      );
    } catch (_) {
      connected = false;
      errorMessage = 'Command failed. Check ESP32 connection.';
      return CommandResult(
        success: false,
        errorCode: 'unknown_error',
        message: errorMessage!,
      );
    } finally {
      sendingCommand = false;
      notifyListeners();
    }
  }
}
