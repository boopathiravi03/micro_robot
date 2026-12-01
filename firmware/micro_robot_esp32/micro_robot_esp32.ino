#include <WiFi.h>
#include <WebServer.h>
#include <ArduinoJson.h>
#include <Preferences.h>
#include "config.h"

#if SERVO_OUTPUT_ENABLED
  #include <ESP32Servo.h>
#endif

// ============================================================================
// Micro Robot 3DOF – ESP32-WROOM HTTP Control Firmware
//
// Features:
// - SoftAP MicroRobot / MicroRobot@2026 at 192.168.4.1:80
// - Persistent per-channel manual verification in ESP32 Preferences
// - Individual servo_test (80-100 deg conservative sweep on 1 channel only)
// - Explicit servo_verify (verified=true/false) & servo_verify_clear_all
// - SG90 has no electrical connection sensor: hardware_connected stays false
// ============================================================================

static const IPAddress AP_IP(AP_IP_ADDR);
static const IPAddress AP_GATEWAY(AP_GATEWAY_ADDR);
static const IPAddress AP_SUBNET(AP_SUBNET_MASK);

WebServer server(HTTP_PORT);
Preferences prefs;

static bool emergencyStopped = false;
static bool servoVerified[SERVO_COUNT] = {false, false, false, false};
static uint32_t lastTestedMs[SERVO_COUNT] = {0, 0, 0, 0};
static float commandedAngles[SERVO_COUNT] = {90.0f, 90.0f, 90.0f, 90.0f};
static float targetAngles[SERVO_COUNT]    = {90.0f, 90.0f, 90.0f, 90.0f};
static int activeSpeedPercent = DEFAULT_SPEED_PCT;

#if SERVO_OUTPUT_ENABLED
static Servo servos[SERVO_COUNT];
#endif

bool isChannelConfigured(int idx) {
  return idx >= 0 && idx < SERVO_COUNT && JOINT_CONFIGS[idx].gpioPin >= 0;
}

bool isOutputEnabled() {
#if SERVO_OUTPUT_ENABLED
  return true;
#else
  return false;
#endif
}

// SG90 3-wire servos do not provide physical connection feedback.
bool isHardwareConnected() {
  return false;
}

int countVerifiedServos() {
  int count = 0;
  for (int i = 0; i < SERVO_COUNT; i++) {
    if (servoVerified[i]) count++;
  }
  return count;
}

void loadVerificationState() {
  prefs.begin("micro_robot", true);
  for (int i = 0; i < SERVO_COUNT; i++) {
    String verKey = String("ver_") + JOINT_CONFIGS[i].motorId;
    String tsKey = String("ts_") + JOINT_CONFIGS[i].motorId;
    servoVerified[i] = prefs.getBool(verKey.c_str(), false);
    lastTestedMs[i] = prefs.getULong(tsKey.c_str(), 0);
  }
  prefs.end();
}

void saveChannelVerification(int idx, bool verified) {
  if (idx < 0 || idx >= SERVO_COUNT) return;
  servoVerified[idx] = verified;
  if (!verified) {
    lastTestedMs[idx] = 0;
  }
  prefs.begin("micro_robot", false);
  String verKey = String("ver_") + JOINT_CONFIGS[idx].motorId;
  String tsKey = String("ts_") + JOINT_CONFIGS[idx].motorId;
  prefs.putBool(verKey.c_str(), servoVerified[idx]);
  prefs.putULong(tsKey.c_str(), lastTestedMs[idx]);
  prefs.end();
}

void clearAllVerifications() {
  prefs.begin("micro_robot", false);
  for (int i = 0; i < SERVO_COUNT; i++) {
    servoVerified[i] = false;
    lastTestedMs[i] = 0;
    String verKey = String("ver_") + JOINT_CONFIGS[i].motorId;
    String tsKey = String("ts_") + JOINT_CONFIGS[i].motorId;
    prefs.putBool(verKey.c_str(), false);
    prefs.putULong(tsKey.c_str(), 0);
  }
  prefs.end();
}

void detachAllServos() {
#if SERVO_OUTPUT_ENABLED
  for (int i = 0; i < SERVO_COUNT; i++) {
    if (servos[i].attached()) {
      servos[i].detach();
    }
  }
#endif
}

void sendJsonResponse(int statusCode, JsonDocument& doc) {
  String out;
  serializeJson(doc, out);
  server.send(statusCode, "application/json", out);
}

