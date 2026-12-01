# Micro Robot 3DOF – Software-to-Hardware Handover Guide

This document provides everything required by the Hardware Department to compile/upload the ESP32 firmware, wire external servo power safely, verify GPIO pinouts, and transition from dry-run mode to physical servo testing.

---

## 1. ESP32 Firmware Setup & Arduino IDE Upload Steps

1. Open **Arduino IDE (2.x recommended)**.
2. Install the **ESP32 Arduino Core** (`esp32` by Espressif Systems) via **Tools → Board → Boards Manager**.
3. Install the required libraries (see Section 2).
4. Open `firmware/micro_robot_esp32/micro_robot_esp32.ino` (which loads `config.h` in the same folder).
5. Select **Board**: `ESP32 Dev Module`.
6. Connect the ESP32-WROOM DevKit via USB and select the active **Port** (`COMx` / `/dev/ttyUSBx`).
7. **Before connecting any servos**, verify `ENABLE_PHYSICAL_SERVOS` in `config.h` is `false`.
8. Click **Verify / Compile**, then **Upload**.
9. Open **Serial Monitor** at `115200` baud and confirm `Micro Robot ESP32 HTTP Server started.` appears.
10. Connect a phone or computer to Wi-Fi SSID **`MicroRobot`** (Password: **`MicroRobot@2026`**) and verify `http://192.168.4.1/status` returns `200 OK` with `"hardware_connected": false`.

---

## 2. Arduino Library Installation Guide

Install via **Arduino IDE → Sketch → Include Library → Manage Libraries**:

| Library | Purpose | Required When |
|---|---|---|
| **ArduinoJson** (v6.x or v7.x by Benoit Blanchon) | Strict JSON parsing and serialization for `/status` and `/control` | Always |
| **ESP32Servo** (by Kevin Harrington / John K. Bennett) | 50 Hz LEDC servo PWM control compatible with ESP32 Arduino Core 2.x/3.x | Required when `ENABLE_PHYSICAL_SERVOS` is set to `true` |

---

## 3. GPIO Configuration Table (Pending Hardware Verification)

Edit `firmware/micro_robot_esp32/config.h` after verifying physical wiring on your ESP32-WROOM board:

| Actuator | Joint | Servo Model | Config Constant | Current Value | Candidate Safe ESP32-WROOM GPIOs |
|---|---|---|---|---|---|
| **J1** | Base | MG996R | `PIN_J1_BASE` | `-1` (unassigned) | `13, 14, 25, 26, 27, 32, 33` |
| **J2** | Shoulder | MG996R | `PIN_J2_SHOULDER` | `-1` (unassigned) | `13, 14, 25, 26, 27, 32, 33` |
| **J3** | Elbow | MG996R | `PIN_J3_ELBOW` | `-1` (unassigned) | `13, 14, 25, 26, 27, 32, 33` |
| **G1** | Gripper | MG90S | `PIN_G1_GRIPPER` | `-1` (unassigned) | `13, 14, 25, 26, 27, 32, 33` |

> **Do NOT assign**:
> - `GPIO 6–11` (internal SPI flash)
> - `GPIO 34, 35, 36, 39` (input-only, no PWM output)
> - Strapping pins (`GPIO 0, 2, 12, 15`) if externally loaded during boot.

Other configurable constants in `config.h`:
- `SERVO_PWM_FREQ_HZ`: `50`
- `SERVO_MIN_PULSE_US` / `SERVO_MAX_PULSE_US`: `500` / `2500`
- `JOINT_CONFIGS`: `minAngle`, `maxAngle`, `safeStartupAngle`, `inverted`
- `MIN_SPEED_PERCENT` / `MAX_SPEED_PERCENT`: `10` / `100`

---

## 4. Hardware Wiring & External Power Requirements

> **CRITICAL SAFETY WARNING**:
> - **NEVER** power `MG996R` servos from the ESP32 `3.3V` or onboard `5V / VIN` pin. `MG996R` stall currents (`~2.0–2.5 A` each) will brown out or permanently damage the ESP32.
> - **Software Emergency Stop is NOT a substitute for physical power isolation.** Always include a physical power switch / inline fuse on the servo power rail during testing.

1. **Servo Power Rail**: Use a dedicated regulated **5V–6V DC power supply** rated for **≥ 5A–10A** continuous/peak.
2. **Common Ground**: Connect **Servo PSU GND** and **ESP32 GND** together at a single common ground bus.
3. **Decoupling**: Place a `470 µF – 1000 µF` electrolytic capacitor across `+5V/+6V` and `GND` near the servo power distribution rail.
4. **ESP32 Power**: Power the ESP32-WROOM separately via USB or a clean `5V` supply.

---

## 5. HTTP API Protocol Documentation

Base URL: `http://192.168.4.1` (Port `80`, SoftAP `MicroRobot`)

### `GET /`
Returns plain-text server confirmation (`200 OK`).

