#include <WiFi.h>
#include <WebServer.h>
#include <ArduinoJson.h>
#include <Preferences.h>
#include "config.h"

#if ENABLE_SERVO_OUTPUT
  #include <ESP32Servo.h>
#endif

// ============================================================================
// Micro Robot 3DOF – ESP32-WROOM HTTP Control Firmware
//
// - SoftAP MicroRobot / MicroRobot@2026 at 192.168.4.1:80
// - Non-blocking 50 Hz ESP32Servo PWM motion loop in loop()
// - Non-blocking sequential startup self-test (J1 -> J2 -> J3 -> G1)
// - Serial Monitor diagnostics (never printed into HTTP response bodies)
// - SG90 has no physical position feedback sensor: hardware_connected stays false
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
static String lastCommand = "none";

// Non-blocking sequential self-test state machine
static bool selfTestActive = false;
static bool selfTestCompleted = false;
static String selfTestState = "idle";
static int selfTestServoIdx = 0;
static int selfTestPhase = 0; // 0: home, 1: +delta, 2: -delta, 3: return home
static int selfTestDelta = DEFAULT_SELF_TEST_DELTA;
static int selfTestDwellMs = DEFAULT_SELF_TEST_DWELL_MS;
static uint32_t selfTestPhaseStartedMs = 0;
static uint32_t lastMotionStepMs = 0;

#if ENABLE_SERVO_OUTPUT
static Servo servos[SERVO_COUNT];
#endif

bool isChannelConfigured(int idx) {
  return idx >= 0 && idx < SERVO_COUNT && JOINT_CONFIGS[idx].gpioPin >= 0;
}

bool isOutputEnabled() {
#if ENABLE_SERVO_OUTPUT
  return true;
#else
  return false;
#endif
}

// SG90 3-wire servos do not provide physical connection/position feedback.
bool isHardwareConnected() {
  return false;
}

bool isServoAttached(int idx) {
#if ENABLE_SERVO_OUTPUT
  return idx >= 0 && idx < SERVO_COUNT && servos[idx].attached();
#else
  (void)idx;
  return false;
#endif
}

bool isMotionActive() {
  for (int i = 0; i < SERVO_COUNT; i++) {
    if (fabsf(commandedAngles[i] - targetAngles[i]) >= 0.5f) {
      return true;
    }
  }
  return selfTestActive;
}

int countVerifiedServos() {
  int count = 0;
  for (int i = 0; i < SERVO_COUNT; i++) {
    if (servoVerified[i]) count++;
  }
  return count;
}

float clampToJointLimits(int idx, float angle) {
  if (angle < JOINT_CONFIGS[idx].minAngle) return JOINT_CONFIGS[idx].minAngle;
  if (angle > JOINT_CONFIGS[idx].maxAngle) return JOINT_CONFIGS[idx].maxAngle;
  return angle;
}

float applyDirection(int idx, float angle) {
  if (!JOINT_CONFIGS[idx].inverted) return angle;
  return JOINT_CONFIGS[idx].minAngle +
         (JOINT_CONFIGS[idx].maxAngle - angle);
}

bool ensureServoAttached(int idx) {
#if ENABLE_SERVO_OUTPUT
  if (!isChannelConfigured(idx)) return false;
  if (servos[idx].attached()) return true;
  servos[idx].setPeriodHertz(SERVO_PWM_FREQ_HZ);
  const int ch = servos[idx].attach(
    JOINT_CONFIGS[idx].gpioPin,
    SERVO_MIN_PULSE_US,
    SERVO_MAX_PULSE_US
  );
  const bool ok = (ch >= 0 && servos[idx].attached());
  Serial.printf(
    "[SERVO] Attach %s (GPIO %d) -> %s\n",
    JOINT_CONFIGS[idx].motorId,
    JOINT_CONFIGS[idx].gpioPin,
    ok ? "ATTACHED" : "FAILED"
  );
  return ok;
#else
  (void)idx;
  return false;
#endif
}