void sendErrorResponse(
  int statusCode,
  const char* errorCode,
  const char* message,
  bool accepted = false
) {
  StaticJsonDocument<512> doc;
  doc["ok"] = false;
  doc["accepted"] = accepted;
  doc["executed"] = false;
  doc["dry_run"] = !isOutputEnabled();
  doc["error"] = errorCode;
  doc["message"] = message;
  doc["hardware_connected"] = isHardwareConnected();
  doc["emergency_stopped"] = emergencyStopped;
  sendJsonResponse(statusCode, doc);
}

int findJointIndex(const char* motorId, const char* jointKey) {
  const bool hasMotor = (motorId != nullptr && strlen(motorId) > 0);
  const bool hasKey = (jointKey != nullptr && strlen(jointKey) > 0);
  if (!hasMotor && !hasKey) return -1;

  for (int i = 0; i < SERVO_COUNT; i++) {
    const bool motorMatches =
        !hasMotor || strcmp(JOINT_CONFIGS[i].motorId, motorId) == 0;
    const bool keyMatches =
        !hasKey || strcmp(JOINT_CONFIGS[i].jointKey, jointKey) == 0;
    if (motorMatches && keyMatches) {
      return i;
    }
  }
  return -1;
}

bool isValidSpeed(JsonVariantConst speedVar, int& outSpeed) {
  if (speedVar.isNull()) {
    outSpeed = DEFAULT_SPEED_PCT;
    return true;
  }
  if (!speedVar.is<int>() && !speedVar.is<float>() && !speedVar.is<double>()) {
    return false;
  }
  const float speedVal = speedVar.as<float>();
  if (speedVal < static_cast<float>(MIN_SPEED_PERCENT) ||
      speedVal > static_cast<float>(MAX_SPEED_PERCENT)) {
    return false;
  }
  outSpeed = static_cast<int>(roundf(speedVal));
  return true;
}

float applyDirection(int idx, float angle) {
  if (!JOINT_CONFIGS[idx].inverted) return angle;
  return JOINT_CONFIGS[idx].minAngle +
         (JOINT_CONFIGS[idx].maxAngle - angle);
}

// Preserved GET /
void handleRoot() {
  server.send(
    200,
    "text/plain",
    isOutputEnabled()
      ? "Micro Robot ESP32 HTTP Server Online (Servo Output Enabled)"
      : "Micro Robot ESP32 HTTP Server Online (Servo Output Disabled)"
  );
}

// Preserved & extended GET /status
void handleStatus() {
  StaticJsonDocument<1536> doc;
  doc["online"] = true;
  doc["device"] = "Micro Robot";
  doc["robot"] = "3DOF + Gripper";
  doc["status"] = "online";
  doc["wifi"] = "connected";
  doc["ssid"] = AP_SSID;
  doc["ip"] = "192.168.4.1";
  doc["mode"] = "manual";
  doc["servo_count"] = SERVO_COUNT;
  doc["verified_servo_count"] = countVerifiedServos();
  doc["hardware_connected"] = isHardwareConnected();
  doc["servo_output_enabled"] = isOutputEnabled();
  doc["output_enabled"] = isOutputEnabled();
  doc["emergency_stop"] = emergencyStopped;
  doc["motion_active"] = false;
  doc["self_test_active"] = false;
  doc["self_test_completed"] = false;
  doc["self_test_state"] = "idle";
  doc["self_test_current_servo"] = "";
  doc["self_test_progress"] = 0;

  JsonArray channels = doc.createNestedArray("servo_channels");
  for (int i = 0; i < SERVO_COUNT; i++) {
    JsonObject ch = channels.createNestedObject();
    ch["id"] = JOINT_CONFIGS[i].motorId;
    ch["name"] = JOINT_CONFIGS[i].jointKey;
    ch["model"] = JOINT_CONFIGS[i].servoType;
    ch["gpio"] = JOINT_CONFIGS[i].gpioPin;
    ch["configured"] = isChannelConfigured(i);
    ch["output_enabled"] = isOutputEnabled();
    ch["verified"] = servoVerified[i];
    if (lastTestedMs[i] > 0) {
      ch["last_tested_ms"] = lastTestedMs[i];
    }
  }

  sendJsonResponse(200, doc);
}

