# Micro Robot – 3DOF Smart Robotic Arm Controller

Flutter mobile controller and ESP32-WROOM HTTP firmware for the **Micro Robot 3DOF Smart Robotic Arm**.

## Robot Configuration (3DOF + Gripper)

| ID | Joint / Actuator | Servo Model | GPIO | Role |
|---|---|---|---|---|
| **J1** | Base | SG90 | `13` | Base rotation |
| **J2** | Shoulder | SG90 | `14` | Shoulder elevation |
| **J3** | Elbow | SG90 | `25` | Forearm extension/bend |
| **G1** | Gripper | SG90 | `26` | Independent open/close/stop |

*(There is no 4th wrist joint in this 3DOF mechanical design.)*

## Implemented Software Features

- **Animated Intro Screen** ([intro_screen.dart](lib/screens/intro_screen.dart)): Robotic arm background video with typing title reveal and smooth transition to the dashboard.
- **Dashboard & System Check** ([main.dart](lib/main.dart)): Live ESP32 connection status, `hardware_connected` awareness, IP readout, last connected timestamp, calibration progress (`0/4`–`4/4`), Emergency Stop status, and **START ROBOT** non-motion preflight check.
- **Operating Modes** ([robot_provider.dart](lib/providers/robot_provider.dart)):
  - **Demo Mode** (default): Simulated local control; never sends HTTP `/control` commands.
  - **Manual Mode**: Live joystick, elbow hold, gripper toggle, and joint sliders gated by ESP32 connection, `4/4` calibration, and Emergency Stop.
  - **Preset Mode**: Built-in/custom presets and **PRESENT** sequence execution.
- **Flat 3DOF Landscape Control** ([joystick_screen.dart](lib/screens/joystick_screen.dart)): Primary `J1`/`J2` joystick, `J3` `EXTEND`/`BEND` press-and-hold controls, `SPEED` slider (`10–100%`), animated `G1` Gripper toggle, **PRESENT** background recording toggle, and **EMERGENCY STOP**.
- **PRESENT Recording & Playback** ([present_service.dart](lib/services/present_service.dart), [presets_screen.dart](lib/screens/presets_screen.dart)): Background recording of accepted commands with timing, `SAVE PRESENT` dialog, persistent storage (`SharedPreferences`), `PLAY ONCE`, `REPEAT N TIMES`, `CONTINUOUS`, `STOP PRESENT`, `RENAME`, and `DELETE`.
- **ESP32 Communication & Android Wi-Fi Binding** ([esp32_service.dart](lib/services/esp32_service.dart), [MainActivity.kt](android/app/src/main/kotlin/com/example/micro_robot/MainActivity.kt)): `GET /status` JSON validation, `POST /control` protocol handling (`200`, `4xx` logical/safety rejections without dropping Wi-Fi state, `5xx`/timeout disconnect), and Android `ConnectivityManager.bindProcessToNetwork` for no-internet SoftAP routing.
- **ESP32 Firmware** ([micro_robot_esp32.ino](firmware/micro_robot_esp32/micro_robot_esp32.ino), [config.h](firmware/micro_robot_esp32/config.h)): Modular Arduino sketch with `ENABLE_PHYSICAL_SERVOS = false` dry-run safety gate, strict JSON validation, and pending GPIO configuration.

## Handover & Technical Documentation

See **[docs/HANDOVER_GUIDE.md](docs/HANDOVER_GUIDE.md)** for complete hardware-department handover instructions:
- ESP32 firmware setup & Arduino IDE upload steps
- Required Arduino libraries (`ArduinoJson`, `ESP32Servo`)
- GPIO configuration table (pending hardware verification)
- External power & common ground wiring requirements
- Complete HTTP API protocol (`GET /`, `GET /status`, `POST /control`)
- Android APK build & installation guide
- Hardware department checklist & known limitations

## Quick Verification Commands

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

Debug APK output path: `build/app/outputs/flutter-apk/app-debug.apk`.