void writeServoPwm(int idx, float logicalAngle) {
  const float clamped = clampToJointLimits(idx, logicalAngle);
  commandedAngles[idx] = clamped;
#if ENABLE_SERVO_OUTPUT
  if (!ensureServoAttached(idx)) return;
  const float phys = applyDirection(idx, clamped);
  servos[idx].write(static_cast<int>(roundf(phys)));
#endif
}

void detachAllServos() {
#if ENABLE_SERVO_OUTPUT
  for (int i = 0; i < SERVO_COUNT; i++) {
    if (servos[i].attached()) {
      servos[i].detach();
    }
  }
#endif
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
  if (!verified) lastTestedMs[idx] = 0;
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
  doc["emergency_stop"] = emergencyStopped;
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
    if (motorMatches && keyMatches) return i;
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

// ============================================================================
// Non-blocking motion update loop (runs continuously in loop())
// ============================================================================
void updateMotion() {
  if (emergencyStopped || !isOutputEnabled() || selfTestActive) {
    return;
  }
  const uint32_t now = millis();
  if (now - lastMotionStepMs < 20) {
    return;
  }
  lastMotionStepMs = now;

  // Step size scaled by speed (1.5 deg at 10% up to 6.0 deg at 100% per 20ms)
  const float stepDeg = 1.0f + (activeSpeedPercent / 100.0f) * 5.0f;
  for (int i = 0; i < SERVO_COUNT; i++) {
    const float diff = targetAngles[i] - commandedAngles[i];
    if (fabsf(diff) < 0.25f) continue;

    float next = commandedAngles[i];
    if (fabsf(diff) <= stepDeg) {
      next = targetAngles[i];
    } else {
      next += (diff > 0.0f) ? stepDeg : -stepDeg;
    }
    writeServoPwm(i, next);
  }
}

// ============================================================================
// Non-blocking sequential self-test state machine (J1 -> J2 -> J3 -> G1)
// ============================================================================
void issueSelfTestPhaseCommand(int idx, int phase) {
  const float home = JOINT_CONFIGS[idx].safeStartupAngle;
  float target = home;
  const char* phaseLabel = "HOME";

  if (phase == 0) {
    // Detach other channels so only this channel moves during self-test.
    for (int i = 0; i < SERVO_COUNT; i++) {
      if (i != idx && isServoAttached(i)) {
#if ENABLE_SERVO_OUTPUT
        servos[i].detach();
#endif
      }
    }
    const bool attached = ensureServoAttached(idx);
    Serial.printf(
      "[SELF_TEST] Channel %s (%s) GPIO=%d attached=%s startAngle=%.1f\n",
      JOINT_CONFIGS[idx].motorId,
      JOINT_CONFIGS[idx].jointKey,
      JOINT_CONFIGS[idx].gpioPin,
      attached ? "true" : "false",
      commandedAngles[idx]
    );
    target = home;
    phaseLabel = "HOME";
  } else if (phase == 1) {
    target = clampToJointLimits(idx, home + static_cast<float>(selfTestDelta));
    phaseLabel = "HOME+DELTA";
  } else if (phase == 2) {
    target = clampToJointLimits(idx, home - static_cast<float>(selfTestDelta));
    phaseLabel = "HOME-DELTA";
  } else {
    target = home;
    phaseLabel = "RETURN_HOME";
  }

  targetAngles[idx] = target;
  writeServoPwm(idx, target);
  selfTestPhaseStartedMs = millis();

  Serial.printf(
    "[SELF_TEST] %s (GPIO %d) phase=%s target=%.1f -> PWM command issued\n",
    JOINT_CONFIGS[idx].motorId,
    JOINT_CONFIGS[idx].gpioPin,
    phaseLabel,
    target
  );
}

void updateSelfTest() {
  if (!selfTestActive) return;

  if (emergencyStopped) {
    selfTestActive = false;
    selfTestCompleted = false;
    selfTestState = "stopped";
    detachAllServos();
    Serial.println("[SELF_TEST] Aborted due to Emergency Stop.");
    return;
  }

  const uint32_t now = millis();
  if (now - selfTestPhaseStartedMs < static_cast<uint32_t>(selfTestDwellMs)) {
    return;
  }

  selfTestPhase++;
  if (selfTestPhase <= 3) {
    issueSelfTestPhaseCommand(selfTestServoIdx, selfTestPhase);
    return;
  }

  // Current servo finished its 4-step sequence; advance to next servo
  lastTestedMs[selfTestServoIdx] = now;
  selfTestServoIdx++;
  selfTestPhase = 0;

  if (selfTestServoIdx >= SERVO_COUNT) {
    selfTestActive = false;
    selfTestCompleted = true;
    selfTestState = "completed";
    Serial.println("[SELF_TEST] All 4 channel command sequences completed.");
    return;
  }

  issueSelfTestPhaseCommand(selfTestServoIdx, selfTestPhase);
}

int computeSelfTestProgress() {
  if (selfTestCompleted) return 100;
  if (!selfTestActive) return 0;
  const int totalSteps = SERVO_COUNT * 4;
  const int doneSteps = selfTestServoIdx * 4 + selfTestPhase;
  return (doneSteps * 100) / totalSteps;
}

// ============================================================================
// HTTP Handlers
// ============================================================================
void handleRoot() {
  server.send(
    200,
    "text/plain",
    isOutputEnabled()
      ? "Micro Robot ESP32 HTTP Server Online (Servo Output Enabled)"
      : "Micro Robot ESP32 HTTP Server Online (Servo Output Disabled)"
  );
}

void handleStatus() {
  StaticJsonDocument<2048> doc;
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
  doc["motion_active"] = isMotionActive();
  doc["self_test_active"] = selfTestActive;
  doc["self_test_completed"] = selfTestCompleted;
  doc["self_test_state"] = selfTestState;
  doc["self_test_current_servo"] =
      selfTestActive && selfTestServoIdx < SERVO_COUNT
          ? JOINT_CONFIGS[selfTestServoIdx].motorId
          : "";
  doc["self_test_progress"] = computeSelfTestProgress();
  doc["last_command"] = lastCommand;

  JsonArray anglesArr = doc.createNestedArray("angles");
  JsonArray targetsArr = doc.createNestedArray("targets");
  for (int i = 0; i < SERVO_COUNT; i++) {
    anglesArr.add(static_cast<int>(roundf(commandedAngles[i])));
    targetsArr.add(static_cast<int>(roundf(targetAngles[i])));
  }

  JsonArray channels = doc.createNestedArray("servo_channels");
  for (int i = 0; i < SERVO_COUNT; i++) {
    JsonObject ch = channels.createNestedObject();
    ch["id"] = JOINT_CONFIGS[i].motorId;
    ch["name"] = JOINT_CONFIGS[i].jointKey;
    ch["model"] = JOINT_CONFIGS[i].servoType;
    ch["gpio"] = JOINT_CONFIGS[i].gpioPin;
    ch["min_angle"] = static_cast<int>(JOINT_CONFIGS[i].minAngle);
    ch["max_angle"] = static_cast<int>(JOINT_CONFIGS[i].maxAngle);
    ch["current_angle"] = static_cast<int>(roundf(commandedAngles[i]));
    ch["target_angle"] = static_cast<int>(roundf(targetAngles[i]));
    ch["attached"] = isServoAttached(i);
    ch["configured"] = isChannelConfigured(i);
    ch["output_enabled"] = isOutputEnabled();
    ch["verified"] = servoVerified[i];
  }

  sendJsonResponse(200, doc);
}

void handleSelfTestCommand(JsonObjectConst root) {
  if (emergencyStopped) {
    sendErrorResponse(
      423,
      "emergency_stop_active",
      "Self-test rejected: Emergency Stop is active."
    );
    return;
  }

  if (!isOutputEnabled()) {
    sendErrorResponse(
      409,
      "servo_output_disabled",
      "Self-test rejected: Servo output is disabled."
    );
    return;
  }

  if (selfTestActive) {
    sendErrorResponse(
      409,
      "self_test_already_running",
      "Self-test is already running."
    );
    return;
  }

  int delta = root["delta"] | DEFAULT_SELF_TEST_DELTA;
  int dwellMs = root["dwell_ms"] | DEFAULT_SELF_TEST_DWELL_MS;
  if (delta < 1 || delta > 20) delta = DEFAULT_SELF_TEST_DELTA;
  if (dwellMs < 100 || dwellMs > 1500) dwellMs = DEFAULT_SELF_TEST_DWELL_MS;

  selfTestDelta = delta;
  selfTestDwellMs = dwellMs;
  selfTestServoIdx = 0;
  selfTestPhase = 0;
  selfTestCompleted = false;
  selfTestActive = true;
  selfTestState = "running";
  lastCommand = "self_test";

  Serial.printf(
    "[SELF_TEST] Started (delta=%d deg, dwell_ms=%d)\n",
    selfTestDelta,
    selfTestDwellMs
  );
  issueSelfTestPhaseCommand(0, 0);

  StaticJsonDocument<384> doc;
  doc["ok"] = true;
  doc["accepted"] = true;
  doc["executed"] = true;
  doc["dry_run"] = false;
  doc["type"] = "self_test";
  doc["self_test_active"] = true;
  doc["self_test_completed"] = false;
  doc["message"] = "Sequential startup self-test started.";
  sendJsonResponse(200, doc);
}

void handleEmergencyStopCommand() {
  emergencyStopped = true;
  if (selfTestActive) {
    selfTestActive = false;
    selfTestCompleted = false;
    selfTestState = "stopped";
    Serial.println("[SELF_TEST] Aborted by Emergency Stop command.");
  }
  for (int i = 0; i < SERVO_COUNT; i++) {
    targetAngles[i] = commandedAngles[i];
  }
  detachAllServos();
  lastCommand = "emergency_stop";

  StaticJsonDocument<384> doc;
  doc["ok"] = true;
  doc["accepted"] = true;
  doc["executed"] = false;
  doc["dry_run"] = !isOutputEnabled();
  doc["type"] = "emergency_stop";
  doc["emergency_stop"] = true;
  doc["hardware_connected"] = isHardwareConnected();
  doc["message"] =
      "Emergency Stop latched. Software E-stop is not a substitute for physical power isolation.";
  sendJsonResponse(200, doc);
}

void handleClearEmergencyStopCommand() {
  emergencyStopped = false;
  lastCommand = "clear_emergency_stop";

  StaticJsonDocument<384> doc;
  doc["ok"] = true;
  doc["accepted"] = true;
  doc["executed"] = false;
  doc["dry_run"] = !isOutputEnabled();
  doc["type"] = "clear_emergency_stop";
  doc["emergency_stop"] = false;
  doc["hardware_connected"] = isHardwareConnected();
  doc["message"] = "Emergency Stop cleared. No automatic joint movement performed.";
  sendJsonResponse(200, doc);
}

void handleResetCommand() {
  if (emergencyStopped) {
    sendErrorResponse(
      423,
      "emergency_stop_active",
      "Reset rejected while Emergency Stop is active."
    );
    return;
  }

  lastCommand = "reset";
  StaticJsonDocument<256> doc;
  doc["ok"] = true;
  doc["accepted"] = true;
  doc["executed"] = false;
  doc["dry_run"] = !isOutputEnabled();
  doc["type"] = "reset";
  doc["hardware_connected"] = isHardwareConnected();
  doc["message"] = "Reset acknowledged safely without automatic joint movement.";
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
  if (selfTestActive) {
    sendErrorResponse(
      409,
      "self_test_active",
      "Command rejected while startup self-test is active."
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

  const float rawAngle = root["angle"].as<float>();
  if (rawAngle < 0.0f || rawAngle > 180.0f) {
    sendErrorResponse(400, "angle_out_of_limits", "Angle must be within 0-180.");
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
      "Servo output is disabled.",
      true
    );
    return;
  }

  const float safeAngle = clampToJointLimits(idx, rawAngle);
  targetAngles[idx] = safeAngle;
  writeServoPwm(idx, safeAngle);
  lastCommand = String("servo:") + JOINT_CONFIGS[idx].motorId;

  StaticJsonDocument<384> doc;
  doc["ok"] = true;
  doc["accepted"] = true;
  doc["executed"] = true;
  doc["dry_run"] = false;
  doc["type"] = "servo";
  doc["motor"] = JOINT_CONFIGS[idx].motorId;
  doc["servo"] = JOINT_CONFIGS[idx].jointKey;
  doc["commanded_angle"] = safeAngle;
  doc["speed"] = speed;
  doc["hardware_connected"] = isHardwareConnected();
  sendJsonResponse(200, doc);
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
  if (selfTestActive) {
    sendErrorResponse(
      409,
      "self_test_active",
      "Command rejected while startup self-test is active."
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
      "Servo output is disabled.",
      true
    );
    return;
  }

  const float baseHalf =
      (JOINT_CONFIGS[0].maxAngle - JOINT_CONFIGS[0].minAngle) / 2.0f;
  const float shoulderHalf =
      (JOINT_CONFIGS[1].maxAngle - JOINT_CONFIGS[1].minAngle) / 2.0f;
  const float baseAngle =
      clampToJointLimits(0, JOINT_CONFIGS[0].safeStartupAngle + x * baseHalf);
  const float shoulderAngle = clampToJointLimits(
    1,
    JOINT_CONFIGS[1].safeStartupAngle + y * shoulderHalf
  );

  targetAngles[0] = baseAngle;
  targetAngles[1] = shoulderAngle;
  writeServoPwm(0, baseAngle);
  writeServoPwm(1, shoulderAngle);
  lastCommand = "joystick";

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
  if (selfTestActive) {
    sendErrorResponse(
      409,
      "self_test_active",
      "Command rejected while startup self-test is active."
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
      "Servo output is disabled.",
      true
    );
    return;
  }

  bool executed = false;
  if (strcmp(action, "OPEN") == 0 || strcmp(action, "CLOSE") == 0) {
    const float angle = clampToJointLimits(
      3,
      (strcmp(action, "OPEN") == 0) ? GRIPPER_OPEN_ANGLE : GRIPPER_CLOSE_ANGLE
    );
    targetAngles[3] = angle;
    writeServoPwm(3, angle);
    executed = true;
  }
  lastCommand = String("gripper:") + action;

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
  } else if (strcmp(type, "self_test") == 0) {
    handleSelfTestCommand(root);
  } else if (strcmp(type, "reset") == 0) {
    handleResetCommand();
  } else if (strcmp(type, "servo") == 0) {
    handleServoCommand(root);
  } else if (strcmp(type, "joystick") == 0) {
    handleJoystickCommand(root);
  } else if (strcmp(type, "gripper") == 0) {
    handleGripperCommand(root);
  } else {
    sendErrorResponse(400, "unknown_type", "Unsupported command type.");
  }
}

void setup() {
  Serial.begin(115200);
  delay(100);

  loadVerificationState();

  WiFi.mode(WIFI_AP);
  WiFi.softAPConfig(AP_IP, AP_GATEWAY, AP_SUBNET);
  WiFi.softAP(AP_SSID, AP_PASS);

  server.on("/", HTTP_GET, handleRoot);
  server.on("/status", HTTP_GET, handleStatus);
  server.on("/control", HTTP_POST, handleControl);

  server.begin();
  Serial.printf(
    "Micro Robot ESP32 HTTP Server started (ENABLE_SERVO_OUTPUT=%s).\n",
    isOutputEnabled() ? "true" : "false"
  );
}

void loop() {
  server.handleClient();
  updateSelfTest();
  updateMotion();
}