void handleEmergencyStopCommand() {
  emergencyStopped = true;
  for (int i = 0; i < SERVO_COUNT; i++) {
    targetAngles[i] = commandedAngles[i];
  }
  detachAllServos();

  StaticJsonDocument<384> doc;
  doc["ok"] = true;
  doc["accepted"] = true;
  doc["executed"] = false;
  doc["dry_run"] = !isOutputEnabled();
  doc["type"] = "emergency_stop";
  doc["emergency_stopped"] = true;
  doc["hardware_connected"] = isHardwareConnected();
  doc["message"] =
      "Emergency Stop latched. Software E-stop is not a substitute for physical power isolation.";
  sendJsonResponse(200, doc);
}

void handleClearEmergencyStopCommand() {
  emergencyStopped = false;

  StaticJsonDocument<384> doc;
  doc["ok"] = true;
  doc["accepted"] = true;
  doc["executed"] = false;
  doc["dry_run"] = !isOutputEnabled();
  doc["type"] = "clear_emergency_stop";
  doc["emergency_stopped"] = false;
  doc["hardware_connected"] = isHardwareConnected();
  doc["message"] = "Emergency Stop cleared. No automatic joint movement performed.";
  sendJsonResponse(200, doc);
}

void handleServoTestCommand(JsonObjectConst root) {
  if (emergencyStopped) {
    sendErrorResponse(
      423,
      "emergency_stop_active",
      "Servo test blocked: Emergency Stop is active."
    );
    return;
  }

  const char* motorId = root["motor"] | "";
  const int idx = findJointIndex(motorId, "");
  if (idx < 0 || strlen(motorId) == 0) {
    sendErrorResponse(
      400,
      "unknown_actuator",
      "servo_test requires 'motor' to be one of J1, J2, J3, or G1."
    );
    return;
  }

  if (!isChannelConfigured(idx)) {
    sendErrorResponse(
      409,
      "channel_not_configured",
      "Selected servo GPIO pin is not configured."
    );
    return;
  }

  if (!isOutputEnabled()) {
    sendErrorResponse(
      409,
      "servo_output_disabled",
      "Servo test output is disabled. Enable SERVO_OUTPUT_ENABLED in config.h after verifying external 5V servo power and common ground."
    );
    return;
  }

#if SERVO_OUTPUT_ENABLED
  // Keep all OTHER servo channels detached during individual testing.
  detachAllServos();

  servos[idx].setPeriodHertz(SERVO_PWM_FREQ_HZ);
  const int ch = servos[idx].attach(
    JOINT_CONFIGS[idx].gpioPin,
    SERVO_MIN_PULSE_US,
    SERVO_MAX_PULSE_US
  );
  if (ch < 0 || !servos[idx].attached()) {
    sendErrorResponse(
      500,
      "servo_attach_failed",
      "Failed to attach 50 Hz PWM output to the selected GPIO pin."
    );
    return;
  }

  // Conservative SG90 test movement around 80-100 degrees; never 0-180.
  const int sweepAngles[4] = {
    TEST_CENTER_ANGLE,
    TEST_MIN_ANGLE,
    TEST_MAX_ANGLE,
    TEST_CENTER_ANGLE,
  };
  for (int step = 0; step < 4; step++) {
    if (emergencyStopped) {
      detachAllServos();
      sendErrorResponse(
        423,
        "emergency_stop_active",
        "Servo test aborted by Emergency Stop."
      );
      return;
    }
    const float phys = applyDirection(idx, static_cast<float>(sweepAngles[step]));
    servos[idx].write(static_cast<int>(roundf(phys)));
    commandedAngles[idx] = static_cast<float>(sweepAngles[step]);
    targetAngles[idx] = commandedAngles[idx];
    delay(TEST_STEP_DELAY_MS);
  }

  // Detach after isolated test; do NOT mark verified automatically.
  servos[idx].detach();
  lastTestedMs[idx] = millis();
  if (servoVerified[idx]) {
    saveChannelVerification(idx, true);
  }

  StaticJsonDocument<384> doc;
  doc["ok"] = true;
  doc["accepted"] = true;
  doc["executed"] = true;
  doc["dry_run"] = false;
  doc["type"] = "servo_test";
  doc["motor"] = JOINT_CONFIGS[idx].motorId;
  doc["gpio"] = JOINT_CONFIGS[idx].gpioPin;
  doc["verified"] = servoVerified[idx];
  doc["last_tested_ms"] = lastTestedMs[idx];
  doc["hardware_connected"] = isHardwareConnected();
  doc["message"] =
      "Conservative 80-100 deg test signal completed. Confirm physical movement manually.";
  sendJsonResponse(200, doc);
#endif
}

