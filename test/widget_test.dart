import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:micro_robot/main.dart';
import 'package:micro_robot/providers/robot_provider.dart';
import 'package:micro_robot/screens/joystick_screen.dart';
import 'package:micro_robot/screens/presets_screen.dart';
import 'package:micro_robot/screens/servo_screen.dart';
import 'package:micro_robot/services/esp32_service.dart';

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

  test('RobotProvider defaults to demo mode and persists mode changes', () async {
    SharedPreferences.setMockInitialValues({});

    final provider1 = RobotProvider();
    await Future<void>.delayed(Duration.zero);
    expect(provider1.mode, RobotMode.demo);

    await provider1.setMode(RobotMode.manual);
    expect(provider1.mode, RobotMode.manual);

    // Simulate app restart with a new provider instance
    final provider2 = RobotProvider();
    await Future<void>.delayed(Duration.zero);
    expect(provider2.mode, RobotMode.manual);

    await provider2.setMode(RobotMode.preset);
    final provider3 = RobotProvider();
    await Future<void>.delayed(Duration.zero);
    expect(provider3.mode, RobotMode.preset);
  });

  test('Emergency stop locks controls and persists across mode switches', () async {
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

    // Switching modes must NOT clear Emergency Stop
    await robot.setMode(RobotMode.manual);
    expect(robot.emergencyStopped, true);
    expect(robot.canUseJoystick, false);
    expect(robot.canUseServos, false);

    await robot.setMode(RobotMode.preset);
    expect(robot.emergencyStopped, true);
    expect(robot.canUsePresets, false);

    // Only explicit resume unlocks
    robot.resumeControls();
    expect(robot.emergencyStopped, false);
    expect(robot.canUsePresets, true);
    expect(robot.canUseJoystick, false); // still locked because mode is preset
  });

  testWidgets('Mode restrictions are enforced on Joystick, Servo, and Presets screens',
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

    // 1. Demo mode: all three screens show DEMO MODE indicator and controls enabled
    await tester.pumpWidget(wrap(const ServoScreen()));
    expect(find.textContaining('DEMO MODE'), findsOneWidget);

    await tester.pumpWidget(wrap(const PresetsScreen()));
    expect(find.textContaining('DEMO MODE'), findsOneWidget);

    // 2. Preset mode: Joystick & Servo sliders disabled
    await robot.setMode(RobotMode.preset);
    await tester.pumpWidget(wrap(JoystickScreen(onExit: () {})));
    expect(find.text('PRESET MODE · JOYSTICK LOCKED'), findsOneWidget);

    await tester.pumpWidget(wrap(const ServoScreen()));
    expect(find.textContaining('Individual servo sliders are locked'), findsOneWidget);
    final slider = tester.widget<Slider>(find.byType(Slider).first);
    expect(slider.onChanged, isNull);

    // 3. Manual mode: Presets disabled, Servo sliders enabled
    await robot.setMode(RobotMode.manual);
    await tester.pumpWidget(wrap(const PresetsScreen()));
    expect(find.textContaining('Preset controls are disabled'), findsOneWidget);
    final applyBtn = tester.widget<OutlinedButton>(find.byType(OutlinedButton).first);
    expect(applyBtn.onPressed, isNull);

    await tester.pumpWidget(wrap(const ServoScreen()));
    final enabledSlider = tester.widget<Slider>(find.byType(Slider).first);
    expect(enabledSlider.onChanged, isNotNull);
  });
}
