import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:micro_robot/main.dart';
import 'package:micro_robot/providers/robot_provider.dart';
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
}