void handleServoVerifyCommand(JsonObjectConst root) {
  const char* motorId = root["motor"] | "";
  const int idx = findJointIndex(motorId, "");
  if (idx < 0 || strlen(motorId) == 0) {
    sendErrorResponse(
      400,
      "unknown_actuator",
      "servo_verify requires 'motor' to be one of J1, J2, J3, or G1."
    );
    return;
  }

  if (root["verified"].isNull() || !root["verified"].is<bool>()) {
    sendErrorResponse(
      400,
      "invalid_verified_flag",
      "servo_verify requires boolean 'verified' (true or false)."
    );
    return;
  }

  const bool verified = root["verified"].as<bool>();
  if (verified && lastTestedMs[idx] == 0) {
    lastTestedMs[idx] = millis();
  }
  saveChannelVerification(idx, verified);

  StaticJsonDocument<384> doc;
  doc["ok"] = true;
  doc["accepted"] = true;
  doc["executed"] = false;
  doc["type"] = "servo_verify";
  doc["motor"] = JOINT_CONFIGS[idx].motorId;
  doc["verified"] = servoVerified[idx];
  doc["verified_servo_count"] = countVerifiedServos();
  doc["hardware_connected"] = isHardwareConnected();
  doc["message"] = verified
      ? "Manual physical verification recorded."
      : "Channel verification cleared.";
  sendJsonResponse(200, doc);
}

void handleServoVerifyClearAllCommand() {
  clearAllVerifications();

  StaticJsonDocument<256> doc;
  doc["ok"] = true;
  doc["accepted"] = true;
  doc["executed"] = false;
  doc["type"] = "servo_verify_clear_all";
  doc["verified_servo_count"] = 0;
  doc["hardware_connected"] = isHardwareConnected();
  doc["message"] = "All servo channel verifications cleared.";
  sendJsonResponse(200, doc);
}

void handleResetCommand() {
  if (emergencyStopped) {
    sendErrorResponse(
      423,
      "emergency_stop_active",
      "Reset rejected while Emergency Stop is active. Use explicit recovery first."
    );
    return;
  }

  if (!isOutputEnabled()) {
    sendErrorResponse(
      409,
      "servo_output_disabled",
      "Reset validated only; servo output is disabled (no automatic 90-degree movement).",
      true
    );
    return;
  }

  StaticJsonDocument<256> doc;
  doc["ok"] = true;
  doc["accepted"] = true;
  doc["executed"] = false;
  doc["dry_run"] = false;
  doc["type"] = "reset";
  doc["hardware_connected"] = isHardwareConnected();
  doc["message"] =
      "Reset acknowledged safely without automatic 90-degree joint movement.";
  sendJsonResponse(200, doc);
}

void handleServoCommand(JsonObjectConst root) {
  if (emergencyStopped) {
    sendErrorResponse(
      423,
      "emergency_stop_active",
      "Command rejected: Emergency Stop is active."
    );
    return;
  }

  const char* motorId = root["motor"] | "";
  const char* servoKey = root["servo"] | "";
  const int idx = findJointIndex(motorId, servoKey);
  if (idx < 0) {
    sendErrorResponse(
      400,
      "unknown_actuator",
      "Unknown actuator. Allowed: J1/Base, J2/Shoulder, J3/Elbow, G1/Gripper."
    );
    return;
  }

  if (root["angle"].isNull() ||
      (!root["angle"].is<int>() && !root["angle"].is<float>() &&
       !root["angle"].is<double>())) {
    sendErrorResponse(400, "invalid_angle", "Missing or non-numeric 'angle'.");
    return;
  }

  const float angle = root["angle"].as<float>();
  if (angle < 0.0f || angle > 180.0f ||
      angle < JOINT_CONFIGS[idx].minAngle ||
      angle > JOINT_CONFIGS[idx].maxAngle) {
    sendErrorResponse(
      400,
      "angle_out_of_limits",
      "Angle outside valid 0-180 or calibrated joint limits."
    );
    return;
  }

  int speed = DEFAULT_SPEED_PCT;
  if (!isValidSpeed(root["speed"], speed)) {
    sendErrorResponse(400, "invalid_speed", "Speed must be between 10 and 100.");
    return;
  }
  activeSpeedPercent = speed;

  if (!isOutputEnabled()) {
    sendErrorResponse(
      409,
      "servo_output_disabled",
      "Valid servo command parsed (servo output disabled; no physical movement executed).",
      true
    );
    return;
  }

#if SERVO_OUTPUT_ENABLED
  if (!servos[idx].attached()) {
    servos[idx].setPeriodHertz(SERVO_PWM_FREQ_HZ);
    servos[idx].attach(
      JOINT_CONFIGS[idx].gpioPin,
      SERVO_MIN_PULSE_US,
      SERVO_MAX_PULSE_US
    );
  }
  const float phys = applyDirection(idx, angle);
  servos[idx].write(static_cast<int>(roundf(phys)));
  commandedAngles[idx] = angle;
  targetAngles[idx] = angle;

  StaticJsonDocument<384> doc;
  doc["ok"] = true;
  doc["accepted"] = true;
  doc["executed"] = true;
  doc["dry_run"] = false;
  doc["type"] = "servo";
  doc["motor"] = JOINT_CONFIGS[idx].motorId;
  doc["servo"] = JOINT_CONFIGS[idx].jointKey;
  doc["commanded_angle"] = angle;
  doc["speed"] = speed;
  doc["hardware_connected"] = isHardwareConnected();
  sendJsonResponse(200, doc);
#endif
}

