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
  testWidgets('MicroRobotApp renders 3DOF dashboard', (
    WidgetTester tester,
  ) async {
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
    expect(find.text('SMART ROBOTIC ARM · 3DOF'), findsOneWidget);
    expect(find.text('Not calibrated (0/4)'), findsOneWidget);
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
    'Mode restrictions are enforced on Joystick, Actuator, and Presets screens',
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
      expect(find.text('PRESET MODE · CONTROLS LOCKED'), findsOneWidget);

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
    'Dashboard reflects ESP32 connection state, mode, IP, calibration 0/4, and Emergency Stop',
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
      expect(find.text('Ready'), findsOneWidget); // Emergency Stop Ready
      expect(find.text('Not Ready'), findsOneWidget); // Robot Status Not Ready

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
      await tester.tap(find.byKey(const ValueKey('gripper_toggle_button')));
      await tester.pump();
      expect(controlCalls, 0);

      esp32.disconnect();
      await robot.setMode(RobotMode.manual);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('gripper_toggle_button')));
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
        minLimit: 30,
        maxLimit: 150,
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

      await tester.tap(find.byKey(const ValueKey('gripper_toggle_button')));
      await tester.pumpAndSettle();
      expect(controlCalls, 1);
      expect(esp32.connected, false);
      expect(esp32.connectionState, Esp32ConnectionState.error);
      expect(find.textContaining('status 503'), findsOneWidget);

      await esp32.connect();
      robot.activateEmergencyStop();
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('gripper_toggle_button')));
      await tester.pump();
      expect(controlCalls, 1);
    },
  );

  test(
    'Presets reject empty names, drop obsolete Wrist keys, persist across restarts, and delete cleanly',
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
      expect(robot1.customPresets.first.angles.containsKey('Wrist'), false);

      // Obsolete stored preset with Wrist must drop Wrist cleanly without transferring
      final migrated = RobotPreset.fromJson({
        'id': 'old',
        'name': 'Legacy',
        'angles': {
          'Base': 90,
          'Shoulder': 80,
          'Elbow': 70,
          'Wrist': 120,
          'Gripper': 60,
        },
      });
      expect(migrated.angles.containsKey('Wrist'), false);
      expect(migrated.angles.length, 4);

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
    '3DOF four-actuator configuration (J1-J3, G1), calibration persistence 0/4, and preset validation',
    () async {
      SharedPreferences.setMockInitialValues({});
      final robot1 = RobotProvider();
      await Future<void>.delayed(Duration.zero);

      expect(robot1.servoProfiles.length, 4);
      expect(robot1.totalActuators, 4);
      expect(robot1.profileFor('Base')?.motorId, 'J1');
      expect(robot1.profileFor('Base')?.servoType, 'MG996R');
      expect(robot1.profileFor('Shoulder')?.motorId, 'J2');
      expect(robot1.profileFor('Shoulder')?.servoType, 'MG996R');
      expect(robot1.profileFor('Elbow')?.motorId, 'J3');
      expect(robot1.profileFor('Elbow')?.servoType, 'MG996R');
      expect(robot1.profileFor('Gripper')?.motorId, 'G1');
      expect(robot1.profileFor('Gripper')?.servoType, 'MG90S');
      expect(robot1.profileFor('Wrist'), isNull);
      expect(robot1.calibratedJointCount, 0);
      expect(robot1.isFullyCalibrated, false);
      expect(robot1.canSendHardwareCommands, false);

      expect(
        await robot1.saveJointCalibration(
          'Base',
          minLimit: 120,
          maxLimit: 80,
          center: 90,
        ),
        false,
      );

      for (final key in ['Base', 'Shoulder', 'Elbow', 'Gripper']) {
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
      expect(robot1.calibratedJointCount, 4);
      expect(robot1.isFullyCalibrated, true);

      final pick = robot1.builtInPresets.firstWhere((p) => p.id == 'pick');
      expect(robot1.isPresetWithinLimits(pick), true);

      const outOfRange = RobotPreset(
        id: 'bad',
        name: 'Out of Range',
        angles: {'Base': 10, 'Shoulder': 90, 'Elbow': 90, 'Gripper': 90},
      );
      expect(robot1.isPresetWithinLimits(outOfRange), false);

      final robot2 = RobotProvider();
      await Future<void>.delayed(Duration.zero);
      expect(robot2.isFullyCalibrated, true);
      expect(robot2.profileFor('Base')?.minLimit, 30);
      expect(robot2.profileFor('Base')?.maxLimit, 150);
    },
  );

  testWidgets(
    '3DOF Control screen maps J1/J2 joystick, vertical J3 Elbow, G1 Gripper, removes Wrist, and enforces safety',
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

      expect(find.text('J1 BASE (X) · J2 SHOULDER (Y)'), findsOneWidget);
      expect(find.text('ELBOW · J3'), findsOneWidget);
      expect(find.text('GRIPPER · G1 (MG90S)'), findsOneWidget);
      expect(find.textContaining('WRIST'), findsNothing);
      expect(find.byType(CustomJoystick), findsOneWidget);

      // Demo Mode: no HTTP commands sent, gripper visual state transitions OPEN -> CLOSED
      final gripperToggle = find.byKey(const ValueKey('gripper_toggle_button'));
      expect(find.text('OPEN'), findsOneWidget);
      expect(find.text('TAP TO CLOSE'), findsOneWidget);
      await tester.tap(gripperToggle);
      await tester.pumpAndSettle();
      expect(find.text('CLOSED'), findsOneWidget);
      expect(find.text('TAP TO OPEN'), findsOneWidget);
      expect(sentPayloads, isEmpty);

      // Manual Mode without calibration: blocks hardware commands
      await robot.setMode(RobotMode.manual);
      await tester.pump();
      await tester.tap(gripperToggle);
      await tester.pump();
      expect(sentPayloads, isEmpty);
      expect(find.textContaining('Calibration required'), findsOneWidget);

      // Calibrate all 4 actuators
      for (final key in ['Base', 'Shoulder', 'Elbow', 'Gripper']) {
        await robot.saveJointCalibration(
          key,
          minLimit: 20,
          maxLimit: 170,
          center: 90,
        );
      }
      await tester.pump();

      // Gripper CLOSE -> OPEN toggle sends G1 OPEN then G1 CLOSE
      await tester.tap(gripperToggle);
      await tester.pumpAndSettle();
      expect(sentPayloads.last['type'], 'gripper');
      expect(sentPayloads.last['actuator'], 'G1');
      expect(sentPayloads.last['action'], 'OPEN');
      expect(find.text('OPEN'), findsOneWidget);

      await tester.tap(gripperToggle);
      await tester.pumpAndSettle();
      expect(sentPayloads.last['action'], 'CLOSE');
      expect(find.text('CLOSED'), findsOneWidget);

      // Diagonal joystick movement (J1 Base & J2 Shoulder) + neutral on release
      final joystickFinder = find.byKey(const ValueKey('joystick_primary'));
      final g = await tester.startGesture(
        tester.getCenter(joystickFinder) + const Offset(40, -30),
      );
      await tester.pump();
      expect(
        sentPayloads.any(
          (p) =>
              p['type'] == 'joystick' &&
              (p['base'] as num) != 0 &&
              (p['shoulder'] as num) != 0,
        ),
        true,
      );
      await g.moveBy(const Offset(5, -5));
      await g.up();
      await tester.pump();
      expect(sentPayloads.last['type'], 'joystick');
      expect(sentPayloads.last['x'], 0.0);
      expect(sentPayloads.last['y'], 0.0);

      // Elbow EXTEND & BEND arrow buttons (J3): press, hold, release, and respect calibrated limits
      final extendBtn = find.byKey(const ValueKey('elbow_extend_button'));
      final bendBtn = find.byKey(const ValueKey('elbow_bend_button'));
      expect(extendBtn, findsOneWidget);
      expect(bendBtn, findsOneWidget);

      final extendGesture = await tester.startGesture(
        tester.getCenter(extendBtn),
      );
      await tester.pump(const Duration(milliseconds: 260));
      await extendGesture.up();
      await tester.pump();
      final afterExtendCount = sentPayloads.length;
      expect(sentPayloads.last['type'], 'servo');
      expect(sentPayloads.last['motor'], 'J3');
      expect(sentPayloads.last['servo'], 'Elbow');
      expect((sentPayloads.last['angle'] as num) > 90, true);

      // After release, no further elbow commands are sent
      await tester.pump(const Duration(milliseconds: 300));
      expect(sentPayloads.length, afterExtendCount);

      final bendGesture = await tester.startGesture(tester.getCenter(bendBtn));
      await tester.pump(const Duration(milliseconds: 260));
      await bendGesture.up();
      await tester.pump();
      expect(sentPayloads.last['motor'], 'J3');
      expect(
        (robot.angles['Elbow']!) >= 20 && (robot.angles['Elbow']!) <= 170,
        true,
      );

      // Emergency Stop locks joystick and stops elbow/gripper controls
      robot.activateEmergencyStop();
      await tester.pump();
      expect(tester.widget<CustomJoystick>(joystickFinder).enabled, false);
      final beforeStoppedTaps = sentPayloads.length;
      await tester.tap(extendBtn);
      await tester.tap(gripperToggle);
      await tester.pump();
      expect(sentPayloads.length, beforeStoppedTaps);
    },
  );

  testWidgets(
    'Gripper toggle prevents rapid repeated toggles while HTTP command is in flight',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      int controlCalls = 0;
      final mockClient = MockClient((request) async {
        if (request.url.path == '/status') return http.Response('ok', 200);
        if (request.url.path == '/control') {
          controlCalls++;
          await Future<void>.delayed(const Duration(milliseconds: 150));
          return http.Response('ok', 200);
        }
        return http.Response('ok', 200);
      });

      final robot = RobotProvider();
      final esp32 = Esp32Service(client: mockClient);
      await esp32.connect();
      await robot.setMode(RobotMode.manual);
      await robot.saveJointCalibration(
        'Gripper',
        minLimit: 20,
        maxLimit: 170,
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

      final gripperToggle = find.byKey(const ValueKey('gripper_toggle_button'));
      await tester.tap(gripperToggle);
      await tester.pump(const Duration(milliseconds: 20));
      await tester.tap(gripperToggle);
      await tester.pump(const Duration(milliseconds: 20));
      await tester.tap(gripperToggle);
      await tester.pumpAndSettle();

      expect(controlCalls, 1);
    },
  );

  testWidgets(
    '5-tab navigation (Home, Control, Diagnostics, Settings, Presets) and 4-actuator Diagnostics work without Wrist',
    (WidgetTester tester) async {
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

      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Control'), findsOneWidget);
      expect(find.text('Diagnostics'), findsNWidgets(2));
      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Presets'), findsNWidgets(2));
      expect(find.text('Servos'), findsNothing);
      expect(find.text('Not Ready'), findsOneWidget);

      await tester.tap(find.byType(NavigationDestination).at(2));
      await tester.pumpAndSettle();

      expect(find.text('START AUTOMATIC CHECK'), findsOneWidget);
      await tester.tap(find.text('START AUTOMATIC CHECK'));
      await tester.pump();

      expect(find.textContaining('Diagnostic Summary'), findsOneWidget);
      expect(find.text('NOT TESTED'), findsOneWidget);
      expect(find.text('0/4 actuators verified'), findsOneWidget);
      expect(find.text('J1 · BASE (MG996R)'), findsOneWidget);
      expect(find.text('J2 · SHOULDER (MG996R)'), findsOneWidget);
      expect(find.text('J3 · ELBOW (MG996R)'), findsOneWidget);
      expect(find.text('G1 · GRIPPER (MG90S)'), findsOneWidget);
      expect(find.textContaining('Wrist'), findsNothing);
    },
  );
}