### `GET /status`
Returns JSON device and hardware readiness state (`200 OK`):
```json
{
  "device": "Micro Robot ESP32",
  "status": "online",
  "wifi": "connected",
  "ip": "192.168.4.1",
  "mode": "manual",
  "servo_count": 4,
  "hardware_connected": false
}
```

### `POST /control`

Unified response fields:
- `ok`: `true` when accepted/completed, `false` when rejected.
- `accepted`: `true` if command syntax and safety validation passed.
- `executed`: `true` only when physical PWM output was actually written (`false` in dry-run).
- `dry_run`: `true` when `hardware_connected == false`.
- `error`: Machine-readable error code when `ok == false`.

#### Supported Commands

1. **`servo`** (J1, J2, J3, G1):
   ```json
   {"type": "servo", "motor": "J3", "servo": "Elbow", "angle": 96, "speed": 60}
   ```
2. **`joystick`** (Base J1 + Shoulder J2 normalized `[-1.0, 1.0]`):
   ```json
   {"type": "joystick", "x": 0.45, "y": -0.30, "base": 0.45, "shoulder": -0.30, "speed": 80}
   ```
3. **`gripper`** (`OPEN` | `CLOSE` | `STOP`):
   ```json
   {"type": "gripper", "actuator": "G1", "action": "OPEN", "open": true}
   ```
4. **`emergency_stop`** (`200 OK`, latches E-stop and detaches PWM):
   ```json
   {"type": "emergency_stop"}
   ```
   Response:
   ```json
   {"ok": true, "accepted": true, "executed": false, "dry_run": true, "type": "emergency_stop", "emergency_stopped": true, "hardware_connected": false, "message": "Emergency Stop latched. Software E-stop is not a substitute for physical power isolation."}
   ```
5. **`clear_emergency_stop`** (`200 OK`, explicit safe recovery without moving joints):
   ```json
   {"type": "clear_emergency_stop"}
   ```
6. **`reset`** (rejected with `423` if E-stop active; never jumps joints to `90°`):
   ```json
   {"type": "reset"}
   ```

#### Error Status Codes
- `400 Bad Request`: `invalid_json`, `unknown_type`, `unknown_actuator`, `invalid_angle`, `angle_out_of_limits`, `invalid_speed`, `invalid_joystick_payload`, `invalid_joystick_range`, `invalid_gripper_action`
- `409 Conflict`: `hardware_not_connected` (command is valid, `accepted: true`, `executed: false`, ESP32 remains connected)
- `423 Locked`: `emergency_stop_active`

---

## 6. Android Application Installation Guide

1. Ensure Flutter SDK (`3.x`) is installed.
2. Run:
   ```bash
   flutter pub get
   flutter build apk --debug
   ```
3. Install the generated APK on Android:
   - **APK Path**: `build/app/outputs/flutter-apk/app-debug.apk`
   - Or run `adb install -r build/app/outputs/flutter-apk/app-debug.apk`.
4. Connect the Android phone to Wi-Fi **`MicroRobot`** (`MicroRobot@2026`). Even if Mobile Data is on and Android warns "No internet", the app binds socket traffic to Wi-Fi for `192.168.4.1`.

---

## 7. Hardware Department Handover Checklist

- [ ] Inspect ESP32-WROOM pinout and assign `PIN_J1_BASE`, `PIN_J2_SHOULDER`, `PIN_J3_ELBOW`, `PIN_G1_GRIPPER` in `config.h`.
- [ ] Wire external 5V–6V (≥ 5A) servo PSU + common GND + decoupling capacitor + physical E-stop/power cutoff switch.
- [ ] Flash firmware first with `ENABLE_PHYSICAL_SERVOS = false` and confirm `GET /status` + dry-run `POST /control` responses.
- [ ] Remove all servo horns/linkages before enabling `ENABLE_PHYSICAL_SERVOS = true`.
- [ ] Test `G1` (`MG90S`) first, then `J1`, `J2`, `J3` (`MG996R`) individually.
- [ ] Complete **4/4 Calibration** (`minLimit`, `maxLimit`, `logicalCenter`) in the Flutter app before attaching mechanical arm links.
- [ ] Verify Emergency Stop cuts PWM immediately and physical power switch isolates servo rail.

---

## 8. Known Limitations & Pending Physical Verification

- **No Physical Position Sensors**: Displayed joint angles (`Base`, `Shoulder`, `Elbow`, `Gripper`) are commanded setpoints, not closed-loop encoder/potentiometer measurements.
- **ESP32 Firmware Not Compiled/Flashed Here**: Arduino CLI / PlatformIO is not installed in the software build environment; firmware compilation, upload, and live physical servo testing are pending on the hardware bench.
- **GPIO Pins & Direction Inversion**: `PIN_*` constants are `-1` and `inverted = false` by default until verified on the assembled 3DOF mechanism.
