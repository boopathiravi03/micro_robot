# Micro Robot – 3DOF Smart Robotic Arm Controller

Flutter mobile controller and ESP32-WROOM HTTP firmware for the **Micro Robot 3DOF Smart Robotic Arm** (`4 × SG90` positional servos).

## Robot Configuration (3DOF + Gripper)

| ID | Joint / Actuator | Servo Model | GPIO | Safe Angle Range | Role |
|---|---|---|---|---|---|
| **J1** | Base | SG90 | `13` | `35°–145°` | Base rotation |
| **J2** | Shoulder | SG90 | `14` | `55°–125°` | Shoulder elevation |
| **J3** | Elbow | SG90 | `25` | `55°–125°` | Forearm extension/bend |
| **G1** | Gripper | SG90 | `26` | `70°–115°` | Independent open/close/stop |

*(There is no 4th wrist joint in this 3DOF mechanical design. SG90 has no position feedback sensor; `/status` reports software-commanded targets.)*

## Implemented Software Features

- **Animated Intro Screen** ([intro_screen.dart](lib/screens/intro_screen.dart)): Robotic arm background video with typing title reveal and transition to the dashboard.
- **Dashboard & Startup Self-Test** ([main.dart](lib/main.dart), [startup_self_test_screen.dart](lib/screens/startup_self_test_screen.dart)): Live ESP32 connection status, `hardware_connected` awareness, IP readout, Emergency Stop status, and **START ROBOT** sequential `J1 → J2 → J3 → G1` self-test (`±3°`, `250 ms` dwell).
- **Operating Modes** ([robot_provider.dart](lib/providers/robot_provider.dart)):
  - **Demo Mode** (default): Simulated local control; never sends HTTP `/control` commands.
  - **Manual Mode**: Live joystick, elbow hold, gripper toggle, and joint sliders gated by ESP32 connection and Emergency Stop.
  - **Preset Mode**: Built-in/custom presets and **PRESENT** sequence execution.
- **Flat 3DOF Landscape Control** ([joystick_screen.dart](lib/screens/joystick_screen.dart)): Primary `J1`/`J2` joystick with serialized latest-value-wins queue and `150 ms` active-hold heartbeat, `J3` `EXTEND`/`BEND` press-and-hold controls, `SPEED` slider (`10–100%`), animated `G1` Gripper toggle, **PRESENT** background recording toggle, and **EMERGENCY STOP / RESUME CONTROLS**.
- **ESP32 Communication & Android Wi-Fi Binding** ([esp32_service.dart](lib/services/esp32_service.dart), [MainActivity.kt](android/app/src/main/kotlin/com/example/micro_robot/MainActivity.kt)): `GET /status` JSON validation, `POST /control` protocol handling, and Android `ConnectivityManager.bindProcessToNetwork` for no-internet SoftAP routing (`192.168.4.1`).
- **ESP32 Firmware** ([micro_robot_esp32.ino](firmware/micro_robot_esp32/micro_robot_esp32.ino), [config.h](firmware/micro_robot_esp32/config.h)): `ENABLE_SERVO_OUTPUT = true`, non-blocking `20 ms` motion loop, `400 ms` joystick timeout safety, sequential startup self-test, and `Preferences`-persisted Emergency Stop.

## ESP32 Upload Instructions (Arduino IDE)

1. Install **ESP32** board support package, **ESP32Servo**, and **ArduinoJson** (v6 compatible) in Arduino IDE.
2. Open `firmware/micro_robot_esp32/micro_robot_esp32.ino` (with `config.h` in the same folder).
3. Select board **ESP32 Dev Module**, upload speed `115200` (or `921600`), and click **Upload**.
4. Open Serial Monitor at `115200` baud to verify AP startup (`MicroRobot`, `192.168.4.1`).

## Flutter APK Build & Verification Commands

```bash
dart format .
flutter analyze
flutter test
flutter build apk --debug
```

Debug APK output path: `build/app/outputs/flutter-apk/app-debug.apk`.
