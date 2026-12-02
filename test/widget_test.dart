import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:micro_robot/main.dart';
import 'package:micro_robot/models/present_model.dart';
import 'package:micro_robot/models/servo_model.dart';
import 'package:micro_robot/providers/robot_provider.dart';
import 'package:micro_robot/screens/joystick_screen.dart';
import 'package:micro_robot/screens/presets_screen.dart';
import 'package:micro_robot/screens/servo_screen.dart';
import 'package:micro_robot/screens/settings_screen.dart';
import 'package:micro_robot/screens/startup_self_test_screen.dart';
import 'package:micro_robot/services/esp32_service.dart';
import 'package:micro_robot/services/present_service.dart';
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
          ChangeNotifierProvider(create: (_) => PresentService()),
        ],
        child: const MicroRobotApp(showIntro: false),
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
      final present = PresentService();

      Widget wrap(Widget child) {
        return MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: robot),
            ChangeNotifierProvider.value(value: esp32),
            ChangeNotifierProvider.value(value: present),
          ],
          child: MaterialApp(home: Scaffold(body: child)),
        );
      }

      await tester.pumpWidget(wrap(const ServoScreen()));
      expect(find.textContaining('DEMO MODE'), findsOneWidget);

      await tester.pumpWidget(wrap(const PresetsScreen()));
      expect(find.textContaining('Demo Mode'), findsOneWidget);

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
      await present.savePresent(
        name: 'Test Manual',
        recordingMode: 'manual',
        commands: const [
          PresentCommand(
            offsetMs: 0,
            payload: {
              'type': 'gripper',
              'actuator': 'G1',
              'action': 'CLOSE',
              'open': false,
            },
          ),
        ],
      );
      await tester.pumpWidget(wrap(const PresetsScreen()));
      expect(find.text('SAVED PRESENTS'), findsOneWidget);
      expect(robot.canUsePresets, isFalse);
      expect(
        present.validateExecution(
          present: present.presents.first,
          robot: robot,
          esp32: esp32,
          repeatMode: PresentRepeatMode.playOnce,
          repeatCount: 1,
        ),
        isNotNull,
      );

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
        if (statusCode == 200) {
          return http.Response(
            '{"device":"Micro Robot ESP32","status":"online","wifi":"connected","ip":"192.168.4.1","mode":"manual","servo_count":4,"hardware_connected":false}',
            200,
          );
        }
        return http.Response('error', statusCode);
      });

      final robot = RobotProvider();
      final esp32 = Esp32Service(client: mockClient);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: robot),
            ChangeNotifierProvider.value(value: esp32),
            ChangeNotifierProvider(create: (_) => PresentService()),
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
        if (request.url.path == '/status') {
          return http.Response(
            '{"device":"Micro Robot ESP32","status":"online","wifi":"connected","ip":"192.168.4.1","mode":"manual","servo_count":4,"hardware_connected":false}',
            200,
          );
        }
        if (request.url.path == '/control') controlCalls++;
        return http.Response('ok', 200);
      });

      final robot = RobotProvider();
      final esp32 = Esp32Service(client: mockClient);
      final present = PresentService();
      await present.savePresent(
        name: 'Demo Routine',
        recordingMode: 'demo',
        commands: const [
          PresentCommand(
            offsetMs: 0,
            payload: {
              'type': 'gripper',
              'actuator': 'G1',
              'action': 'CLOSE',
              'open': false,
            },
          ),
        ],
      );
      await esp32.connect();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: robot),
            ChangeNotifierProvider.value(value: esp32),
            ChangeNotifierProvider.value(value: present),
          ],
          child: const MaterialApp(home: Scaffold(body: PresetsScreen())),
        ),
      );

      await tester.tap(find.widgetWithText(ElevatedButton, 'PLAY').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('start_present_button')));
      await tester.pumpAndSettle();
      expect(controlCalls, 0);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: robot),
            ChangeNotifierProvider.value(value: esp32),
            ChangeNotifierProvider.value(value: present),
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
      expect(find.textContaining('Connect ESP32'), findsOneWidget);
    },
  );

  testWidgets(
    'Failed HTTP command displays error and updates connection state; Emergency Stop blocks movement',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      int controlCalls = 0;
      final mockClient = MockClient((request) async {
        if (request.url.path == '/status') {
          return http.Response(
            '{"device":"Micro Robot ESP32","status":"online","wifi":"connected","ip":"192.168.4.1","mode":"manual","servo_count":4,"hardware_connected":false}',
            200,
          );
        }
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
            ChangeNotifierProvider(create: (_) => PresentService()),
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
      // Failed command must retain previous confirmed OPEN state
      expect(robot.gripperIntent, GripperIntent.open);
      expect(find.text('OPEN'), findsOneWidget);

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
      expect(robot1.angles['Base'], 145);
      expect(robot1.angles['Shoulder'], 55);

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
      expect(robot2.customPresets.first.angles['Base'], 145);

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
      expect(robot1.profileFor('Base')?.servoType, 'SG90');
      expect(RobotJoint.base.defaultGpio, 13);
      expect(robot1.profileFor('Shoulder')?.motorId, 'J2');
      expect(robot1.profileFor('Shoulder')?.servoType, 'SG90');
      expect(RobotJoint.shoulder.defaultGpio, 14);
      expect(robot1.profileFor('Elbow')?.motorId, 'J3');
      expect(robot1.profileFor('Elbow')?.servoType, 'SG90');
      expect(RobotJoint.elbow.defaultGpio, 25);
      expect(robot1.profileFor('Gripper')?.motorId, 'G1');
      expect(robot1.profileFor('Gripper')?.servoType, 'SG90');
      expect(RobotJoint.gripper.defaultGpio, 26);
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
        if (request.url.path == '/status') {
          return http.Response(
            '{"device":"Micro Robot ESP32","status":"online","wifi":"connected","ip":"192.168.4.1","mode":"manual","servo_count":4,"hardware_connected":false}',
            200,
          );
        }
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
            ChangeNotifierProvider(create: (_) => PresentService()),
          ],
          child: MaterialApp(
            home: Scaffold(body: JoystickScreen(onExit: () {})),
          ),
        ),
      );

      expect(find.text('J1 BASE (X) · J2 SHOULDER (Y)'), findsOneWidget);
      expect(find.text('ELBOW · J3'), findsOneWidget);
      expect(find.text('GRIPPER · G1 (SG90)'), findsOneWidget);
      expect(find.textContaining('WRIST'), findsNothing);
      expect(find.byType(CustomJoystick), findsOneWidget);

      // Demo Mode: no HTTP commands sent, gripper visual state transitions OPEN -> CLOSED -> OPEN
      final gripperToggle = find.byKey(const ValueKey('gripper_toggle_button'));
      expect(find.byKey(const ValueKey('gripper_visual_open')), findsOneWidget);
      expect(find.text('OPEN'), findsOneWidget);
      expect(find.text('TAP TO CLOSE'), findsOneWidget);
      await tester.tap(gripperToggle);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('gripper_visual_closed')),
        findsOneWidget,
      );
      expect(find.text('CLOSED'), findsOneWidget);
      expect(find.text('TAP TO OPEN'), findsOneWidget);

      await tester.tap(gripperToggle);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('gripper_visual_open')), findsOneWidget);
      expect(sentPayloads, isEmpty);

      // Manual Mode works at 0/4 calibration when ESP32 is connected and E-Stop is inactive
      await robot.setMode(RobotMode.manual);
      await tester.pump();
      await tester.tap(gripperToggle);
      await tester.pumpAndSettle();
      expect(sentPayloads.length, 1);
      expect(sentPayloads.first['type'], 'gripper');
      sentPayloads.clear();

      // Configure custom limits for all 4 actuators
      final extendBtn = find.byKey(const ValueKey('elbow_extend_button'));
      final bendBtn = find.byKey(const ValueKey('elbow_bend_button'));
      for (final key in ['Base', 'Shoulder', 'Elbow', 'Gripper']) {
        await robot.saveJointCalibration(
          key,
          minLimit: 20,
          maxLimit: 170,
          center: 90,
        );
      }
      await tester.pump();

      // Gripper CLOSE -> OPEN -> CLOSE toggle sends G1 OPEN then G1 CLOSE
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
      expect(sentPayloads.last['type'], 'stop');
      expect(sentPayloads.last['motors'], ['J1', 'J2']);

      // Elbow EXTEND & BEND arrow buttons (J3): press, hold, release, cancel, and calibrated limits
      expect(extendBtn, findsOneWidget);
      expect(bendBtn, findsOneWidget);

      final extendGesture = await tester.startGesture(
        tester.getCenter(extendBtn),
      );
      await tester.pump(const Duration(milliseconds: 260));
      expect(
        sentPayloads.any(
          (p) =>
              p['type'] == 'servo' &&
              p['motor'] == 'J3' &&
              p['servo'] == 'Elbow' &&
              (p['angle'] as num) > 90,
        ),
        true,
      );
      await extendGesture.up();
      await tester.pump();
      final afterExtendCount = sentPayloads.length;
      expect(sentPayloads.last['type'], 'stop');
      expect(sentPayloads.last['motor'], 'J3');

      // After release, no further elbow commands are sent
      await tester.pump(const Duration(milliseconds: 300));
      expect(sentPayloads.length, afterExtendCount);

      // Pointer cancellation also stops movement updates and sends stop for J3
      final bendGesture = await tester.startGesture(tester.getCenter(bendBtn));
      await tester.pump(const Duration(milliseconds: 260));
      await bendGesture.cancel();
      await tester.pump();
      expect(sentPayloads.last['type'], 'stop');
      expect(sentPayloads.last['motor'], 'J3');
      final afterCancelCount = sentPayloads.length;
      await tester.pump(const Duration(milliseconds: 300));
      expect(sentPayloads.length, afterCancelCount);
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
        if (request.url.path == '/status') {
          return http.Response(
            '{"device":"Micro Robot ESP32","status":"online","wifi":"connected","ip":"192.168.4.1","mode":"manual","servo_count":4,"hardware_connected":false}',
            200,
          );
        }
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
            ChangeNotifierProvider(create: (_) => PresentService()),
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
    '4-tab navigation (Home, Control, Settings, Presets) and Home START ENGINE checks work safely',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      int controlCalls = 0;
      final mockClient = MockClient((request) async {
        if (request.url.path == '/status') {
          return http.Response(
            '{"device":"Micro Robot ESP32","status":"online","wifi":"connected","ip":"192.168.4.1","mode":"manual","servo_count":4,"hardware_connected":false}',
            200,
          );
        }
        if (request.url.path == '/control') controlCalls++;
        return http.Response('ok', 200);
      });

      final robot = RobotProvider();
      final esp32 = Esp32Service(client: mockClient);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: robot),
            ChangeNotifierProvider.value(value: esp32),
            ChangeNotifierProvider(create: (_) => PresentService()),
          ],
          child: const MicroRobotApp(showIntro: false),
        ),
      );
      await tester.pumpAndSettle();

      // Verify 4 navigation destinations (no Diagnostics or Servos tab)
      expect(find.byType(NavigationDestination), findsNWidgets(4));
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Control'), findsNWidgets(2)); // Nav + QuickCard
      expect(find.text('Settings'), findsNWidgets(2)); // Nav + QuickCard
      expect(find.text('Presets'), findsNWidgets(2)); // Nav + QuickCard
      expect(find.text('Diagnostics'), findsNothing);
      expect(find.text('Servos'), findsNothing);
      expect(find.text('START ROBOT'), findsOneWidget);
      expect(find.text('SYSTEM CHECK & INITIALIZATION'), findsOneWidget);

      // 1. Tap START ROBOT with output_enabled=false -> opens MICRO ROBOT INITIALIZATION and rejects self_test without sending /control
      final startBtn = find.byKey(const ValueKey('start_robot_button'));
      await tester.ensureVisible(startBtn);
      await tester.tap(startBtn);
      await tester.pumpAndSettle();
      expect(find.text('MICRO ROBOT INITIALIZATION'), findsOneWidget);
      expect(
        find.text('Self-test rejected: Servo output is disabled on ESP32.'),
        findsOneWidget,
      );
      expect(controlCalls, 0);
      await tester.tap(find.byKey(const ValueKey('startup_close_button')));
      await tester.pumpAndSettle();

      // 2. Emergency Stop active -> START ROBOT blocks initialization without sending /control
      robot.activateEmergencyStop();
      await tester.pump();
      await tester.ensureVisible(startBtn);
      await tester.tap(startBtn);
      await tester.pumpAndSettle();
      expect(find.text('MICRO ROBOT INITIALIZATION'), findsOneWidget);
      expect(find.textContaining('Emergency Stop is active'), findsOneWidget);
      expect(controlCalls, 0);
      await tester.tap(find.byKey(const ValueKey('startup_close_button')));
      await tester.pumpAndSettle();
      robot.resumeControls();
    },
  );

  testWidgets(
    'PRESENT button toggles recording, hides timeline/counters, records Demo commands without HTTP, saves, persists, renames, and deletes',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      int controlCalls = 0;
      final mockClient = MockClient((request) async {
        if (request.url.path == '/status') {
          return http.Response(
            '{"device":"Micro Robot ESP32","status":"online","wifi":"connected","ip":"192.168.4.1","mode":"manual","servo_count":4,"hardware_connected":false}',
            200,
          );
        }
        if (request.url.path == '/control') controlCalls++;
        return http.Response('ok', 200);
      });

      final robot = RobotProvider();
      final esp32 = Esp32Service(client: mockClient);
      final present = PresentService();
      await esp32.connect();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: robot),
            ChangeNotifierProvider.value(value: esp32),
            ChangeNotifierProvider.value(value: present),
          ],
          child: MaterialApp(
            home: Scaffold(body: JoystickScreen(onExit: () {})),
          ),
        ),
      );

      // Old SAVE button removed; PRESENT toggle shown
      expect(find.byKey(const ValueKey('control_save_button')), findsNothing);
      expect(
        find.byKey(const ValueKey('present_toggle_button')),
        findsOneWidget,
      );
      expect(find.text('PRESENT'), findsOneWidget);

      // Start PRESENT recording
      await tester.tap(find.byKey(const ValueKey('present_toggle_button')));
      await tester.pump();
      expect(present.isRecording, isTrue);
      expect(find.text('STOP PRESENT'), findsOneWidget);
      expect(find.text('REC'), findsOneWidget);

      // Perform joystick, elbow, and gripper open/close commands in Demo Mode
      final joystickFinder = find.byKey(const ValueKey('joystick_primary'));
      final g = await tester.startGesture(
        tester.getCenter(joystickFinder) + const Offset(30, -20),
      );
      await tester.pump(const Duration(milliseconds: 25));
      await g.up();
      await tester.pump(const Duration(milliseconds: 25));

      await tester.tap(find.byKey(const ValueKey('elbow_extend_button')));
      await tester.pump(const Duration(milliseconds: 25));
      await tester.tap(find.byKey(const ValueKey('gripper_toggle_button')));
      await tester.pump(const Duration(milliseconds: 25));
      await tester.tap(find.byKey(const ValueKey('gripper_toggle_button')));
      await tester.pumpAndSettle();

      // Demo Mode never sends HTTP /control commands
      expect(controlCalls, 0);
      expect(present.recordedCount, greaterThanOrEqualTo(4));

      // Stop PRESENT recording -> opens SAVE PRESENT dialog
      await tester.tap(find.byKey(const ValueKey('present_toggle_button')));
      await tester.pumpAndSettle();
      expect(present.isRecording, isFalse);
      expect(find.text('SAVE PRESENT'), findsOneWidget);

      // Empty name rejected
      await tester.tap(
        find.byKey(const ValueKey('confirm_save_present_button')),
      );
      await tester.pump();
      expect(find.text('Enter a present name'), findsOneWidget);
      expect(present.presents, isEmpty);

      // Save valid PRESENT
      await tester.enterText(
        find.byKey(const ValueKey('save_present_name_field')),
        'Pick Cycle',
      );
      await tester.tap(
        find.byKey(const ValueKey('confirm_save_present_button')),
      );
      await tester.pumpAndSettle();

      expect(find.text('Pick Cycle saved to Saved Presents'), findsOneWidget);
      expect(present.presents.length, 1);
      final saved = present.presents.first;
      expect(saved.name, 'Pick Cycle');
      expect(saved.recordingMode, 'demo');
      expect(
        saved.commands.any((c) => c.payload['type'] == 'joystick'),
        isTrue,
      );
      expect(saved.commands.any((c) => c.payload['motor'] == 'J3'), isTrue);
      expect(
        saved.commands.where((c) => c.payload['type'] == 'gripper').length,
        2,
      );

      // Test canceling SAVE PRESENT discards recording
      ScaffoldMessenger.of(
        tester.element(find.byType(JoystickScreen)),
      ).clearSnackBars();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('present_toggle_button')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('gripper_toggle_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('present_toggle_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('CANCEL'));
      await tester.pumpAndSettle();
      expect(present.presents.length, 1);

      // Appears on SAVED PRESENTS screen, does NOT auto-execute
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: robot),
            ChangeNotifierProvider.value(value: esp32),
            ChangeNotifierProvider.value(value: present),
          ],
          child: const MaterialApp(home: Scaffold(body: PresetsScreen())),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('SAVED PRESENTS'), findsOneWidget);
      expect(find.text('Pick Cycle'), findsOneWidget);
      expect(find.text('DEMO'), findsOneWidget);
      expect(present.isExecuting, isFalse);

      // Persists after simulated restart
      final restartedPresent = PresentService();
      await tester.pump();
      expect(restartedPresent.presents.length, 1);
      expect(restartedPresent.presents.first.name, 'Pick Cycle');

      // Rename PRESENT
      await tester.tap(find.widgetWithText(OutlinedButton, 'RENAME').first);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('rename_present_field')),
        'Renamed Cycle',
      );
      await tester.tap(find.text('SAVE'));
      await tester.pumpAndSettle();
      expect(find.text('Renamed Cycle'), findsOneWidget);

      // Delete PRESENT
      await tester.tap(find.byIcon(Icons.delete_outline).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('DELETE'));
      await tester.pumpAndSettle();
      expect(present.presents, isEmpty);
    },
  );

  testWidgets(
    'Manual PRESENT records only HTTP 200 commands, ignores failed HTTP commands, and blocks Demo PRESENT on physical hardware',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      bool failNext = false;
      final sentPayloads = <Map<String, dynamic>>[];
      final mockClient = MockClient((request) async {
        if (request.url.path == '/status') {
          return http.Response(
            '{"device":"Micro Robot ESP32","status":"online","wifi":"connected","ip":"192.168.4.1","mode":"manual","servo_count":4,"hardware_connected":false}',
            200,
          );
        }
        if (request.url.path == '/control') {
          if (failNext) {
            return http.Response('fail', 503);
          }
          sentPayloads.add(jsonDecode(request.body) as Map<String, dynamic>);
          return http.Response('ok', 200);
        }
        return http.Response('ok', 200);
      });

      final robot = RobotProvider();
      final esp32 = Esp32Service(client: mockClient);
      final present = PresentService();
      await esp32.connect();
      await robot.setMode(RobotMode.manual);
      for (final joint in ['Base', 'Shoulder', 'Elbow', 'Gripper']) {
        await robot.saveJointCalibration(
          joint,
          minLimit: 0,
          maxLimit: 180,
          center: 90,
        );
      }

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: robot),
            ChangeNotifierProvider.value(value: esp32),
            ChangeNotifierProvider.value(value: present),
          ],
          child: MaterialApp(
            home: Scaffold(body: JoystickScreen(onExit: () {})),
          ),
        ),
      );

      // Start recording in Manual Mode
      await tester.tap(find.byKey(const ValueKey('present_toggle_button')));
      await tester.pump();

      // 1st command succeeds (HTTP 200) -> recorded
      await tester.tap(find.byKey(const ValueKey('elbow_extend_button')));
      await tester.pumpAndSettle();
      expect(present.recordedCount, 1);

      // 2nd command fails (HTTP 503) -> NOT recorded
      failNext = true;
      await tester.tap(find.byKey(const ValueKey('gripper_toggle_button')));
      await tester.pumpAndSettle();
      expect(present.recordedCount, 1);

      // 3rd command succeeds (HTTP 200) after reconnect -> recorded
      failNext = false;
      await esp32.connect();
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('gripper_toggle_button')));
      await tester.pumpAndSettle();
      expect(present.recordedCount, 2);

      // Stop and save Manual PRESENT
      ScaffoldMessenger.of(
        tester.element(find.byType(JoystickScreen)),
      ).clearSnackBars();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('present_toggle_button')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('save_present_name_field')),
        'Manual Run',
      );
      await tester.tap(
        find.byKey(const ValueKey('confirm_save_present_button')),
      );
      await tester.pumpAndSettle();

      // Demo PRESENT cannot execute on physical hardware (Preset Mode)
      await present.savePresent(
        name: 'Demo Only',
        recordingMode: 'demo',
        commands: const [
          PresentCommand(
            offsetMs: 0,
            payload: {
              'type': 'gripper',
              'actuator': 'G1',
              'action': 'CLOSE',
              'open': false,
            },
          ),
        ],
      );
      await robot.setMode(RobotMode.preset);

      final demoPresent = present.presents.firstWhere(
        (p) => p.name == 'Demo Only',
      );
      final demoValidation = present.validateExecution(
        present: demoPresent,
        robot: robot,
        esp32: esp32,
        repeatMode: PresentRepeatMode.playOnce,
        repeatCount: 1,
      );
      expect(demoValidation, isNotNull);

      final demoStarted = await present.startExecution(
        present: demoPresent,
        robot: robot,
        esp32: esp32,
        repeatMode: PresentRepeatMode.playOnce,
      );
      expect(demoStarted, isFalse);

      // Manual PRESENT executes in Preset Mode with default PLAY ONCE and REPEAT N TIMES
      sentPayloads.clear();
      final manualPresent = present.presents.firstWhere(
        (p) => p.name == 'Manual Run',
      );
      final okRepeat = await tester.runAsync(
        () => present.startExecution(
          present: manualPresent,
          robot: robot,
          esp32: esp32,
          repeatMode: PresentRepeatMode.repeatN,
          repeatCount: 2,
        ),
      );
      expect(okRepeat, isTrue);
      expect(sentPayloads.length, 4); // 2 commands * 2 cycles
      expect(sentPayloads[0]['motor'], 'J3');
      expect(sentPayloads[1]['type'], 'gripper');
      expect(sentPayloads[2]['motor'], 'J3');
      expect(sentPayloads[3]['type'], 'gripper');
    },
  );

  test(
    'PRESENT playback safety: continuous stop, Emergency Stop, disconnect, calibration/limits, and no simultaneous record+play',
    () async {
      SharedPreferences.setMockInitialValues({});
      bool disconnectedMidway = false;
      int sentCount = 0;
      final mockClient = MockClient((request) async {
        if (request.url.path == '/status') {
          return http.Response(
            '{"device":"Micro Robot ESP32","status":"online","wifi":"connected","ip":"192.168.4.1","mode":"manual","servo_count":4,"hardware_connected":false}',
            200,
          );
        }
        if (request.url.path == '/control') {
          sentCount++;
          if (disconnectedMidway && sentCount >= 2) {
            return http.Response('disconnected', 503);
          }
          return http.Response('ok', 200);
        }
        return http.Response('ok', 200);
      });

      final robot = RobotProvider();
      final esp32 = Esp32Service(client: mockClient);
      final present = PresentService();
      await esp32.connect();
      await robot.setMode(RobotMode.preset);
      for (final joint in ['Base', 'Shoulder', 'Elbow', 'Gripper']) {
        await robot.saveJointCalibration(
          joint,
          minLimit: 20,
          maxLimit: 160,
          center: 90,
        );
      }

      final saved = await present.savePresent(
        name: 'Loop Routine',
        recordingMode: 'manual',
        commands: const [
          PresentCommand(
            offsetMs: 10,
            payload: {
              'type': 'servo',
              'motor': 'J3',
              'servo': 'Elbow',
              'angle': 100,
              'speed': 60,
            },
          ),
          PresentCommand(
            offsetMs: 10,
            payload: {
              'type': 'gripper',
              'actuator': 'G1',
              'action': 'CLOSE',
              'open': false,
            },
          ),
        ],
      );
      expect(saved, isNotNull);

      // 1. Out-of-range calibrated angle is blocked
      final outOfRange = RobotPresent(
        id: 'bad1',
        name: 'Bad Angle',
        createdAt: DateTime.now(),
        totalDurationMs: 0,
        recordingMode: 'manual',
        commands: const [
          PresentCommand(
            offsetMs: 0,
            payload: {
              'type': 'servo',
              'motor': 'J3',
              'servo': 'Elbow',
              'angle': 175,
              'speed': 50,
            },
          ),
        ],
      );
      expect(
        present.validateExecution(
          present: outOfRange,
          robot: robot,
          esp32: esp32,
          repeatMode: PresentRepeatMode.playOnce,
          repeatCount: 1,
        ),
        contains('calibrated joint limits'),
      );

      // 2. Continuous mode loops and prevents simultaneous recording until STOP PRESENT
      final continuousFuture = present.startExecution(
        present: saved!,
        robot: robot,
        esp32: esp32,
        repeatMode: PresentRepeatMode.continuous,
      );
      await Future<void>.delayed(const Duration(milliseconds: 25));
      expect(present.isExecuting, isTrue);
      expect(present.startRecording(robot), isFalse);
      present.stopExecution();
      final contResult = await continuousFuture;
      expect(contResult, isFalse);
      expect(present.isExecuting, isFalse);

      // 3. Emergency Stop stops execution immediately
      final estopFuture = present.startExecution(
        present: saved,
        robot: robot,
        esp32: esp32,
        repeatMode: PresentRepeatMode.continuous,
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      robot.activateEmergencyStop();
      expect(await estopFuture, isFalse);
      robot.resumeControls();

      // 4. Failed/disconnected command during execution stops immediately
      sentCount = 0;
      disconnectedMidway = true;
      final failResult = await present.startExecution(
        present: saved,
        robot: robot,
        esp32: esp32,
        repeatMode: PresentRepeatMode.playOnce,
      );
      expect(failResult, isFalse);
      expect(present.lastExecutionError, isTrue);
      expect(present.executionMessage, isNotNull);
    },
  );

  testWidgets(
    'IntroScreen animates welcome text, handles video fallback cleanly, and GET STARTED transitions to dashboard without sending ESP32 commands',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      int controlCalls = 0;
      final mockClient = MockClient((request) async {
        if (request.url.path == '/status') {
          return http.Response(
            '{"device":"Micro Robot ESP32","status":"online","wifi":"connected","ip":"192.168.4.1","mode":"manual","servo_count":4,"hardware_connected":false}',
            200,
          );
        }
        if (request.url.path == '/control') controlCalls++;
        return http.Response('ok', 200);
      });

      final robot = RobotProvider();
      final esp32 = Esp32Service(client: mockClient);

      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: robot),
            ChangeNotifierProvider.value(value: esp32),
            ChangeNotifierProvider(create: (_) => PresentService()),
          ],
          child: const MicroRobotApp(),
        ),
      );
      await tester.pump();

      expect(find.text('MICRO ROBOT'), findsNothing);
      expect(find.text('3DOF'), findsNothing);
      expect(find.text('WELCOME TO'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('intro_get_started_button')),
        findsOneWidget,
      );

      // Advance full intro animation sequence
      for (int i = 0; i < 45; i++) {
        await tester.pump(const Duration(milliseconds: 70));
      }

      expect(
        find.textContaining('MICRO ROBOT CONTROLLER', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('CONTROL. CREATE. AUTOMATE.'), findsNothing);
      expect(find.text('3DOF ROBOTIC ARM · ESP32 WI-FI CONTROL'), findsNothing);

      // Tap GET STARTED -> transitions smoothly to MainScreen without sending commands
      await tester.tap(find.byKey(const ValueKey('intro_get_started_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));

      expect(find.text('START ROBOT'), findsOneWidget);
      expect(controlCalls, 0);
      expect(robot.isDemoMode, isTrue);
    },
  );

  test(
    'Esp32Service handles GET /status, offline, malformed JSON, timeout, and reconnection without sending motor commands',
    () async {
      SharedPreferences.setMockInitialValues({});
      int controlCalls = 0;
      String scenario = 'ok';

      final mockClient = MockClient((request) async {
        if (request.url.path == '/control') {
          controlCalls++;
          return http.Response('ok', 200);
        }
        if (request.url.path == '/status') {
          switch (scenario) {
            case 'ok':
              return http.Response(
                jsonEncode({
                  'device': 'Micro Robot ESP32',
                  'status': 'online',
                  'wifi': 'connected',
                  'ip': '192.168.4.1',
                  'mode': 'manual',
                  'servo_count': 4,
                  'hardware_connected': false,
                }),
                200,
              );
            case 'offline':
              throw const SocketException('Network unreachable');
            case 'malformed':
              return http.Response('{not valid json', 200);
            case 'wrong_device':
              return http.Response(
                jsonEncode({'device': 'Other Device', 'status': 'online'}),
                200,
              );
            case 'timeout':
              throw TimeoutException('Timed out');
          }
        }
        return http.Response('not found', 404);
      });

      final esp32 = Esp32Service(client: mockClient);
      expect(esp32.ipAddress, '192.168.4.1');
      expect(esp32.baseUrl, 'http://192.168.4.1');
      expect(esp32.connectionState, Esp32ConnectionState.disconnected);

      // 1. Successful GET /status
      expect(await esp32.connect(), isTrue);
      expect(esp32.connectionState, Esp32ConnectionState.connected);
      expect(esp32.lastStatus?.device, 'Micro Robot ESP32');
      expect(esp32.lastStatus?.servoCount, 4);
      expect(esp32.lastStatus?.hardwareConnected, isFalse);
      expect(esp32.lastConnectedAt, isNotNull);
      expect(controlCalls, 0);

      // 2. ESP32 offline (SocketException)
      scenario = 'offline';
      expect(await esp32.testConnection(), isFalse);
      expect(esp32.connected, isFalse);
      expect(esp32.connectionState, Esp32ConnectionState.error);
      expect(esp32.errorMessage, contains('Could not reach ESP32'));

      // 3. Malformed JSON & wrong device identity
      scenario = 'malformed';
      expect(await esp32.testConnection(), isFalse);
      expect(esp32.connectionState, Esp32ConnectionState.error);
      expect(esp32.errorMessage, contains('Malformed'));

      scenario = 'wrong_device';
      expect(await esp32.testConnection(), isFalse);
      expect(esp32.connectionState, Esp32ConnectionState.error);

      // 4. Timeout
      scenario = 'timeout';
      expect(await esp32.testConnection(), isFalse);
      expect(esp32.connectionState, Esp32ConnectionState.error);
      expect(esp32.errorMessage, contains('timed out'));

      // 5. Reconnection
      scenario = 'ok';
      expect(await esp32.reconnect(), isTrue);
      expect(esp32.connectionState, Esp32ConnectionState.connected);
      expect(esp32.errorMessage, isNull);
      expect(controlCalls, 0);
    },
  );

  testWidgets(
    'Dashboard and Settings display ESP32 /status info, hardware_connected=false, and safe Test Connection button',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      int statusCalls = 0;
      int controlCalls = 0;

      final mockClient = MockClient((request) async {
        if (request.url.path == '/status') {
          statusCalls++;
          return http.Response(
            jsonEncode({
              'device': 'Micro Robot ESP32',
              'status': 'online',
              'wifi': 'connected',
              'ip': '192.168.4.1',
              'mode': 'manual',
              'servo_count': 4,
              'hardware_connected': false,
            }),
            200,
          );
        }
        if (request.url.path == '/control') controlCalls++;
        return http.Response('ok', 200);
      });

      final robot = RobotProvider();
      final esp32 = Esp32Service(client: mockClient);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: robot),
            ChangeNotifierProvider.value(value: esp32),
            ChangeNotifierProvider(create: (_) => PresentService()),
          ],
          child: const MaterialApp(home: Scaffold(body: SettingsScreen())),
        ),
      );

      expect(find.text('Disconnected'), findsOneWidget);
      await tester.ensureVisible(
        find.byKey(const ValueKey('settings_test_connection_button')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('settings_test_connection_button')),
      );
      await tester.pumpAndSettle();

      expect(statusCalls, 1);
      expect(controlCalls, 0);
      expect(find.text('Connected'), findsOneWidget);
      expect(find.textContaining('Micro Robot ESP32'), findsOneWidget);
      expect(find.textContaining('Servos: Not connected'), findsOneWidget);
      expect(
        find.textContaining('Last successful connection:'),
        findsOneWidget,
      );

      // Verify Dashboard displays the same status without claiming servos connected
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: robot),
            ChangeNotifierProvider.value(value: esp32),
            ChangeNotifierProvider(create: (_) => PresentService()),
          ],
          child: MaterialApp(
            home: Scaffold(body: DashboardScreen(onNavigate: (_) {})),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('ESP32 Connected'), findsOneWidget);
      expect(find.textContaining('Servos not connected'), findsOneWidget);
      expect(find.textContaining('Last connected:'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('dashboard_reconnect_button')),
      );
      await tester.pumpAndSettle();
      expect(statusCalls, 2);
      expect(controlCalls, 0);
    },
  );

  test(
    'Esp32Service.sendCommand preserves connection on 4xx dry-run/safety rejections and disconnects on 5xx/network errors',
    () async {
      SharedPreferences.setMockInitialValues({});
      String mode = '409';

      final mockClient = MockClient((request) async {
        if (request.url.path == '/status') {
          return http.Response(
            jsonEncode({
              'device': 'Micro Robot ESP32',
              'status': 'online',
              'wifi': 'connected',
              'ip': '192.168.4.1',
              'mode': 'manual',
              'servo_count': 4,
              'hardware_connected': false,
            }),
            200,
          );
        }
        if (request.url.path == '/control') {
          switch (mode) {
            case '409':
              return http.Response(
                jsonEncode({
                  'ok': false,
                  'accepted': true,
                  'executed': false,
                  'error': 'hardware_not_connected',
                  'message': 'Dry-run only; hardware_connected=false.',
                }),
                409,
              );
            case '423':
              return http.Response(
                jsonEncode({
                  'ok': false,
                  'accepted': false,
                  'executed': false,
                  'error': 'emergency_stop_active',
                  'message': 'Emergency Stop active.',
                }),
                423,
              );
            case '400':
              return http.Response(
                jsonEncode({
                  'ok': false,
                  'accepted': false,
                  'executed': false,
                  'error': 'angle_out_of_limits',
                  'message': 'Angle outside 0-180.',
                }),
                400,
              );
            case '200_dry':
              return http.Response(
                jsonEncode({
                  'ok': true,
                  'accepted': true,
                  'executed': false,
                  'message': 'Emergency Stop latched.',
                }),
                200,
              );
            case '503':
              return http.Response('Service Unavailable', 503);
            case 'timeout':
              throw TimeoutException('Timed out');
          }
        }
        return http.Response('not found', 404);
      });

      final esp32 = Esp32Service(client: mockClient);
      expect(await esp32.connect(), isTrue);

      // 409 hardware_not_connected keeps ESP32 connected and reports accepted=true, executed=false
      final dryRes = await esp32.sendCommand({
        'type': 'servo',
        'motor': 'J1',
        'servo': 'Base',
        'angle': 90,
        'speed': 50,
      });
      expect(dryRes.success, isFalse);
      expect(dryRes.accepted, isTrue);
      expect(dryRes.executed, isFalse);
      expect(dryRes.errorCode, 'hardware_not_connected');
      expect(esp32.connected, isTrue);

      // 423 emergency_stop_active keeps ESP32 connected
      mode = '423';
      final estopRes = await esp32.sendCommand({'type': 'reset'});
      expect(estopRes.success, isFalse);
      expect(estopRes.errorCode, 'emergency_stop_active');
      expect(esp32.connected, isTrue);

      // 400 validation error keeps ESP32 connected
      mode = '400';
      final badAngle = await esp32.sendCommand({
        'type': 'servo',
        'motor': 'J3',
        'servo': 'Elbow',
        'angle': 250,
      });
      expect(badAngle.success, isFalse);
      expect(badAngle.errorCode, 'angle_out_of_limits');
      expect(esp32.connected, isTrue);

      // 200 emergency_stop returns success=true, executed=false
      mode = '200_dry';
      final eStopAck = await esp32.sendCommand({'type': 'emergency_stop'});
      expect(eStopAck.success, isTrue);
      expect(eStopAck.accepted, isTrue);
      expect(eStopAck.executed, isFalse);

      // 503 marks ESP32 disconnected
      mode = '503';
      final serverErr = await esp32.sendCommand({
        'type': 'gripper',
        'actuator': 'G1',
        'action': 'OPEN',
      });
      expect(serverErr.success, isFalse);
      expect(esp32.connected, isFalse);

      // Reconnect then timeout marks ESP32 disconnected
      expect(await esp32.reconnect(), isTrue);
      mode = 'timeout';
      final timeoutRes = await esp32.sendCommand({
        'type': 'joystick',
        'x': 0.5,
        'y': -0.5,
      });
      expect(timeoutRes.success, isFalse);
      expect(timeoutRes.errorCode, 'timeout');
      expect(esp32.connected, isFalse);
    },
  );

  testWidgets(
    'Extended /status JSON, dry-run 200 response, built-in presets hardware execution, and Settings calibration access work safely',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final sentPayloads = <Map<String, dynamic>>[];

      final mockClient = MockClient((request) async {
        if (request.url.path == '/status') {
          return http.Response(
            jsonEncode({
              'device': 'Micro Robot ESP32',
              'status': 'online',
              'wifi': 'connected',
              'ip': '192.168.4.1',
              'mode': 'manual',
              'servo_count': 4,
              'hardware_connected': false,
              'emergency_stopped': false,
              'angles': {
                'Base': 90,
                'Shoulder': 90,
                'Elbow': 90,
                'Gripper': 90,
              },
              'targets': {
                'Base': 90,
                'Shoulder': 90,
                'Elbow': 90,
                'Gripper': 90,
              },
            }),
            200,
          );
        }
        if (request.url.path == '/control') {
          sentPayloads.add(jsonDecode(request.body) as Map<String, dynamic>);
          return http.Response(
            jsonEncode({
              'ok': true,
              'accepted': true,
              'executed': false,
              'dry_run': true,
              'message': 'Servo target accepted.',
              'hardware_connected': false,
            }),
            200,
          );
        }
        return http.Response('not found', 404);
      });

      final robot = RobotProvider();
      final esp32 = Esp32Service(client: mockClient);
      final present = PresentService();
      expect(await esp32.connect(), isTrue);
      expect(esp32.lastStatus?.emergencyStopped, isFalse);
      expect(esp32.lastStatus?.angles['Base'], 90.0);
      expect(esp32.lastStatus?.targets['Elbow'], 90.0);

      // Dry-run 200 command returns accepted=true, executed=false, dryRun=true
      final dryOk = await esp32.sendCommand({
        'type': 'servo',
        'motor': 'J1',
        'servo': 'Base',
        'angle': 100,
      });
      expect(dryOk.success, isTrue);
      expect(dryOk.accepted, isTrue);
      expect(dryOk.executed, isFalse);
      expect(dryOk.dryRun, isTrue);
      sentPayloads.clear();

      // Built-in presets visible on PresetsScreen; Demo Mode sends 0 HTTP commands
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: robot),
            ChangeNotifierProvider.value(value: esp32),
            ChangeNotifierProvider.value(value: present),
          ],
          child: const MaterialApp(home: Scaffold(body: PresetsScreen())),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('BUILT-IN POSITIONS'), findsOneWidget);
      expect(find.text('Home Position'), findsOneWidget);
      expect(find.text('Standby Position'), findsOneWidget);
      expect(find.text('Pick Position'), findsOneWidget);
      expect(find.text('Reach Position'), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const ValueKey('apply_builtin_pick')),
      );
      await tester.tap(find.byKey(const ValueKey('apply_builtin_pick')));
      await tester.pumpAndSettle();
      expect(sentPayloads, isEmpty);
      expect(robot.angles['Elbow'], 60);

      // Preset Mode with 4/4 calibration sends 3 servo + 1 gripper commands to ESP32
      await robot.setMode(RobotMode.preset);
      for (final joint in ['Base', 'Shoulder', 'Elbow', 'Gripper']) {
        await robot.saveJointCalibration(
          joint,
          minLimit: 0,
          maxLimit: 180,
          center: 90,
        );
      }
      await tester.pump();
      await tester.ensureVisible(
        find.byKey(const ValueKey('apply_builtin_reach')),
      );
      await tester.tap(find.byKey(const ValueKey('apply_builtin_reach')));
      await tester.pumpAndSettle();

      expect(sentPayloads.length, 4);
      expect(sentPayloads[0]['motor'], 'J1');
      expect(sentPayloads[1]['motor'], 'J2');
      expect(sentPayloads[2]['motor'], 'J3');
      expect(sentPayloads[3]['type'], 'gripper');

      // SettingsScreen exposes Calibration & Diagnostics access
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: robot),
            ChangeNotifierProvider.value(value: esp32),
            ChangeNotifierProvider.value(value: present),
          ],
          child: const MaterialApp(home: Scaffold(body: SettingsScreen())),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('settings_calibration_button')),
      );
      await tester.tap(
        find.byKey(const ValueKey('settings_calibration_button')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Calibration & Diagnostics'), findsOneWidget);
    },
  );

  testWidgets(
    'Individual SG90 servo verification handles disabled output, manual YES/NO confirmation, 0/4 -> 1/4 -> 4/4, E-Stop, clear all, and connection loss',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      bool outputEnabled = false;
      final verifiedMap = <String, bool>{
        'J1': false,
        'J2': false,
        'J3': false,
        'G1': false,
      };

      final mockClient = MockClient((request) async {
        if (request.url.path == '/status') {
          final vCount = verifiedMap.values.where((v) => v).length;
          return http.Response(
            jsonEncode({
              'device': 'Micro Robot ESP32',
              'status': 'online',
              'wifi': 'connected',
              'ip': '192.168.4.1',
              'mode': 'manual',
              'servo_count': 4,
              'verified_servo_count': vCount,
              'hardware_connected': false,
              'output_enabled': outputEnabled,
              'servo_channels': [
                {
                  'id': 'J1',
                  'name': 'Base',
                  'model': 'SG90',
                  'gpio': 13,
                  'configured': true,
                  'output_enabled': outputEnabled,
                  'verified': verifiedMap['J1']!,
                },
                {
                  'id': 'J2',
                  'name': 'Shoulder',
                  'model': 'SG90',
                  'gpio': 14,
                  'configured': true,
                  'output_enabled': outputEnabled,
                  'verified': verifiedMap['J2']!,
                },
                {
                  'id': 'J3',
                  'name': 'Elbow',
                  'model': 'SG90',
                  'gpio': 25,
                  'configured': true,
                  'output_enabled': outputEnabled,
                  'verified': verifiedMap['J3']!,
                },
                {
                  'id': 'G1',
                  'name': 'Gripper',
                  'model': 'SG90',
                  'gpio': 26,
                  'configured': true,
                  'output_enabled': outputEnabled,
                  'verified': verifiedMap['G1']!,
                },
              ],
            }),
            200,
          );
        }
        if (request.url.path == '/control') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final type = body['type'];
          if (type == 'servo_test') {
            return http.Response(
              jsonEncode({
                'ok': false,
                'accepted': false,
                'executed': false,
                'error': 'servo_output_disabled',
                'message': 'Servo test output is disabled.',
              }),
              409,
            );
          }
        }
        return http.Response('not found', 404);
      });

      final esp32 = Esp32Service(client: mockClient);
      await esp32.connect();

      expect(esp32.verifiedServoCount, 0);
      expect(esp32.servoChannels.length, 4);
      expect(esp32.servoChannels[0].gpio, 13);
      expect(esp32.servoChannels[1].gpio, 14);
      expect(esp32.servoChannels[2].gpio, 25);
      expect(esp32.servoChannels[3].gpio, 26);

      // Also verify StartupSelfTestScreen: successful sequence, interruption, E-Stop, and control locking
      int pollStep = 0;
      bool interruptOnPoll = false;
      bool estopSent = false;
      Map<String, dynamic>? selfTestPayload;

      final startupClient = MockClient((request) async {
        if (request.url.path == '/status') {
          if (interruptOnPoll && pollStep >= 2) {
            throw const SocketException('Wi-Fi dropped');
          }
          pollStep++;
          final active = pollStep >= 2 && pollStep <= 5;
          final completed = pollStep >= 6;
          final currentServo = switch (pollStep) {
            2 => 'J1',
            3 => 'J2',
            4 => 'J3',
            5 => 'G1',
            _ => '',
          };
          return http.Response(
            jsonEncode({
              'device': 'Micro Robot ESP32',
              'status': 'online',
              'wifi': 'connected',
              'ip': '192.168.4.1',
              'mode': 'manual',
              'servo_count': 4,
              'hardware_connected': false,
              'output_enabled': true,
              'emergency_stop': false,
              'self_test_active': active,
              'self_test_completed': completed,
              'self_test_state': completed
                  ? 'completed'
                  : active
                  ? 'running'
                  : 'idle',
              'self_test_current_servo': currentServo,
              'self_test_progress': completed ? 100 : (pollStep - 1) * 20,
            }),
            200,
          );
        }
        if (request.url.path == '/control') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (body['type'] == 'self_test') {
            selfTestPayload = body;
            return http.Response(
              jsonEncode({
                'ok': true,
                'accepted': true,
                'executed': true,
                'message': 'Self-test started.',
              }),
              200,
            );
          }
          if (body['type'] == 'emergency_stop') {
            estopSent = true;
            return http.Response(
              jsonEncode({'ok': true, 'accepted': true}),
              200,
            );
          }
        }
        return http.Response('not found', 404);
      });

      final startupEsp32 = Esp32Service(client: startupClient);
      final startupRobot = RobotProvider();
      bool continued = false;

      // 1. Successful sequential self-test
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: startupRobot),
            ChangeNotifierProvider.value(value: startupEsp32),
            ChangeNotifierProvider(create: (_) => PresentService()),
          ],
          child: MaterialApp(
            home: StartupSelfTestScreen(onContinue: () => continued = true),
          ),
        ),
      );

      await tester.pump(); // postFrameCallback starts sequence
      await tester.pump(const Duration(milliseconds: 350));
      expect(selfTestPayload, {
        'type': 'self_test',
        'delta': 3,
        'dwell_ms': 250,
      });
      expect(find.text('MICRO ROBOT INITIALIZATION'), findsOneWidget);
      expect(find.textContaining('Motor physically verified'), findsNothing);

      // Advance polling until self_test_completed=true
      for (int i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 320));
      }

      expect(find.text('ROBOT STARTUP COMPLETE'), findsOneWidget);
      expect(
        find.text(
          'Startup command sequence completed (no physical position sensor)',
        ),
        findsOneWidget,
      );
      expect(find.text('Base:'), findsOneWidget);
      expect(find.text('Shoulder:'), findsOneWidget);
      expect(find.text('Elbow:'), findsOneWidget);
      expect(find.text('Gripper:'), findsOneWidget);
      expect(find.text('Startup:'), findsOneWidget);
      expect(find.text('Robot:'), findsOneWidget);
      expect(find.text('Ready'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('startup_continue_button')));
      await tester.pump();
      expect(continued, isTrue);

      // 2. Interrupted startup on connection loss
      pollStep = 0;
      interruptOnPoll = true;
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: startupRobot),
            ChangeNotifierProvider.value(value: startupEsp32),
            ChangeNotifierProvider(create: (_) => PresentService()),
          ],
          child: const MaterialApp(
            home: StartupSelfTestScreen(key: ValueKey('startup_estop')),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.textContaining('Startup test interrupted'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('startup_close_button')),
        findsOneWidget,
      );

      // 3. Emergency Stop during startup halts initialization and locks controls
      pollStep = 0;
      interruptOnPoll = false;
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: startupRobot),
            ChangeNotifierProvider.value(value: startupEsp32),
            ChangeNotifierProvider(create: (_) => PresentService()),
          ],
          child: const MaterialApp(
            home: StartupSelfTestScreen(key: ValueKey('startup_estop_3')),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.byKey(const ValueKey('startup_estop_button')));
      await tester.pumpAndSettle();
      expect(startupRobot.emergencyStopped, isTrue);
      expect(estopSent, isTrue);
      expect(find.textContaining('Emergency Stop activated'), findsOneWidget);
    },
  );

  testWidgets(
    'Esp32Service parses actual firmware /status schema (online:true, device:Micro Robot, servo_output_enabled, optional fields) and renders Connected in Settings & Dashboard',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      bool sendMinimal = false;
      bool sendMalformed = false;

      final mockClient = MockClient((request) async {
        if (request.url.path == '/status') {
          if (sendMalformed) {
            return http.Response('DEBUG: boot ok {broken', 200);
          }
          if (sendMinimal) {
            return http.Response(
              jsonEncode({'online': true, 'device': 'Micro Robot'}),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'online': true,
              'device': 'Micro Robot',
              'robot': '3DOF + Gripper',
              'ip': '192.168.4.1',
              'ssid': 'MicroRobot',
              'servo_count': 4,
              'servo_output_enabled': true,
              'emergency_stop': false,
              'motion_active': false,
              'self_test_active': false,
              'self_test_completed': false,
              'self_test_state': 'idle',
              'self_test_current_servo': '',
              'self_test_progress': 0,
              'last_command': 'none',
              'angles': [90, 90, 90, 90],
              'targets': [90, 90, 90, 90],
              'servo_channels': [
                {
                  'id': 'J1',
                  'gpio': 13,
                  'min_angle': 35,
                  'max_angle': 145,
                  'current_angle': 90,
                  'target_angle': 90,
                  'attached': false,
                  'verified': false,
                },
                {
                  'id': 'J2',
                  'gpio': 14,
                  'min_angle': 55,
                  'max_angle': 125,
                  'current_angle': 90,
                  'target_angle': 90,
                  'attached': false,
                  'verified': false,
                },
                {
                  'id': 'J3',
                  'gpio': 25,
                  'min_angle': 55,
                  'max_angle': 125,
                  'current_angle': 90,
                  'target_angle': 90,
                  'attached': false,
                  'verified': false,
                },
                {
                  'id': 'G1',
                  'gpio': 26,
                  'min_angle': 70,
                  'max_angle': 115,
                  'current_angle': 90,
                  'target_angle': 90,
                  'attached': false,
                  'verified': false,
                },
              ],
              'verified_servo_count': 0,
            }),
            200,
          );
        }
        return http.Response('ok', 200);
      });

      final robot = RobotProvider();
      final esp32 = Esp32Service(client: mockClient);

      // 1. Full actual firmware /status payload
      expect(await esp32.connect(), isTrue);
      expect(esp32.connected, isTrue);
      expect(esp32.lastStatus?.device, 'Micro Robot');
      expect(esp32.lastStatus?.online, isTrue);
      expect(esp32.lastStatus?.outputEnabled, isTrue);
      expect(esp32.lastStatus?.hardwareConnected, isFalse);
      expect(esp32.lastStatus?.ssid, 'MicroRobot');
      expect(esp32.lastStatus?.lastCommand, 'none');
      expect(esp32.lastStatus?.angles['Base'], 90.0);
      expect(esp32.lastStatus?.targets['Gripper'], 90.0);
      expect(esp32.lastStatus?.servoChannels.length, 4);
      expect(esp32.lastStatus?.servoChannels[0].name, 'Base');
      expect(esp32.lastStatus?.servoChannels[0].minAngle, 35);
      expect(esp32.lastStatus?.servoChannels[0].maxAngle, 145);
      expect(esp32.lastStatus?.servoChannels[0].attached, isFalse);

      // Settings shows Connected
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: robot),
            ChangeNotifierProvider.value(value: esp32),
            ChangeNotifierProvider(create: (_) => PresentService()),
          ],
          child: const MaterialApp(home: Scaffold(body: SettingsScreen())),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Connected'), findsOneWidget);
      expect(find.textContaining('Micro Robot at 192.168.4.1'), findsOneWidget);

      // Dashboard shows ESP32 Connected
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: robot),
            ChangeNotifierProvider.value(value: esp32),
            ChangeNotifierProvider(create: (_) => PresentService()),
          ],
          child: MaterialApp(
            home: Scaffold(body: DashboardScreen(onNavigate: (_) {})),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('ESP32 Connected'), findsOneWidget);

      // 2. Optional fields omitted still parses cleanly
      sendMinimal = true;
      expect(await esp32.connect(), isTrue);

      // 3. Malformed response surfaces server snippet in errorMessage
      sendMinimal = false;
      sendMalformed = true;
      expect(await esp32.connect(), isFalse);
      expect(esp32.errorMessage, contains('DEBUG: boot ok'));
    },
  );

  testWidgets(
    'Manual joystick, elbow, and gripper work at 0/4 calibration when connected, block during self-test/disconnect/E-Stop, and hide 0/4 CAL badge',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      bool selfTestActive = false;
      final sentPayloads = <Map<String, dynamic>>[];

      final mockClient = MockClient((request) async {
        if (request.url.path == '/status') {
          return http.Response(
            jsonEncode({
              'online': true,
              'device': 'Micro Robot',
              'ip': '192.168.4.1',
              'servo_count': 4,
              'hardware_connected': false,
              'servo_output_enabled': true,
              'emergency_stop': false,
              'self_test_active': selfTestActive,
              'self_test_completed': false,
              'self_test_state': selfTestActive ? 'running' : 'idle',
              'self_test_current_servo': selfTestActive ? 'J1' : '',
              'self_test_progress': selfTestActive ? 25 : 0,
            }),
            200,
          );
        }
        if (request.url.path == '/control') {
          sentPayloads.add(jsonDecode(request.body) as Map<String, dynamic>);
          return http.Response(
            jsonEncode({
              'ok': true,
              'accepted': true,
              'executed': true,
              'message': 'Command accepted.',
            }),
            200,
          );
        }
        return http.Response('not found', 404);
      });

      final robot = RobotProvider();
      final esp32 = Esp32Service(client: mockClient);
      await esp32.connect();
      await robot.setMode(RobotMode.manual);
      expect(robot.calibratedJointCount, 0);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: robot),
            ChangeNotifierProvider.value(value: esp32),
            ChangeNotifierProvider(create: (_) => PresentService()),
          ],
          child: MaterialApp(
            home: Scaffold(body: JoystickScreen(onExit: () {})),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 0/4 CAL badge & redundant calibration warning are removed
      expect(find.text('0/4 CAL'), findsNothing);
      expect(find.text('CALIBRATE ACTUATORS IN DIAGNOSTICS'), findsNothing);
      expect(find.text('TAP TO CLOSE'), findsOneWidget);

      // 1. Manual joystick & neutral release + gripper work at 0/4 calibration
      final joystickFinder = find.byKey(const ValueKey('joystick_primary'));
      final g = await tester.startGesture(
        tester.getCenter(joystickFinder) + const Offset(25, -15),
      );
      await tester.pump();
      await g.up();
      await tester.pumpAndSettle();
      expect(sentPayloads.any((p) => p['type'] == 'joystick'), isTrue);
      expect(sentPayloads.last['type'], 'stop');
      expect(sentPayloads.last['motors'], ['J1', 'J2']);

      sentPayloads.clear();
      await tester.tap(find.byKey(const ValueKey('gripper_toggle_button')));
      await tester.pumpAndSettle();
      expect(sentPayloads.length, 1);
      expect(sentPayloads.first['type'], 'gripper');

      // 2. Blocked during startup self-test
      selfTestActive = true;
      await esp32.pollStatus();
      await tester.pumpAndSettle();
      expect(find.text('STARTUP SELF-TEST RUNNING · LOCKED'), findsOneWidget);
      sentPayloads.clear();
      await tester.tap(find.byKey(const ValueKey('gripper_toggle_button')));
      await tester.pumpAndSettle();
      expect(sentPayloads, isEmpty);

      // 3. Blocked when disconnected
      selfTestActive = false;
      esp32.disconnect();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('gripper_toggle_button')));
      await tester.pumpAndSettle();
      expect(sentPayloads, isEmpty);

      // 4. Blocked during Emergency Stop
      await esp32.connect();
      robot.activateEmergencyStop();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('gripper_toggle_button')));
      await tester.pumpAndSettle();
      expect(sentPayloads, isEmpty);
    },
  );

  test(
    'Serialized latest-value-wins joystick queue prevents out-of-order release and drops stale movements',
    () async {
      SharedPreferences.setMockInitialValues({});
      final sentPayloads = <Map<String, dynamic>>[];
      final inFlightGates = <Completer<http.Response>>[];

      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == '/status') {
          return http.Response(
            jsonEncode({
              'online': true,
              'device': 'Micro Robot',
              'ip': '192.168.4.1',
              'servo_count': 4,
              'hardware_connected': false,
              'servo_output_enabled': true,
              'emergency_stop': false,
            }),
            200,
          );
        }
        final decoded = jsonDecode(request.body) as Map<String, dynamic>;
        sentPayloads.add(decoded);
        final gate = Completer<http.Response>();
        inFlightGates.add(gate);
        return gate.future;
      });

      final esp32 = Esp32Service(client: client);
      await esp32.connect();

      // 1. First movement enters flight immediately
      final move1Future = esp32.sendJoystickCommand({
        'type': 'joystick',
        'x': 0.4,
        'y': 0.2,
        'speed': 50,
      });
      await Future<void>.delayed(Duration.zero);
      expect(sentPayloads.length, 1);
      expect(sentPayloads.first['x'], 0.4);

      // 2. Rapid movements while move1 is in flight coalesce (latest-value-wins)
      final move2Future = esp32.sendJoystickCommand({
        'type': 'joystick',
        'x': 0.6,
        'y': 0.3,
        'speed': 50,
      });
      final move3Future = esp32.sendJoystickCommand({
        'type': 'joystick',
        'x': 0.9,
        'y': 0.5,
        'speed': 50,
      });

      // 3. Release arrives while move1 is still in flight -> supersedes move2/move3
      final releaseFuture = esp32.sendJoystickCommand({
        'type': 'joystick',
        'x': 0.0,
        'y': 0.0,
        'speed': 50,
      });

      // Complete move1 -> drain loop must send release (0.0, 0.0) next, NOT 0.6 or 0.9
      inFlightGates[0].complete(
        http.Response(
          jsonEncode({'ok': true, 'accepted': true, 'executed': true}),
          200,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(sentPayloads.length, 2);
      expect(sentPayloads.last['x'], 0.0);
      expect(sentPayloads.last['y'], 0.0);

      inFlightGates[1].complete(
        http.Response(
          jsonEncode({'ok': true, 'accepted': true, 'executed': true}),
          200,
        ),
      );
      final move2Res = await move2Future;
      final move3Res = await move3Future;
      final releaseRes = await releaseFuture;
      await move1Future;

      expect(move2Res.errorCode, 'superseded_by_release');
      expect(move3Res.errorCode, 'superseded_by_release');
      expect(releaseRes.success, isTrue);
    },
  );

  testWidgets(
    'Joystick heartbeat stops on release, pointer cancel, app backgrounding, and Emergency Stop',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final sentPayloads = <Map<String, dynamic>>[];

      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == '/status') {
          return http.Response(
            jsonEncode({
              'online': true,
              'device': 'Micro Robot',
              'ip': '192.168.4.1',
              'servo_count': 4,
              'hardware_connected': false,
              'servo_output_enabled': true,
              'emergency_stop': false,
              'self_test_active': false,
              'self_test_completed': false,
              'self_test_state': 'idle',
              'self_test_current_servo': '',
              'self_test_progress': 0,
            }),
            200,
          );
        }
        sentPayloads.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response(
          jsonEncode({'ok': true, 'accepted': true, 'executed': true}),
          200,
        );
      });

      final robot = RobotProvider();
      await robot.setMode(RobotMode.manual);
      final esp32 = Esp32Service(client: client);
      await esp32.connect();
      final present = PresentService();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: robot),
            ChangeNotifierProvider.value(value: esp32),
            ChangeNotifierProvider.value(value: present),
          ],
          child: MaterialApp(
            home: Scaffold(body: JoystickScreen(onExit: () {})),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final joystickFinder = find.byKey(const ValueKey('joystick_primary'));

      // Hold joystick -> heartbeat sends periodic updates every ~150 ms
      final holdGesture = await tester.startGesture(
        tester.getCenter(joystickFinder) + const Offset(35, -20),
      );
      await tester.pump(const Duration(milliseconds: 350));
      final nonZeroCount = sentPayloads
          .where(
            (p) =>
                p['type'] == 'joystick' &&
                ((p['x'] as num) != 0 || (p['y'] as num) != 0),
          )
          .length;
      expect(nonZeroCount, greaterThanOrEqualTo(2));

      // Release -> stop sent immediately for J1/J2, and NO further heartbeats after release
      await holdGesture.up();
      await tester.pump();
      expect(sentPayloads.last['type'], 'stop');
      expect(sentPayloads.last['motors'], ['J1', 'J2']);
      final countAfterRelease = sentPayloads.length;
      await tester.pump(const Duration(milliseconds: 400));
      expect(sentPayloads.length, countAfterRelease);

      // Pointer cancellation also sends stop and stops heartbeat
      sentPayloads.clear();
      final cancelGesture = await tester.startGesture(
        tester.getCenter(joystickFinder) + const Offset(30, 0),
      );
      await tester.pump();
      await cancelGesture.cancel();
      await tester.pump();
      expect(sentPayloads.last['type'], 'stop');
      expect(sentPayloads.last['motors'], ['J1', 'J2']);
      final countAfterCancel = sentPayloads.length;
      await tester.pump(const Duration(milliseconds: 300));
      expect(sentPayloads.length, countAfterCancel);

      // App backgrounding cancels joystick movement and sends stop
      sentPayloads.clear();
      final bgGesture = await tester.startGesture(
        tester.getCenter(joystickFinder) + const Offset(25, 10),
      );
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(sentPayloads.last['type'], 'stop');
      expect(sentPayloads.last['motors'], ['J1', 'J2']);
      final countAfterBg = sentPayloads.length;
      await tester.pump(const Duration(milliseconds: 300));
      expect(sentPayloads.length, countAfterBg);
      await bgGesture.up();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();

      // Emergency Stop cancels active joystick commands and stops heartbeat
      sentPayloads.clear();
      final estopGesture = await tester.startGesture(
        tester.getCenter(joystickFinder) + const Offset(25, -15),
      );
      await tester.pump();
      await tester.tap(find.text('EMERGENCY STOP'));
      await tester.pump();
      expect(sentPayloads.last['type'], 'emergency_stop');
      final countAfterEstop = sentPayloads.length;
      await tester.pump(const Duration(milliseconds: 300));
      expect(sentPayloads.length, countAfterEstop);
      await estopGesture.up();
    },
  );

  test(
    'Firmware source enforces joystick neutral hold, 400ms timeout, command priority, single self-test completion, and J1-G1 mapping',
    () {
      final ino = File(
        'firmware/micro_robot_esp32/micro_robot_esp32.ino',
      ).readAsStringSync();
      final config = File(
        'firmware/micro_robot_esp32/config.h',
      ).readAsStringSync();

      // J1=13, J2=14, J3=25, G1=26
      expect(config.contains('PIN_J1_BASE     = 13'), isTrue);
      expect(config.contains('PIN_J2_SHOULDER = 14'), isTrue);
      expect(config.contains('PIN_J3_ELBOW    = 25'), isTrue);
      expect(config.contains('PIN_G1_GRIPPER  = 26'), isTrue);

      // Neutral holds currentAngle rather than snapping to home, keeping servo attached
      expect(ino.contains('holdJoystickAtCurrentPosition()'), isTrue);
      expect(ino.contains('targetAngle[0] = currentAngle[0];'), isTrue);
      expect(ino.contains('targetAngle[1] = currentAngle[1];'), isTrue);

      // 400ms joystick timeout safety
      expect(ino.contains('JOYSTICK_TIMEOUT_MS = 400'), isTrue);
      expect(ino.contains('updateJoystickTimeout()'), isTrue);
      expect(ino.contains('[JOYSTICK_TIMEOUT]'), isTrue);

      // Non-joystick commands clear joystickActive so timeout cannot override newer servo/preset/self_test
      expect(
        RegExp(r'joystickActive\s*=\s*false;').allMatches(ino).length,
        greaterThanOrEqualTo(6),
      );

      // Startup self-test ends cleanly once with selfTestActive=false & motionActive=false
      expect(ino.contains('if (selfTestServoIndex >= SERVO_COUNT)'), isTrue);
      expect(ino.contains('selfTestCompleted = true;'), isTrue);
      expect(ino.contains('motionActive = false;'), isTrue);
    },
  );

  testWidgets(
    'Startup self-test audit: sequential Base->Shoulder->Elbow->Gripper, single cycle, timeout handling, and firmware per-joint safety',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      int selfTestStarts = 0;
      int statusPollsAfterComplete = 0;
      bool completed = false;
      bool simulateTimeout = false;
      int pollStep = 0;

      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == '/status') {
          if (completed) {
            statusPollsAfterComplete++;
          }
          pollStep++;
          String state = 'idle';
          String currentServo = '';
          bool active = false;
          if (!completed && selfTestStarts > 0) {
            if (simulateTimeout && pollStep >= 3) {
              state = 'test_timeout';
              currentServo = 'J2';
              active = false;
            } else {
              active = true;
              switch (pollStep) {
                case 2:
                  state = 'testing_base';
                  currentServo = 'J1';
                  break;
                case 3:
                  state = 'testing_shoulder';
                  currentServo = 'J2';
                  break;
                case 4:
                  state = 'testing_elbow';
                  currentServo = 'J3';
                  break;
                case 5:
                  state = 'testing_gripper';
                  currentServo = 'G1';
                  break;
                default:
                  active = false;
                  completed = true;
                  state = 'completed';
                  currentServo = '';
              }
            }
          }
          return http.Response(
            jsonEncode({
              'online': true,
              'device': 'Micro Robot',
              'ip': '192.168.4.1',
              'servo_count': 4,
              'hardware_connected': false,
              'servo_output_enabled': true,
              'emergency_stop': false,
              'motion_active': active,
              'self_test_active': active,
              'self_test_completed': completed,
              'self_test_state': state,
              'self_test_current_servo': currentServo,
              'self_test_progress': completed ? 4 : (pollStep - 1).clamp(0, 4),
            }),
            200,
          );
        }
        final decoded = jsonDecode(request.body) as Map<String, dynamic>;
        if (decoded['type'] == 'self_test') {
          selfTestStarts++;
        }
        return http.Response(
          jsonEncode({'ok': true, 'accepted': true, 'executed': true}),
          200,
        );
      });

      final robot = RobotProvider();
      final esp32 = Esp32Service(client: client);
      final present = PresentService();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: robot),
            ChangeNotifierProvider.value(value: esp32),
            ChangeNotifierProvider.value(value: present),
          ],
          child: const MaterialApp(home: StartupSelfTestScreen()),
        ),
      );

      await tester.pump();
      await tester.pump();
      expect(find.textContaining('J1 Base – Testing'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 320));
      expect(find.text('BASE TEST COMPLETED'), findsOneWidget);
      expect(find.textContaining('J2 Shoulder – Testing'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 320));
      expect(find.text('SHOULDER TEST COMPLETED'), findsOneWidget);
      expect(find.textContaining('J3 Elbow – Testing'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 320));
      expect(find.text('ELBOW TEST COMPLETED'), findsOneWidget);
      expect(find.textContaining('G1 Gripper – Testing'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 320));
      expect(find.text('ROBOT STARTUP COMPLETE'), findsOneWidget);
      expect(selfTestStarts, 1);

      // Polling must stop after completion and rebuilds must not restart self-test
      final pollsAtDone = statusPollsAfterComplete;
      await tester.pump(const Duration(milliseconds: 900));
      expect(statusPollsAfterComplete, pollsAtDone);
      expect(selfTestStarts, 1);

      // Self-test timeout reports which motor failed and stops polling
      selfTestStarts = 0;
      completed = false;
      simulateTimeout = true;
      pollStep = 0;
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: robot),
            ChangeNotifierProvider.value(value: esp32),
            ChangeNotifierProvider.value(value: present),
          ],
          child: const MaterialApp(
            home: StartupSelfTestScreen(key: ValueKey('timeout_test')),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));
      await tester.pump(const Duration(milliseconds: 320));
      expect(
        find.textContaining('J2 Shoulder failed: test_timeout'),
        findsOneWidget,
      );

      // Firmware source checks for per-joint check, timeout, state names, and idle write guard
      final ino = File(
        'firmware/micro_robot_esp32/micro_robot_esp32.ino',
      ).readAsStringSync();
      final config = File(
        'firmware/micro_robot_esp32/config.h',
      ).readAsStringSync();

      expect(config.contains('DEFAULT_SELF_TEST_DELTA    = 3'), isTrue);
      expect(ino.contains('bool isJointAtTarget(int index)'), isTrue);
      expect(ino.contains('SELF_TEST_PHASE_TIMEOUT_MS = 5000'), isTrue);
      expect(ino.contains('"testing_base"'), isTrue);
      expect(ino.contains('"testing_shoulder"'), isTrue);
      expect(ino.contains('"testing_elbow"'), isTrue);
      expect(ino.contains('"testing_gripper"'), isTrue);
      expect(ino.contains('if (jointMoved && servoAttached[i])'), isTrue);
      expect(ino.contains('if (type == "stop")'), isTrue);
      expect(ino.contains('doc.containsKey("motors")'), isTrue);
      expect(ino.contains('targetAngle[i] = currentAngle[i];'), isTrue);
    },
  );

  test(
    'Dedicated STOP API: in-flight Elbow commands cannot override stop',
    () async {
      SharedPreferences.setMockInitialValues({});
      final sentPayloads = <Map<String, dynamic>>[];
      final gates = <Completer<http.Response>>[];

      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == '/status') {
          return http.Response(
            jsonEncode({
              'online': true,
              'device': 'Micro Robot',
              'ip': '192.168.4.1',
              'servo_count': 4,
              'hardware_connected': false,
              'servo_output_enabled': true,
              'emergency_stop': false,
            }),
            200,
          );
        }
        sentPayloads.add(jsonDecode(request.body) as Map<String, dynamic>);
        final gate = Completer<http.Response>();
        gates.add(gate);
        return gate.future;
      });

      final esp32 = Esp32Service(client: client);
      await esp32.connect();

      // In-flight Elbow movement cannot be overtaken by queued step, and stop executes last
      final elbow1 = esp32.sendElbowCommand({
        'type': 'servo',
        'motor': 'J3',
        'angle': 100,
        'speed': 50,
      });
      await Future<void>.delayed(Duration.zero);
      final elbow2 = esp32.sendElbowCommand({
        'type': 'servo',
        'motor': 'J3',
        'angle': 110,
        'speed': 50,
      });
      final stopJ3 = esp32.stopMotor('J3');

      gates[0].complete(
        http.Response(
          jsonEncode({'ok': true, 'accepted': true, 'executed': true}),
          200,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(sentPayloads.length, 2);
      expect(sentPayloads.last['type'], 'stop');
      expect(sentPayloads.last['motor'], 'J3');

      gates[1].complete(
        http.Response(
          jsonEncode({'ok': true, 'accepted': true, 'executed': true}),
          200,
        ),
      );
      expect((await elbow2).errorCode, 'superseded_by_release');
      expect((await stopJ3).success, isTrue);
      expect((await elbow1).success, isTrue);
    },
  );

  testWidgets(
    'Dedicated STOP API: failed stop shows feedback and Demo Mode sends no HTTP stops',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final sentPayloads = <Map<String, dynamic>>[];
      bool failNextStop = false;

      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == '/status') {
          return http.Response(
            jsonEncode({
              'online': true,
              'device': 'Micro Robot',
              'ip': '192.168.4.1',
              'servo_count': 4,
              'hardware_connected': false,
              'servo_output_enabled': true,
              'emergency_stop': false,
            }),
            200,
          );
        }
        final decoded = jsonDecode(request.body) as Map<String, dynamic>;
        sentPayloads.add(decoded);
        if (failNextStop && decoded['type'] == 'stop') {
          return http.Response(
            jsonEncode({'ok': false, 'message': 'Stop failed on ESP32'}),
            400,
          );
        }
        return http.Response(
          jsonEncode({'ok': true, 'accepted': true, 'executed': true}),
          200,
        );
      });

      final esp32 = Esp32Service(client: client);
      await esp32.connect();

      // 1. Demo Mode sends zero HTTP stop requests on joystick/elbow release
      sentPayloads.clear();
      final robot = RobotProvider(); // defaults to Demo Mode
      final present = PresentService();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: robot),
            ChangeNotifierProvider.value(value: esp32),
            ChangeNotifierProvider.value(value: present),
          ],
          child: MaterialApp(
            home: Scaffold(body: JoystickScreen(onExit: () {})),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final joystickFinder = find.byKey(const ValueKey('joystick_primary'));
      final demoGesture = await tester.startGesture(
        tester.getCenter(joystickFinder) + const Offset(30, -20),
      );
      await tester.pump();
      await demoGesture.up();
      await tester.pump();
      expect(sentPayloads, isEmpty);

      // 2. Failed stop request in Manual Mode surfaces error feedback
      await robot.setMode(RobotMode.manual);
      await tester.pump();
      failNextStop = true;
      final manualGesture = await tester.startGesture(
        tester.getCenter(joystickFinder) + const Offset(30, -20),
      );
      await tester.pump();
      await manualGesture.up();
      await tester.pumpAndSettle();
      expect(find.text('Stop failed on ESP32'), findsOneWidget);
    },
  );

  testWidgets(
    'Screen navigation and Elbow Bend release immediately stop active J1, J2, and J3 movement',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final sentPayloads = <Map<String, dynamic>>[];

      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == '/status') {
          return http.Response(
            jsonEncode({
              'online': true,
              'device': 'Micro Robot',
              'ip': '192.168.4.1',
              'servo_count': 4,
              'hardware_connected': false,
              'servo_output_enabled': true,
              'emergency_stop': false,
            }),
            200,
          );
        }
        sentPayloads.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response(
          jsonEncode({'ok': true, 'accepted': true, 'executed': true}),
          200,
        );
      });

      final robot = RobotProvider();
      await robot.setMode(RobotMode.manual);
      final esp32 = Esp32Service(client: client);
      await esp32.connect();
      final present = PresentService();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: robot),
            ChangeNotifierProvider.value(value: esp32),
            ChangeNotifierProvider.value(value: present),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => Scaffold(
                        body: JoystickScreen(
                          onExit: () => Navigator.of(context).pop(),
                        ),
                      ),
                    ),
                  );
                },
                child: const Text('OPEN CONTROL'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('OPEN CONTROL'));
      await tester.pumpAndSettle();

      // 1. Hold Elbow BEND and release (up) -> sends stop for J3
      final bendBtn = find.byKey(const ValueKey('elbow_bend_button'));
      final bendGesture = await tester.startGesture(tester.getCenter(bendBtn));
      await tester.pump(const Duration(milliseconds: 180));
      await bendGesture.up();
      await tester.pump();
      expect(sentPayloads.last['type'], 'stop');
      expect(sentPayloads.last['motor'], 'J3');

      // 2. Hold joystick and navigate away -> deactivate cancels heartbeat and stops J1/J2
      sentPayloads.clear();
      final joystickFinder = find.byKey(const ValueKey('joystick_primary'));
      final navGesture = await tester.startGesture(
        tester.getCenter(joystickFinder) + const Offset(30, -20),
      );
      await tester.pump();

      // Pop route while joystick is still held
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      navigator.pop();
      await tester.pumpAndSettle();

      expect(
        sentPayloads.any(
          (p) =>
              p['type'] == 'stop' &&
              p['motors'] is List &&
              (p['motors'] as List).contains('J1') &&
              (p['motors'] as List).contains('J2'),
        ),
        isTrue,
      );
      await navGesture.up();
    },
  );

  test(
    'Movement commands arriving while STOP HTTP request is in flight cannot execute after STOP',
    () async {
      SharedPreferences.setMockInitialValues({});
      final sentPayloads = <Map<String, dynamic>>[];
      final gates = <Completer<http.Response>>[];

      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == '/status') {
          return http.Response(
            jsonEncode({
              'online': true,
              'device': 'Micro Robot',
              'ip': '192.168.4.1',
              'servo_count': 4,
              'hardware_connected': false,
              'servo_output_enabled': true,
              'emergency_stop': false,
            }),
            200,
          );
        }
        sentPayloads.add(jsonDecode(request.body) as Map<String, dynamic>);
        final gate = Completer<http.Response>();
        gates.add(gate);
        return gate.future;
      });

      final esp32 = Esp32Service(client: client);
      await esp32.connect();

      // 1. Joystick STOP in-flight blocks late joystick movement
      final stopJoyFuture = esp32.stopMotors(const ['J1', 'J2']);
      await Future<void>.delayed(Duration.zero);
      expect(sentPayloads.length, 1);
      expect(sentPayloads.last['type'], 'stop');

      final lateJoyMove = await esp32.sendJoystickCommand({
        'type': 'joystick',
        'x': 0.8,
        'y': 0.0,
        'speed': 50,
      });
      expect(lateJoyMove.errorCode, 'superseded_by_release');

      gates[0].complete(
        http.Response(
          jsonEncode({'ok': true, 'accepted': true, 'executed': true}),
          200,
        ),
      );
      expect((await stopJoyFuture).success, isTrue);
      expect(sentPayloads.length, 1);

      // 2. Elbow STOP in-flight blocks late Elbow movement
      final stopElbowFuture = esp32.stopMotor('J3');
      await Future<void>.delayed(Duration.zero);
      expect(sentPayloads.length, 2);
      expect(sentPayloads.last['type'], 'stop');
      expect(sentPayloads.last['motor'], 'J3');

      final lateElbowMove = await esp32.sendElbowCommand({
        'type': 'servo',
        'motor': 'J3',
        'angle': 115,
        'speed': 50,
      });
      expect(lateElbowMove.errorCode, 'superseded_by_release');

      gates[1].complete(
        http.Response(
          jsonEncode({'ok': true, 'accepted': true, 'executed': true}),
          200,
        ),
      );
      expect((await stopElbowFuture).success, isTrue);
      expect(sentPayloads.length, 2);
    },
  );

  test(
    'Queued STOP completers resolve cleanly if ESP32 disconnects mid-flight',
    () async {
      SharedPreferences.setMockInitialValues({});
      final gates = <Completer<http.Response>>[];

      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == '/status') {
          return http.Response(
            jsonEncode({
              'online': true,
              'device': 'Micro Robot',
              'ip': '192.168.4.1',
              'servo_count': 4,
              'hardware_connected': false,
              'servo_output_enabled': true,
              'emergency_stop': false,
            }),
            200,
          );
        }
        final gate = Completer<http.Response>();
        gates.add(gate);
        return gate.future;
      });

      final esp32 = Esp32Service(client: client);
      await esp32.connect();

      final joyMove = esp32.sendJoystickCommand({
        'type': 'joystick',
        'x': 0.8,
        'y': 0.0,
        'speed': 50,
      });
      await Future<void>.delayed(Duration.zero);

      final stopJoy = esp32.stopMotors(const ['J1', 'J2']);

      // Simulate HTTP 500 dropping connection on the in-flight movement.
      gates[0].complete(http.Response('Server Error', 500));

      expect((await joyMove).success, isFalse);
      final stopJoyResult = await stopJoy;
      expect(stopJoyResult.success, isFalse);
      expect(stopJoyResult.errorCode, 'not_connected');

      // Reconnect and verify the same for Elbow queue.
      await esp32.connect();
      final elbowMove = esp32.sendElbowCommand({
        'type': 'servo',
        'motor': 'J3',
        'angle': 115,
        'speed': 50,
      });
      await Future<void>.delayed(Duration.zero);

      final stopElbow = esp32.stopMotor('J3');
      gates[1].complete(http.Response('Server Error', 500));

      expect((await elbowMove).success, isFalse);
      final stopElbowResult = await stopElbow;
      expect(stopElbowResult.success, isFalse);
      expect(stopElbowResult.errorCode, 'not_connected');
    },
  );
}