void handleJoystickCommand(JsonObjectConst root) {
  if (emergencyStopped) {
    sendErrorResponse(
      423,
      "emergency_stop_active",
      "Command rejected: Emergency Stop is active."
    );
    return;
  }

  JsonVariantConst xVar = root["x"].isNull() ? root["base"] : root["x"];
  JsonVariantConst yVar = root["y"].isNull() ? root["shoulder"] : root["y"];

  if (xVar.isNull() || yVar.isNull() ||
      (!xVar.is<int>() && !xVar.is<float>() && !xVar.is<double>()) ||
      (!yVar.is<int>() && !yVar.is<float>() && !yVar.is<double>())) {
    sendErrorResponse(
      400,
      "invalid_joystick_payload",
      "Joystick command requires numeric 'x'/'base' and 'y'/'shoulder'."
    );
    return;
  }

  const float x = xVar.as<float>();
  const float y = yVar.as<float>();
  if (x < -1.0f || x > 1.0f || y < -1.0f || y > 1.0f) {
    sendErrorResponse(
      400,
      "invalid_joystick_range",
      "Joystick axes must be normalized in [-1.0, 1.0]."
    );
    return;
  }

  int speed = DEFAULT_SPEED_PCT;
  if (!isValidSpeed(root["speed"], speed)) {
    sendErrorResponse(400, "invalid_speed", "Speed must be between 10 and 100.");
    return;
  }
  activeSpeedPercent = speed;

  if (!isOutputEnabled()) {
    sendErrorResponse(
      409,
      "servo_output_disabled",
      "Valid joystick command parsed (servo output disabled; no physical movement executed).",
      true
    );
    return;
  }

#if SERVO_OUTPUT_ENABLED
  const float baseHalf =
      (JOINT_CONFIGS[0].maxAngle - JOINT_CONFIGS[0].minAngle) / 2.0f;
  const float shoulderHalf =
      (JOINT_CONFIGS[1].maxAngle - JOINT_CONFIGS[1].minAngle) / 2.0f;
  const float baseAngle = JOINT_CONFIGS[0].safeStartupAngle + x * baseHalf;
  const float shoulderAngle =
      JOINT_CONFIGS[1].safeStartupAngle + y * shoulderHalf;

  for (int i = 0; i < 2; i++) {
    if (!servos[i].attached()) {
      servos[i].setPeriodHertz(SERVO_PWM_FREQ_HZ);
      servos[i].attach(
        JOINT_CONFIGS[i].gpioPin,
        SERVO_MIN_PULSE_US,
        SERVO_MAX_PULSE_US
      );
    }
  }
  servos[0].write(static_cast<int>(roundf(applyDirection(0, baseAngle))));
  servos[1].write(static_cast<int>(roundf(applyDirection(1, shoulderAngle))));
  commandedAngles[0] = baseAngle;
  commandedAngles[1] = shoulderAngle;

  StaticJsonDocument<384> doc;
  doc["ok"] = true;
  doc["accepted"] = true;
  doc["executed"] = true;
  doc["dry_run"] = false;
  doc["type"] = "joystick";
  doc["commanded_base"] = baseAngle;
  doc["commanded_shoulder"] = shoulderAngle;
  doc["speed"] = speed;
  doc["hardware_connected"] = isHardwareConnected();
  sendJsonResponse(200, doc);
#endif
}

