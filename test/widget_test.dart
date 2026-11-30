import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:micro_robot/main.dart';
import 'package:micro_robot/models/servo_model.dart';
import 'package:micro_robot/providers/robot_provider.dart';
import 'package:micro_robot/screens/joystick_screen.dart';
import 'package:micro_robot/screens/presets_screen.dart';
import 'package:micro_robot/screens/servo_screen.dart';
import 'package:micro_robot/services/esp32_service.dart';
import 'package:micro_robot/widgets/custom_joystick.dart';

void main() {
  testWidgets('MicroRobotApp renders dashboard', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => RobotProvider()),
          ChangeNotifierProvider(create: (_) => Esp32Service()),
        ],
        child: const MicroRobotApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('MICRO ROBOT'), findsOneWidget);
    expect(find.text('Quick Controls'), findsOneWidget);
  });

  test(
    'RobotProvider defaults to demo mode and persists mode changes',
    () async {
      SharedPreferences.setMockInitialValues({});

      final provider1 = RobotProvider();
      await Future<void>.delayed(Duration.zero);
      expect(provider1.mode, RobotMode.demo);

      await provider1.setMode(RobotMode.manual);
      expect(provider1.mode, RobotMode.manual);

      final provider2 = RobotProvider();
      await Future<void>.delayed(Duration.zero);
      expect(provider2.mode, RobotMode.manual);

      await provider2.setMode(RobotMode.preset);
      final provider3 = RobotProvider();
      await Future<void>.delayed(Duration.zero);
      expect(provider3.mode, RobotMode.preset);
    },
  );

  test(
    'Emergency stop locks controls and persists across mode switches',
    () async {
      SharedPreferences.setMockInitialValues({});
      final robot = RobotProvider();

      expect(robot.emergencyStopped, false);
      expect(robot.canUseJoystick, true);
      expect(robot.canUseServos, true);
      expect(robot.canUsePresets, true);

      robot.activateEmergencyStop();
      expect(robot.emergencyStopped, true);
      expect(robot.canUseJoystick, false);
      expect(robot.canUseServos, false);
      expect(robot.canUsePresets, false);

      await robot.setMode(RobotMode.manual);
      expect(robot.emergencyStopped, true);
      expect(robot.canUseJoystick, false);
      expect(robot.canUseServos, false);

      await robot.setMode(RobotMode.preset);
      expect(robot.emergencyStopped, true);
      expect(robot.canUsePresets, false);

      robot.resumeControls();
      expect(robot.emergencyStopped, false);
      expect(robot.canUsePresets, true);
      expect(robot.canUseJoystick, false);
    },
  );

  testWidgets(
    'Mode restrictions are enforced on Joystick, Servo, and Presets screens',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final robot = RobotProvider();
      final esp32 = Esp32Service();

      Widget wrap(Widget child) {
        return MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: robot),
            ChangeNotifierProvider.value(value: esp32),
          ],
          child: MaterialApp(home: Scaffold(body: child)),
        );
      }

      await tester.pumpWidget(wrap(const ServoScreen()));
      expect(find.textContaining('DEMO MODE'), findsOneWidget);

      await tester.pumpWidget(wrap(const PresetsScreen()));
      expect(find.textContaining('DEMO MODE'), findsOneWidget);

      await robot.setMode(RobotMode.preset);
      await tester.pumpWidget(wrap(JoystickScreen(onExit: () {})));
      expect(find.text('PRESET MODE · JOYSTICK LOCKED'), findsOneWidget);

      await tester.pumpWidget(wrap(const ServoScreen()));
      expect(
        find.textContaining('Individual servo sliders are locked'),
        findsOneWidget,
      );
      final slider = tester.widget<Slider>(find.byType(Slider).first);
      expect(slider.onChanged, isNull);

      await robot.setMode(RobotMode.manual);
      await tester.pumpWidget(wrap(const PresetsScreen()));
      expect(
        find.textContaining('Preset controls are disabled'),
        findsOneWidget,
      );
      final applyBtn = tester.widget<OutlinedButton>(
        find.byType(OutlinedButton).first,
      );
      expect(applyBtn.onPressed, isNull);

      await tester.pumpWidget(wrap(const ServoScreen()));
      final enabledSlider = tester.widget<Slider>(find.byType(Slider).first);
      expect(enabledSlider.onChanged, isNotNull);
    },
  );

  testWidgets(
    'Dashboard reflects ESP32 connection state, mode, IP, and Emergency Stop',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      int statusCode = 200;
      final mockClient = MockClient((request) async {
        return http.Response('ok', statusCode);
      });

      final robot = RobotProvider();
      final esp32 = Esp32Service(client: mockClient);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: robot),
            ChangeNotifierProvider.value(value: esp32),
          ],
          child: MaterialApp(
            home: Scaffold(body: DashboardScreen(onNavigate: (_) {})),
          ),
        ),
      );

      expect(find.text('ESP32 Disconnected'), findsOneWidget);
      expect(find.textContaining('192.168.4.1'), findsOneWidget);
      expect(find.text('Demo Mode'), findsOneWidget);
      expect(find.text('Ready'), findsOneWidget);

      await esp32.connect();
      await tester.pump();
      expect(find.text('ESP32 Connected'), findsOneWidget);

      await robot.setMode(RobotMode.manual);
      robot.activateEmergencyStop();
      await tester.pump();
      expect(find.text('Manual Mode'), findsOneWidget);
      expect(find.text('Locked'), findsOneWidget);

      statusCode = 500;
      await esp32.connect();
      await tester.pump();
      expect(find.text('Connection Error'), findsOneWidget);
      expect(find.textContaining('status 500'), findsOneWidget);
    },
  );

  testWidgets(
    'Demo Mode never sends HTTP commands and disconnected hardware blocks commands',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      int controlCalls = 0;
      final mockClient = MockClient((request) async {
        if (request.url.path == '/status') return http.Response('ok', 200);
        if (request.url.path == '/control') controlCalls++;
        return http.Response('ok', 200);
      });

      final robot = RobotProvider();
      final esp32 = Esp32Service(client: mockClient);
      await esp32.connect();

      // Demo Mode: applying a preset or tapping gripper must not send /control
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: robot),
            ChangeNotifierProvider.value(value: esp32),
          ],
          child: const MaterialApp(home: Scaffold(body: PresetsScreen())),
        ),
      );

      await tester.tap(find.text('Apply Position').first);
      await tester.pump();
      expect(controlCalls, 0);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: robot),
            ChangeNotifierProvider.value(value: esp32),
          ],
          child: MaterialApp(
            home: Scaffold(body: JoystickScreen(onExit: () {})),
          ),
        ),
      );
      await tester.tap(find.text('CLOSE'));
      await tester.pump();
      expect(controlCalls, 0);

      // Disconnected hardware in Manual Mode prevents real commands
      esp32.disconnect();
      await robot.setMode(RobotMode.manual);
      await tester.pump();
      await tester.tap(find.text('OPEN'));
      await tester.pump();
      expect(controlCalls, 0);
      expect(find.textContaining('ESP32 not connected'), findsOneWidget);
    },
  );

  testWidgets(
    'Failed HTTP command displays error and updates connection state; Emergency Stop blocks movement',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      int controlCalls = 0;
      final mockClient = MockClient((request) async {
        if (request.url.path == '/status') return http.Response('ok', 200);
        if (request.url.path == '/control') {
          controlCalls++;
          return http.Response('error', 503);
        }
        return http.Response('ok', 200);
      });

      final robot = RobotProvider();
      final esp32 = Esp32Service(client: mockClient);
      await esp32.connect();
      await robot.setMode(RobotMode.manual);
      await robot.saveJointCalibration(
        'Gripper',
        minLimit: 60,
        maxLimit: 175,
        center: 90,
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: robot),
            ChangeNotifierProvider.value(value: esp32),
          ],
          child: MaterialApp(
            home: Scaffold(body: JoystickScreen(onExit: () {})),
          ),
        ),
      );

      // Failed HTTP command shows error and marks disconnected
      await tester.tap(find.text('CLOSE'));
      await tester.pumpAndSettle();
      expect(controlCalls, 1);
      expect(esp32.connected, false);
      expect(esp32.connectionState, Esp32ConnectionState.error);
      expect(find.textContaining('status 503'), findsOneWidget);

      // Reconnect, then activate Emergency Stop -> movement commands are blocked
      await esp32.connect();
      robot.activateEmergencyStop();
      await tester.pump();
      await tester.tap(find.text('OPEN'));
      await tester.pump();
      expect(controlCalls, 1);
    },
  );

  test(
    'Presets reject empty names, persist across restarts, and delete cleanly',
    () async {
      SharedPreferences.setMockInitialValues({});
      final robot1 = RobotProvider();
      await Future<void>.delayed(Duration.zero);

      expect(await robot1.saveCustomPreset('   '), false);
      expect(robot1.customPresets, isEmpty);

      robot1.updateAngle('Base', 250);
      robot1.updateAngle('Shoulder', -20);
      expect(robot1.angles['Base'], 180);
      expect(robot1.angles['Shoulder'], 0);

      expect(await robot1.saveCustomPreset('  Test Pose  '), true);
      expect(robot1.customPresets.length, 1);
      expect(robot1.customPresets.first.name, 'Test Pose');

      final robot2 = RobotProvider();
      await Future<void>.delayed(Duration.zero);
      expect(robot2.customPresets.length, 1);
      expect(robot2.customPresets.first.angles['Base'], 180);

      await robot2.deleteCustomPreset(robot2.customPresets.first.id);
      expect(robot2.customPresets, isEmpty);
    },
  );

  test('Esp32Service validates IPv4 addresses and persists saved IP', () async {
    SharedPreferences.setMockInitialValues({});
    final esp1 = Esp32Service();
    await Future<void>.delayed(Duration.zero);
    expect(esp1.ipAddress, Esp32Service.defaultIp);

    expect(await esp1.updateIpAddress('not-an-ip'), false);
    expect(esp1.connectionState, Esp32ConnectionState.error);

    expect(await esp1.updateIpAddress('192.168.4.55'), true);
    expect(esp1.ipAddress, '192.168.4.55');

    final esp2 = Esp32Service();
    await Future<void>.delayed(Duration.zero);
    expect(esp2.ipAddress, '192.168.4.55');
  });

  test(
    'v4 five-joint configuration, calibration persistence, and preset limit validation',
    () async {
      SharedPreferences.setMockInitialValues({});
      final robot1 = RobotProvider();
      await Future<void>.delayed(Duration.zero);

      expect(robot1.servoProfiles.length, 5);
      expect(robot1.profileFor('Base')?.motorId, 'M1');
      expect(robot1.profileFor('Base')?.servoType, 'MG996R');
      expect(robot1.profileFor('Shoulder')?.motorId, 'M2');
      expect(robot1.profileFor('Elbow')?.motorId, 'M3');
      expect(robot1.profileFor('Wrist')?.motorId, 'M4');
      expect(robot1.profileFor('Wrist')?.servoType, 'MG90S');
      expect(robot1.profileFor('Gripper')?.motorId, 'M5');
      expect(robot1.isFullyCalibrated, false);
      expect(robot1.canSendHardwareCommands, false);

      // Invalid calibration range rejected
      expect(
        await robot1.saveJointCalibration(
          'Base',
          minLimit: 120,
          maxLimit: 80,
          center: 90,
        ),
        false,
      );

      // Calibrate all 5 joints
      for (final key in ['Base', 'Shoulder', 'Elbow', 'Wrist', 'Gripper']) {
        expect(
          await robot1.saveJointCalibration(
            key,
            minLimit: 30,
            maxLimit: 150,
            center: 90,
          ),
          true,
        );
      }
      expect(robot1.isFullyCalibrated, true);

      // Pick preset has Elbow=60, Wrist=100, Gripper=30 (within 30..150)
      final pick = robot1.builtInPresets.firstWhere((p) => p.id == 'pick');
      expect(robot1.isPresetWithinLimits(pick), true);

      // Out-of-limits preset is rejected by isPresetWithinLimits
      const outOfRange = RobotPreset(
        id: 'bad',
        name: 'Out of Range',
        angles: {
          'Base': 10,
          'Shoulder': 90,
          'Elbow': 90,
          'Wrist': 90,
          'Gripper': 90,
        },
      );
      expect(robot1.isPresetWithinLimits(outOfRange), false);

      // Calibration persists across provider restart
      final robot2 = RobotProvider();
      await Future<void>.delayed(Duration.zero);
      expect(robot2.isFullyCalibrated, true);
      expect(robot2.profileFor('Base')?.minLimit, 30);
      expect(robot2.profileFor('Base')?.maxLimit, 150);
    },
  );

  testWidgets(
    'Calibration blocks uncalibrated hardware commands; Gripper OPEN/CLOSE/STOP and Joystick X/Y mapping work',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final sentPayloads = <Map<String, dynamic>>[];
      final mockClient = MockClient((request) async {
        if (request.url.path == '/status') return http.Response('ok', 200);
        if (request.url.path == '/control') {
          sentPayloads.add(
            Map<String, dynamic>.from(jsonDecode(request.body) as Map),
          );
        }
        return http.Response('ok', 200);
      });

      final robot = RobotProvider();
      final esp32 = Esp32Service(client: mockClient);
      await esp32.connect();
      await robot.setMode(RobotMode.manual);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: robot),
            ChangeNotifierProvider.value(value: esp32),
          ],
          child: MaterialApp(
            home: Scaffold(body: JoystickScreen(onExit: () {})),
          ),
        ),
      );

      // Uncalibrated gripper command must be blocked
      await tester.tap(find.text('CLOSE'));
      await tester.pump();
      expect(sentPayloads, isEmpty);
      expect(find.textContaining('Calibration required'), findsOneWidget);

      // Calibrate all joints, then test Gripper OPEN / CLOSE / STOP
      for (final key in ['Base', 'Shoulder', 'Elbow', 'Wrist', 'Gripper']) {
        await robot.saveJointCalibration(
          key,
          minLimit: 20,
          maxLimit: 175,
          center: 90,
        );
      }
      await tester.pump();

      await tester.tap(find.text('OPEN'));
      await tester.pump();
      expect(sentPayloads.last['type'], 'gripper');
      expect(sentPayloads.last['action'], 'OPEN');

      await tester.tap(find.text('STOP'));
      await tester.pump();
      expect(sentPayloads.last['type'], 'gripper');
      expect(sentPayloads.last['action'], 'STOP');

      // Drag joystick and release -> sends base/shoulder mapping and neutral 0,0 on release
      final joystickFinder = find.byType(CustomJoystick);
      await tester.drag(joystickFinder, const Offset(40, -30));
      await tester.pump();
      expect(
        sentPayloads.any(
          (p) =>
              p['type'] == 'joystick' &&
              p.containsKey('base') &&
              p.containsKey('shoulder'),
        ),
        true,
      );
      expect(sentPayloads.last['type'], 'joystick');
      expect(sentPayloads.last['x'], 0.0);
      expect(sentPayloads.last['y'], 0.0);
    },
  );
}