void handleGripperCommand(JsonObjectConst root) {
  if (emergencyStopped) {
    sendErrorResponse(
      423,
      "emergency_stop_active",
      "Command rejected: Emergency Stop is active."
    );
    return;
  }

  const char* actuator = root["actuator"] | "G1";
  if (strcmp(actuator, "G1") != 0 && strcmp(actuator, "Gripper") != 0) {
    sendErrorResponse(
      400,
      "unknown_actuator",
      "Gripper actuator must be G1 or Gripper."
    );
    return;
  }

  const char* action = root["action"] | "";
  if (strcmp(action, "OPEN") != 0 &&
      strcmp(action, "CLOSE") != 0 &&
      strcmp(action, "STOP") != 0) {
    sendErrorResponse(
      400,
      "invalid_gripper_action",
      "Gripper action must be OPEN, CLOSE, or STOP."
    );
    return;
  }

  if (!isOutputEnabled()) {
    sendErrorResponse(
      409,
      "servo_output_disabled",
      "Valid gripper command parsed (servo output disabled; no physical movement executed).",
      true
    );
    return;
  }

#if SERVO_OUTPUT_ENABLED
  bool executed = false;
  if (strcmp(action, "OPEN") == 0 || strcmp(action, "CLOSE") == 0) {
    const float angle =
        (strcmp(action, "OPEN") == 0) ? GRIPPER_OPEN_ANGLE : GRIPPER_CLOSE_ANGLE;
    if (!servos[3].attached()) {
      servos[3].setPeriodHertz(SERVO_PWM_FREQ_HZ);
      servos[3].attach(
        JOINT_CONFIGS[3].gpioPin,
        SERVO_MIN_PULSE_US,
        SERVO_MAX_PULSE_US
      );
    }
    servos[3].write(static_cast<int>(roundf(applyDirection(3, angle))));
    commandedAngles[3] = angle;
    executed = true;
  }

  StaticJsonDocument<384> doc;
  doc["ok"] = true;
  doc["accepted"] = true;
  doc["executed"] = executed;
  doc["dry_run"] = false;
  doc["type"] = "gripper";
  doc["actuator"] = "G1";
  doc["action"] = action;
  doc["hardware_connected"] = isHardwareConnected();
  sendJsonResponse(200, doc);
#endif
}

void handleControl() {
  if (!server.hasArg("plain")) {
    sendErrorResponse(400, "invalid_json", "Empty request body.");
    return;
  }

  const String body = server.arg("plain");
  StaticJsonDocument<512> doc;
  const DeserializationError err = deserializeJson(doc, body);
  if (err || !doc.is<JsonObject>()) {
    sendErrorResponse(400, "invalid_json", "Malformed JSON payload.");
    return;
  }

  JsonObjectConst root = doc.as<JsonObjectConst>();
  const char* type = root["type"] | "";

  if (strcmp(type, "emergency_stop") == 0) {
    handleEmergencyStopCommand();
  } else if (strcmp(type, "clear_emergency_stop") == 0) {
    handleClearEmergencyStopCommand();
  } else if (strcmp(type, "servo_test") == 0) {
    handleServoTestCommand(root);
  } else if (strcmp(type, "servo_verify") == 0) {
    handleServoVerifyCommand(root);
  } else if (strcmp(type, "servo_verify_clear_all") == 0) {
    handleServoVerifyClearAllCommand();
  } else if (strcmp(type, "reset") == 0) {
    handleResetCommand();
  } else if (strcmp(type, "servo") == 0) {
    handleServoCommand(root);
  } else if (strcmp(type, "joystick") == 0) {
    handleJoystickCommand(root);
  } else if (strcmp(type, "gripper") == 0) {
    handleGripperCommand(root);
  } else {
    sendErrorResponse(
      400,
      "unknown_type",
      "Unsupported command type."
    );
  }
}

void setup() {
  Serial.begin(115200);
  delay(100);

  loadVerificationState();

  // Do NOT move or attach servos automatically on boot.
  WiFi.mode(WIFI_AP);
  WiFi.softAPConfig(AP_IP, AP_GATEWAY, AP_SUBNET);
  WiFi.softAP(AP_SSID, AP_PASS);

  server.on("/", HTTP_GET, handleRoot);
  server.on("/status", HTTP_GET, handleStatus);
  server.on("/control", HTTP_POST, handleControl);

  server.begin();
  Serial.println("Micro Robot ESP32 HTTP Server started.");
}

void loop() {
  server.handleClient();
}
