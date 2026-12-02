/*
  Micro Robot - Final General ESP32 Firmware
  Robot: 3DOF arm + independent 1-servo gripper
  Servos: SG90 x 4
  Board: ESP32 DevKit V1 / ESP32-WROOM
  Wi-Fi AP: MicroRobot
  AP password: MicroRobot@2026
  AP IP: 192.168.4.1

  IMPORTANT:
  - Four servos require a separate regulated 5V supply.
  - Connect ESP32 GND and servo-supply GND together.
  - Never power four SG90 servos from the ESP32 3.3V pin.
  - ENABLE_SERVO_OUTPUT is TRUE as requested. First power-up must be
    performed with the arm clear of people and obstructions.
  - Software E-stop is not a physical power disconnect.
  - SG90 servos have no position feedback; reported angles are commanded targets.
*/

#include <WiFi.h>
#include <WebServer.h>
#include <ESP32Servo.h>
#include <ArduinoJson.h>
#include <Preferences.h>
#include <math.h>

#include "config.h"

// -------------------- GLOBALS --------------------

WebServer server(HTTP_PORT);
Preferences preferences;
Servo servos[SERVO_COUNT];

int currentAngle[SERVO_COUNT] = {90, 90, 90, 90};
int targetAngle[SERVO_COUNT]  = {90, 90, 90, 90};

bool servoAttached[SERVO_COUNT] = {false, false, false, false};
bool emergencyStopped = false;
bool motionActive = false;

// Non-blocking, one-servo-at-a-time startup self-test.
// This tracks commanded positions only; SG90 servos provide no position feedback.
bool selfTestActive = false;
bool selfTestCompleted = false;
int selfTestServoIndex = 0;
int selfTestPhase = 0;
int selfTestDelta = DEFAULT_SELF_TEST_DELTA;
int selfTestDwellMs = DEFAULT_SELF_TEST_DWELL_MS;
unsigned long selfTestPhaseStarted = 0;
String selfTestState = "idle";

unsigned long lastMotionUpdate = 0;
unsigned long lastCommandTime = 0;
int motionStep = 2; // degrees per 20 ms tick; speed commands adjust this.

bool stopIssued[SERVO_COUNT] = {false, false, false, false};
bool anyStopIssued = false;
unsigned long lastStopTime = 0;

bool joystickActive = false;
unsigned long lastJoystickCommandTime = 0;
static const unsigned long JOYSTICK_TIMEOUT_MS = 400;
static const unsigned long SELF_TEST_PHASE_TIMEOUT_MS = 5000;

String lastCommand = "none";
String lastError = "";

// -------------------- HELPERS --------------------

int jointIndex(const String& id) {
  for (int i = 0; i < SERVO_COUNT; i++) {
    if (id.equalsIgnoreCase(JOINT_CONFIGS[i].motorId)) return i;
  }

  // Backward-compatible names sent by the Flutter application.
  if (id.equalsIgnoreCase("Base")) return 0;
  if (id.equalsIgnoreCase("Shoulder")) return 1;
  if (id.equalsIgnoreCase("Elbow")) return 2;
  if (id.equalsIgnoreCase("Gripper")) return 3;

  return -1;
}

bool readNumber(JsonVariantConst value, float& result) {
  if (value.is<float>() || value.is<double>() || value.is<int>() || value.is<long>()) {
    result = value.as<float>();
    return true;
  }
  return false;
}

int clampAngle(int index, int angle) {
  return constrain(
    angle,
    static_cast<int>(JOINT_CONFIGS[index].minAngle),
    static_cast<int>(JOINT_CONFIGS[index].maxAngle)
  );
}

bool allAtTarget() {
  for (int i = 0; i < SERVO_COUNT; i++) {
    if (currentAngle[i] != targetAngle[i]) return false;
  }
  return true;
}

bool isJointAtTarget(int index) {
  if (index < 0 || index >= SERVO_COUNT) return false;
  return currentAngle[index] == targetAngle[index];
}

String selfTestStateForJoint(int index) {
  switch (index) {
    case 0: return "testing_base";
    case 1: return "testing_shoulder";
    case 2: return "testing_elbow";
    case 3: return "testing_gripper";
    default: return "idle";
  }
}

void attachServo(int index) {
  if (!ENABLE_SERVO_OUTPUT || servoAttached[index]) return;

  servos[index].setPeriodHertz(SERVO_PWM_FREQ_HZ);
  servos[index].attach(
    JOINT_CONFIGS[index].gpioPin,
    SERVO_MIN_PULSE_US,
    SERVO_MAX_PULSE_US
  );
  servoAttached[index] = servos[index].attached();

  Serial.printf(
    "[ATTACH] %s GPIO %d: %s\n",
    JOINT_CONFIGS[index].motorId,
    JOINT_CONFIGS[index].gpioPin,
    servoAttached[index] ? "attached" : "FAILED"
  );

  if (servoAttached[index]) {
    servos[index].write(currentAngle[index]);
  }
}

void detachAllServos() {
  for (int i = 0; i < SERVO_COUNT; i++) {
    if (servoAttached[i]) {
      servos[i].detach();
      servoAttached[i] = false;
    }
  }
}

void setTarget(int index, int angle) {
  if (index < 0 || index >= SERVO_COUNT) return;
  targetAngle[index] = clampAngle(index, angle);
  attachServo(index);
  motionActive = !allAtTarget();
}

void setAllTargets(const int angles[SERVO_COUNT]) {
  for (int i = 0; i < SERVO_COUNT; i++) {
    targetAngle[i] = clampAngle(i, angles[i]);
    attachServo(i);
  }
  motionActive = !allAtTarget();
}

void stopJointAtCurrentPosition(int index, const char* source) {
  if (index < 0 || index >= SERVO_COUNT) return;
  const int prevCurrent = currentAngle[index];
  const int prevTarget = targetAngle[index];
  targetAngle[index] = currentAngle[index];
  stopIssued[index] = true;
  if (servoAttached[index]) {
    servos[index].detach();
    servoAttached[index] = false;
  }
  Serial.printf(
    "[%s] %s GPIO %d before(current=%d target=%d) -> after(current=%d target=%d) attached=%s\n",
    source,
    JOINT_CONFIGS[index].motorId,
    JOINT_CONFIGS[index].gpioPin,
    prevCurrent,
    prevTarget,
    currentAngle[index],
    targetAngle[index],
    servoAttached[index] ? "yes" : "no"
  );
}

void updateMotion() {
  if (!ENABLE_SERVO_OUTPUT || emergencyStopped || !motionActive) return;

  unsigned long now = millis();
  if (now - lastMotionUpdate < 20) return;
  lastMotionUpdate = now;

  bool moving = false;
  for (int i = 0; i < SERVO_COUNT; i++) {
    if (stopIssued[i]) {
      const bool hadMismatch = (targetAngle[i] != currentAngle[i]);
      targetAngle[i] = currentAngle[i];
      if (servoAttached[i]) {
        servos[i].detach();
        servoAttached[i] = false;
      }
      if (hadMismatch && anyStopIssued) {
        Serial.printf(
          "[MOTION_AFTER_STOP] dt_ms=%lu %s GPIO %d clamped target=current=%d attached=no\n",
          now - lastStopTime,
          JOINT_CONFIGS[i].motorId,
          JOINT_CONFIGS[i].gpioPin,
          currentAngle[i]
        );
      }
      continue;
    }
    bool jointMoved = false;
    if (currentAngle[i] < targetAngle[i]) {
      currentAngle[i] = min(currentAngle[i] + motionStep, targetAngle[i]);
      jointMoved = true;
      moving = true;
    } else if (currentAngle[i] > targetAngle[i]) {
      currentAngle[i] = max(currentAngle[i] - motionStep, targetAngle[i]);
      jointMoved = true;
      moving = true;
    }

    if (jointMoved && servoAttached[i]) {
      servos[i].write(currentAngle[i]);
      if (anyStopIssued) {
        Serial.printf(
          "[MOTION_AFTER_STOP] dt_ms=%lu %s GPIO %d current=%d target=%d motionActive=%s\n",
          now - lastStopTime,
          JOINT_CONFIGS[i].motorId,
          JOINT_CONFIGS[i].gpioPin,
          currentAngle[i],
          targetAngle[i],
          moving ? "true" : "false"
        );
      }
    }
  }

  motionActive = moving;
}

void stopJoystickAtNeutral(const char* source) {
  for (int i = 0; i < 2; i++) {
    const int prevCurrent = currentAngle[i];
    const int prevTarget = targetAngle[i];
    const int neutralAngle = clampAngle(i, static_cast<int>(JOINT_CONFIGS[i].safeStartupAngle));
    currentAngle[i] = neutralAngle;
    targetAngle[i] = neutralAngle;
    stopIssued[i] = true;
    attachServo(i);
    if (servoAttached[i]) {
      servos[i].write(neutralAngle);
    }
    Serial.printf(
      "[%s] %s GPIO %d before(current=%d target=%d) -> neutral(current=%d target=%d) attached=%s\n",
      source,
      JOINT_CONFIGS[i].motorId,
      JOINT_CONFIGS[i].gpioPin,
      prevCurrent,
      prevTarget,
      currentAngle[i],
      targetAngle[i],
      servoAttached[i] ? "yes" : "no"
    );
  }
  joystickActive = false;
  motionActive = !allAtTarget();
}

void updateJoystickTimeout() {
  if (!joystickActive || emergencyStopped || selfTestActive || !ENABLE_SERVO_OUTPUT) return;

  if (millis() - lastJoystickCommandTime >= JOYSTICK_TIMEOUT_MS) {
    stopJoystickAtNeutral("JOYSTICK_TIMEOUT");
    anyStopIssued = true;
    lastStopTime = millis();
  }
}

void stopSelfTest(const String& reason) {
  selfTestActive = false;
  motionActive = false;
  for (int i = 0; i < SERVO_COUNT; i++) {
    targetAngle[i] = currentAngle[i];
  }
  selfTestState = reason;
}

// Advances the startup self-test without blocking HTTP handling.
// Each servo moves: home -> home+delta -> home-delta -> home.
// Only one servo is commanded during each test.
void updateSelfTest() {
  if (!selfTestActive || emergencyStopped || !ENABLE_SERVO_OUTPUT) return;

  if (selfTestServoIndex < 0 || selfTestServoIndex >= SERVO_COUNT) {
    stopSelfTest("failed");
    Serial.println("[SELF_TEST] Invalid servo index; aborted.");
    return;
  }

  const unsigned long now = millis();
  const int home = static_cast<int>(JOINT_CONFIGS[selfTestServoIndex].safeStartupAngle);
  const int plusAngle = clampAngle(selfTestServoIndex, home + selfTestDelta);
  const int minusAngle = clampAngle(selfTestServoIndex, home - selfTestDelta);

  switch (selfTestPhase) {
    case 0: // Wait for initial home command
      if (isJointAtTarget(selfTestServoIndex)) {
        selfTestPhase = 1;
        selfTestPhaseStarted = now;
        Serial.printf(
          "[SELF_TEST] servo=%s GPIO=%d phase=1(hold_home) target=%d attached=%s estop=%s\n",
          JOINT_CONFIGS[selfTestServoIndex].motorId,
          JOINT_CONFIGS[selfTestServoIndex].gpioPin,
          targetAngle[selfTestServoIndex],
          servoAttached[selfTestServoIndex] ? "yes" : "no",
          emergencyStopped ? "true" : "false"
        );
      } else if (now - selfTestPhaseStarted >= SELF_TEST_PHASE_TIMEOUT_MS) {
        Serial.printf("[SELF_TEST_TIMEOUT] servo=%s phase=0\n", JOINT_CONFIGS[selfTestServoIndex].motorId);
        stopSelfTest("test_timeout");
      }
      break;

    case 1: // Hold at home, then move positive
      if (now - selfTestPhaseStarted >= static_cast<unsigned long>(selfTestDwellMs)) {
        setTarget(selfTestServoIndex, plusAngle);
        selfTestPhase = 2;
        selfTestPhaseStarted = now;
        Serial.printf(
          "[SELF_TEST] servo=%s GPIO=%d phase=2(move_plus) target=%d attached=%s estop=%s\n",
          JOINT_CONFIGS[selfTestServoIndex].motorId,
          JOINT_CONFIGS[selfTestServoIndex].gpioPin,
          targetAngle[selfTestServoIndex],
          servoAttached[selfTestServoIndex] ? "yes" : "no",
          emergencyStopped ? "true" : "false"
        );
      }
      break;

    case 2: // Wait for positive movement command to complete
      if (isJointAtTarget(selfTestServoIndex)) {
        selfTestPhase = 3;
        selfTestPhaseStarted = now;
      } else if (now - selfTestPhaseStarted >= SELF_TEST_PHASE_TIMEOUT_MS) {
        Serial.printf("[SELF_TEST_TIMEOUT] servo=%s phase=2\n", JOINT_CONFIGS[selfTestServoIndex].motorId);
        stopSelfTest("test_timeout");
      }
      break;

    case 3: // Hold positive, then move negative
      if (now - selfTestPhaseStarted >= static_cast<unsigned long>(selfTestDwellMs)) {
        setTarget(selfTestServoIndex, minusAngle);
        selfTestPhase = 4;
        selfTestPhaseStarted = now;
        Serial.printf(
          "[SELF_TEST] servo=%s GPIO=%d phase=4(move_minus) target=%d attached=%s estop=%s\n",
          JOINT_CONFIGS[selfTestServoIndex].motorId,
          JOINT_CONFIGS[selfTestServoIndex].gpioPin,
          targetAngle[selfTestServoIndex],
          servoAttached[selfTestServoIndex] ? "yes" : "no",
          emergencyStopped ? "true" : "false"
        );
      }
      break;

    case 4: // Wait for negative movement command to complete
      if (isJointAtTarget(selfTestServoIndex)) {
        selfTestPhase = 5;
        selfTestPhaseStarted = now;
      } else if (now - selfTestPhaseStarted >= SELF_TEST_PHASE_TIMEOUT_MS) {
        Serial.printf("[SELF_TEST_TIMEOUT] servo=%s phase=4\n", JOINT_CONFIGS[selfTestServoIndex].motorId);
        stopSelfTest("test_timeout");
      }
      break;

    case 5: // Hold negative, then return home
      if (now - selfTestPhaseStarted >= static_cast<unsigned long>(selfTestDwellMs)) {
        setTarget(selfTestServoIndex, home);
        selfTestPhase = 6;
        selfTestPhaseStarted = now;
        Serial.printf(
          "[SELF_TEST] servo=%s GPIO=%d phase=6(return_home) target=%d attached=%s estop=%s\n",
          JOINT_CONFIGS[selfTestServoIndex].motorId,
          JOINT_CONFIGS[selfTestServoIndex].gpioPin,
          targetAngle[selfTestServoIndex],
          servoAttached[selfTestServoIndex] ? "yes" : "no",
          emergencyStopped ? "true" : "false"
        );
      }
      break;

    case 6: // Wait for return-home command to complete
      if (isJointAtTarget(selfTestServoIndex)) {
        selfTestPhase = 7;
        selfTestPhaseStarted = now;
      } else if (now - selfTestPhaseStarted >= SELF_TEST_PHASE_TIMEOUT_MS) {
        Serial.printf("[SELF_TEST_TIMEOUT] servo=%s phase=6\n", JOINT_CONFIGS[selfTestServoIndex].motorId);
        stopSelfTest("test_timeout");
      }
      break;

    case 7: // Hold at home, then continue to next servo
      if (now - selfTestPhaseStarted >= static_cast<unsigned long>(selfTestDwellMs)) {
        selfTestServoIndex++;
        if (selfTestServoIndex >= SERVO_COUNT) {
          selfTestActive = false;
          selfTestCompleted = true;
          motionActive = false;
          for (int i = 0; i < SERVO_COUNT; i++) {
            targetAngle[i] = currentAngle[i];
          }
          selfTestState = "completed";
          lastCommand = "self_test_completed";
          Serial.println("[SELF_TEST] Completed all 4 servo sequences.");
        } else {
          selfTestState = selfTestStateForJoint(selfTestServoIndex);
          setTarget(
            selfTestServoIndex,
            static_cast<int>(JOINT_CONFIGS[selfTestServoIndex].safeStartupAngle)
          );
          selfTestPhase = 0;
          selfTestPhaseStarted = now;
          Serial.printf(
            "[SELF_TEST] servo=%s GPIO=%d phase=0(start_home) target=%d attached=%s estop=%s\n",
            JOINT_CONFIGS[selfTestServoIndex].motorId,
            JOINT_CONFIGS[selfTestServoIndex].gpioPin,
            targetAngle[selfTestServoIndex],
            servoAttached[selfTestServoIndex] ? "yes" : "no",
            emergencyStopped ? "true" : "false"
          );
        }
      }
      break;
  }
}

void sendJson(int statusCode, JsonDocument& doc) {
  String output;
  serializeJson(doc, output);
  server.send(statusCode, "application/json", output);
}

void sendResult(int statusCode, bool ok, const String& message,
                bool accepted, bool executed) {
  StaticJsonDocument<384> doc;
  doc["ok"] = ok;
  doc["message"] = message;
  doc["accepted"] = accepted;
  doc["executed"] = executed;
  doc["dry_run"] = !ENABLE_SERVO_OUTPUT;
  doc["hardware_connected"] = false; // No physical feedback sensor is installed.
  doc["emergency_stop"] = emergencyStopped;
  sendJson(statusCode, doc);
}

bool readBody(JsonDocument& doc) {
  if (!server.hasArg("plain")) {
    lastError = "Missing JSON request body";
    return false;
  }

  DeserializationError error = deserializeJson(doc, server.arg("plain"));
  if (error) {
    lastError = String("Invalid JSON: ") + error.c_str();
    return false;
  }
  return true;
}

bool readInteger(JsonVariantConst value, int& result) {
  if (value.is<int>()) {
    result = value.as<int>();
    return true;
  }
  if (value.is<long>()) {
    result = static_cast<int>(value.as<long>());
    return true;
  }
  return false;
}

// -------------------- API HANDLERS --------------------

void handleRoot() {
  server.send(
    200,
    "text/plain",
    "Micro Robot ESP32 is online. Use GET /status and POST /control."
  );
}

void handleStatus() {
  StaticJsonDocument<2048> doc;
  doc["online"] = true;
  doc["device"] = "Micro Robot";
  doc["robot"] = "3DOF + Gripper";
  doc["ip"] = WiFi.softAPIP().toString();
  doc["ssid"] = AP_SSID;
  doc["servo_count"] = SERVO_COUNT;
  doc["hardware_connected"] = false;
  doc["servo_output_enabled"] = ENABLE_SERVO_OUTPUT;
  doc["emergency_stop"] = emergencyStopped;
  doc["motion_active"] = motionActive;
  doc["self_test_active"] = selfTestActive;
  doc["self_test_completed"] = selfTestCompleted;
  doc["self_test_state"] = selfTestState;
  doc["self_test_current_servo"] =
      (selfTestActive && selfTestServoIndex >= 0 && selfTestServoIndex < SERVO_COUNT)
          ? JOINT_CONFIGS[selfTestServoIndex].motorId
          : "";
  doc["self_test_progress"] = selfTestCompleted
      ? SERVO_COUNT
      : (selfTestActive ? selfTestServoIndex : 0);
  doc["last_command"] = lastCommand;

  JsonArray angles = doc.createNestedArray("angles");
  JsonArray targets = doc.createNestedArray("targets");
  JsonArray channels = doc.createNestedArray("servo_channels");

  for (int i = 0; i < SERVO_COUNT; i++) {
    angles.add(currentAngle[i]);
    targets.add(targetAngle[i]);

    JsonObject channel = channels.createNestedObject();
    channel["id"] = JOINT_CONFIGS[i].motorId;
    channel["gpio"] = JOINT_CONFIGS[i].gpioPin;
    channel["min_angle"] = static_cast<int>(JOINT_CONFIGS[i].minAngle);
    channel["max_angle"] = static_cast<int>(JOINT_CONFIGS[i].maxAngle);
    channel["current_angle"] = currentAngle[i];
    channel["target_angle"] = targetAngle[i];
    channel["attached"] = servoAttached[i];
    channel["verified"] = false; // SG90 has no feedback signal.
  }

  doc["verified_servo_count"] = 0;
  sendJson(200, doc);
}

void handleControl() {
  StaticJsonDocument<512> doc;
  if (!readBody(doc)) {
    sendResult(400, false, lastError, false, false);
    return;
  }

  String type = doc["type"] | "";
  type.toLowerCase();

  Serial.printf(
    "[CONTROL] type=%s estop=%s self_test_active=%s self_test_phase=%d\n",
    type.c_str(),
    emergencyStopped ? "true" : "false",
    selfTestActive ? "true" : "false",
    selfTestPhase
  );

  if (type == "emergency_stop" || type == "estop") {
    emergencyStopped = true;
    preferences.putBool("estop", true);
    joystickActive = false;
    stopSelfTest("aborted_emergency_stop");
    motionActive = false;
    for (int i = 0; i < SERVO_COUNT; i++) {
      targetAngle[i] = currentAngle[i];
    }
    detachAllServos();
    lastCommand = "emergency_stop";
    Serial.printf("[ESTOP] estop=true all_servos_detached=true\n");
    sendResult(200, true, "Emergency stop activated", true, true);
    return;
  }

  if (type == "reset" || type == "resume") {
    emergencyStopped = false;
    preferences.putBool("estop", false);
    joystickActive = false;
    motionActive = false;
    anyStopIssued = false;
    for (int i = 0; i < SERVO_COUNT; i++) {
      targetAngle[i] = currentAngle[i];
      stopIssued[i] = false;
    }
    lastCommand = type;
    Serial.printf("[RESUME] command=%s estop=false targets_preserved=true\n", type.c_str());
    sendResult(200, true, "Emergency stop cleared. Controls are ready.", true, true);
    return;
  }

  if (type == "self_test_stop") {
    stopSelfTest("stopped");
    lastCommand = "self_test_stop";
    sendResult(200, true, "Startup self-test stopped", true, false);
    return;
  }

  if (emergencyStopped) {
    sendResult(423, false, "Motion locked by Emergency Stop", false, false);
    return;
  }

  if (type == "stop") {
    bool stopMask[SERVO_COUNT] = {false, false, false, false};

    if (doc.containsKey("motors")) {
      JsonArrayConst motors = doc["motors"].as<JsonArrayConst>();
      if (motors.isNull() || motors.size() == 0) {
        sendResult(400, false, "motors must be a non-empty array of motor IDs.", false, false);
        return;
      }
      for (JsonVariantConst item : motors) {
        String id = item.as<String>();
        int idx = jointIndex(id);
        if (idx < 0) {
          sendResult(400, false, "Unknown motor in stop motors array.", false, false);
          return;
        }
        stopMask[idx] = true;
      }
    } else if (doc.containsKey("motor") || doc.containsKey("actuator") || doc.containsKey("servo")) {
      String id = doc["motor"] | "";
      if (id.isEmpty()) id = doc["actuator"] | "";
      if (id.isEmpty()) id = doc["servo"] | "";
      int idx = jointIndex(id);
      if (idx < 0) {
        sendResult(400, false, "Unknown motor in stop request.", false, false);
        return;
      }
      stopMask[idx] = true;
    } else {
      for (int i = 0; i < SERVO_COUNT; i++) {
        stopMask[i] = true;
      }
    }

    Serial.printf(
      "[STOP_IN] self_test_active=%s joystickActive=%s motionActive=%s\n",
      selfTestActive ? "true" : "false",
      joystickActive ? "true" : "false",
      motionActive ? "true" : "false"
    );

    if (selfTestActive) {
      selfTestActive = false;
      selfTestState = "stopped";
    }
    if (stopMask[0] || stopMask[1]) {
      joystickActive = false;
    }

    for (int i = 0; i < SERVO_COUNT; i++) {
      if (stopMask[i]) {
        stopJointAtCurrentPosition(i, "STOP");
      }
    }

    anyStopIssued = true;
    lastStopTime = millis();
    motionActive = !allAtTarget();
    lastCommand = "stop";
    lastCommandTime = lastStopTime;
    Serial.printf(
      "[STOP_SUMMARY] motionActive=%s joystickActive=%s selfTestActive=%s\n",
      motionActive ? "true" : "false",
      joystickActive ? "true" : "false",
      selfTestActive ? "true" : "false"
    );
    sendResult(200, true, "Selected motors stopped and holding current angle", true, ENABLE_SERVO_OUTPUT);
    return;
  }

  if (type == "self_test") {
    if (selfTestActive) {
      sendResult(409, false, "Startup self-test is already running.", false, false);
      return;
    }

    int requestedDelta = doc["delta"] | DEFAULT_SELF_TEST_DELTA;
    int requestedDwell = doc["dwell_ms"] | DEFAULT_SELF_TEST_DWELL_MS;

    if (requestedDelta < 2 || requestedDelta > 5) {
      sendResult(400, false, "Self-test delta must be between 2 and 5 degrees.", false, false);
      return;
    }
    if (requestedDwell < 150 || requestedDwell > 1000) {
      sendResult(400, false, "Self-test dwell_ms must be between 150 and 1000.", false, false);
      return;
    }

    joystickActive = false;
    anyStopIssued = false;
    for (int i = 0; i < SERVO_COUNT; i++) {
      stopIssued[i] = false;
    }
    selfTestDelta = requestedDelta;
    selfTestDwellMs = requestedDwell;
    selfTestServoIndex = 0;
    selfTestPhase = 0;
    selfTestPhaseStarted = millis();
    selfTestCompleted = false;
    selfTestActive = true;
    motionStep = 2;
    selfTestState = selfTestStateForJoint(0);
    lastCommand = "self_test";
    setTarget(0, static_cast<int>(JOINT_CONFIGS[0].safeStartupAngle));

    Serial.printf(
      "[SELF_TEST] servo=%s GPIO=%d phase=0(start_home) target=%d attached=%s estop=%s\n",
      JOINT_CONFIGS[0].motorId,
      JOINT_CONFIGS[0].gpioPin,
      targetAngle[0],
      servoAttached[0] ? "yes" : "no",
      emergencyStopped ? "true" : "false"
    );

    sendResult(
      200,
      true,
      "Startup self-test started. Servos will be commanded sequentially.",
      true,
      ENABLE_SERVO_OUTPUT
    );
    return;
  }

  if (selfTestActive) {
    sendResult(
      409,
      false,
      "Startup self-test is running. Wait or stop it first.",
      false,
      false
    );
    return;
  }

  if (type == "servo") {
    String actuator = doc["motor"] | "";
    if (actuator.isEmpty()) actuator = doc["actuator"] | "";
    if (actuator.isEmpty()) actuator = doc["servo"] | "";

    int index = jointIndex(actuator);
    int angle;

    if (index < 0) {
      sendResult(
        400,
        false,
        "Unknown servo. Send motor J1/J2/J3/G1 or servo Base/Shoulder/Elbow/Gripper.",
        false,
        false
      );
      return;
    }

    if (!readInteger(doc["angle"], angle) || angle < 0 || angle > 180) {
      sendResult(400, false, "Angle must be an integer from 0 to 180.", false, false);
      return;
    }

    int speed = doc["speed"] | DEFAULT_SPEED_PCT;
    if (speed < 1 || speed > MAX_SPEED_PERCENT) {
      sendResult(400, false, "Speed must be between 1 and 100.", false, false);
      return;
    }

    if (anyStopIssued) {
      Serial.printf(
        "[CMD_AFTER_STOP] type=servo motor=%s dt_ms=%lu angle=%d speed=%d\n",
        JOINT_CONFIGS[index].motorId,
        millis() - lastStopTime,
        angle,
        speed
      );
    }
    joystickActive = false;
    stopIssued[index] = false;
    motionStep = map(speed, 1, 100, 1, 5);
    setTarget(index, angle);
    lastCommand = String("servo:") + JOINT_CONFIGS[index].motorId;
    lastCommandTime = millis();

    Serial.printf(
      "[SERVO] %s GPIO %d current=%d target=%d attached=%s\n",
      JOINT_CONFIGS[index].motorId,
      JOINT_CONFIGS[index].gpioPin,
      currentAngle[index],
      targetAngle[index],
      servoAttached[index] ? "yes" : "no"
    );

    sendResult(200, true, "Servo target accepted", true, ENABLE_SERVO_OUTPUT);
    return;
  }

  if (type == "gripper") {
    String actuator = doc["actuator"] | "G1";
    int index = jointIndex(actuator);
    if (index != 3) {
      sendResult(400, false, "Gripper actuator must be G1.", false, false);
      return;
    }

    String action = doc["action"] | "";
    action.toLowerCase();

    if (action == "stop") {
      targetAngle[3] = currentAngle[3];
      motionActive = !allAtTarget();
      lastCommand = "gripper:stop";
      sendResult(200, true, "Gripper stop target accepted", true, false);
      return;
    }

    bool open = doc["open"] | false;
    if (action == "open") {
      open = true;
    } else if (action == "close") {
      open = false;
    } else if (action != "") {
      sendResult(400, false, "Gripper action must be open, close, or stop.", false, false);
      return;
    }

    int angle = open
        ? static_cast<int>(GRIPPER_OPEN_ANGLE)
        : static_cast<int>(GRIPPER_CLOSE_ANGLE);
    if (anyStopIssued) {
      Serial.printf(
        "[CMD_AFTER_STOP] type=gripper motor=G1 dt_ms=%lu open=%s\n",
        millis() - lastStopTime,
        open ? "true" : "false"
      );
    }
    joystickActive = false;
    stopIssued[3] = false;
    setTarget(3, angle);
    lastCommand = open ? "gripper:open" : "gripper:close";
    lastCommandTime = millis();
    Serial.printf(
      "[GRIPPER] %s GPIO %d current=%d target=%d attached=%s estop=%s\n",
      JOINT_CONFIGS[3].motorId,
      JOINT_CONFIGS[3].gpioPin,
      currentAngle[3],
      targetAngle[3],
      servoAttached[3] ? "yes" : "no",
      emergencyStopped ? "true" : "false"
    );
    sendResult(
      200,
      true,
      open ? "Gripper open target accepted" : "Gripper close target accepted",
      true,
      ENABLE_SERVO_OUTPUT
    );
    return;
  }

  if (type == "joystick") {
    float rawX = 0.0f;
    float rawY = 0.0f;

    if (!readNumber(doc["x"], rawX) || !readNumber(doc["y"], rawY)) {
      sendResult(400, false, "Joystick x and y must be numeric.", false, false);
      return;
    }

    if (fabs(rawX) <= 1.0f && fabs(rawY) <= 1.0f) {
      rawX *= 100.0f;
      rawY *= 100.0f;
    }

    if (rawX < -100.0f || rawX > 100.0f ||
        rawY < -100.0f || rawY > 100.0f) {
      sendResult(
        400,
        false,
        "Joystick x/y must be normalized (-1..1) or percentages (-100..100).",
        false,
        false
      );
      return;
    }

    int x = static_cast<int>(lroundf(rawX));
    int y = static_cast<int>(lroundf(rawY));
    int speed = doc["speed"] | DEFAULT_SPEED_PCT;

    if (speed < 1 || speed > MAX_SPEED_PERCENT) {
      sendResult(400, false, "Speed must be between 1 and 100.", false, false);
      return;
    }

    Serial.printf(
      "[JOYSTICK_IN] rawX=%.2f rawY=%.2f x=%d y=%d speed=%d estop=%s\n",
      rawX,
      rawY,
      x,
      y,
      speed,
      emergencyStopped ? "true" : "false"
    );

    if (fabs(rawX) < 5.0f && fabs(rawY) < 5.0f) {
      stopJoystickAtNeutral("JOYSTICK_NEUTRAL");
      anyStopIssued = true;
      lastStopTime = millis();
      lastCommand = "joystick:neutral";
      lastCommandTime = lastStopTime;

      sendResult(200, true, "Joystick neutral: motors updated to 0, 0 (neutral)", true, ENABLE_SERVO_OUTPUT);
      return;
    }

    if (anyStopIssued) {
      Serial.printf(
        "[CMD_AFTER_STOP] type=joystick dt_ms=%lu x=%d y=%d speed=%d\n",
        millis() - lastStopTime,
        x,
        y,
        speed
      );
    }

    joystickActive = true;
    stopIssued[0] = false;
    stopIssued[1] = false;
    lastJoystickCommandTime = millis();
    motionStep = map(speed, 1, 100, 1, 5);

    int base = static_cast<int>(JOINT_CONFIGS[0].safeStartupAngle) + map(x, -100, 100, -55, 55);
    int shoulder = static_cast<int>(JOINT_CONFIGS[1].safeStartupAngle) + map(y, -100, 100, 40, -40);

    setTarget(0, base);
    setTarget(1, shoulder);
    lastCommand = "joystick";
    lastCommandTime = millis();

    Serial.printf(
      "[JOYSTICK] x=%d y=%d -> %s(GPIO %d)=%d(att=%s) %s(GPIO %d)=%d(att=%s) estop=%s\n",
      x,
      y,
      JOINT_CONFIGS[0].motorId,
      JOINT_CONFIGS[0].gpioPin,
      targetAngle[0],
      servoAttached[0] ? "yes" : "no",
      JOINT_CONFIGS[1].motorId,
      JOINT_CONFIGS[1].gpioPin,
      targetAngle[1],
      servoAttached[1] ? "yes" : "no",
      emergencyStopped ? "true" : "false"
    );

    sendResult(200, true, "Joystick targets accepted", true, ENABLE_SERVO_OUTPUT);
    return;
  }

  if (type == "preset") {
    JsonArrayConst angles = doc["angles"].as<JsonArrayConst>();
    if (angles.isNull() || angles.size() != SERVO_COUNT) {
      sendResult(400, false, "Preset requires exactly four angles: [J1,J2,J3,G1].", false, false);
      return;
    }

    int parsed[SERVO_COUNT];
    for (int i = 0; i < SERVO_COUNT; i++) {
      if (!readInteger(angles[i], parsed[i]) || parsed[i] < 0 || parsed[i] > 180) {
        sendResult(400, false, "Every preset angle must be an integer from 0 to 180.", false, false);
        return;
      }
    }

    int speed = doc["speed"] | DEFAULT_SPEED_PCT;
    if (speed < 1 || speed > MAX_SPEED_PERCENT) {
      sendResult(400, false, "Speed must be between 1 and 100.", false, false);
      return;
    }

    if (anyStopIssued) {
      Serial.printf("[CMD_AFTER_STOP] type=preset dt_ms=%lu\n", millis() - lastStopTime);
    }
    joystickActive = false;
    anyStopIssued = false;
    for (int i = 0; i < SERVO_COUNT; i++) {
      stopIssued[i] = false;
    }
    motionStep = map(speed, 1, 100, 1, 5);
    setAllTargets(parsed);
    lastCommand = "preset";
    lastCommandTime = millis();
    for (int i = 0; i < SERVO_COUNT; i++) {
      Serial.printf(
        "[PRESET] %s GPIO %d target=%d attached=%s estop=%s\n",
        JOINT_CONFIGS[i].motorId,
        JOINT_CONFIGS[i].gpioPin,
        targetAngle[i],
        servoAttached[i] ? "yes" : "no",
        emergencyStopped ? "true" : "false"
      );
    }
    sendResult(200, true, "Preset targets accepted", true, ENABLE_SERVO_OUTPUT);
    return;
  }

  if (type == "home") {
    if (anyStopIssued) {
      Serial.printf("[CMD_AFTER_STOP] type=home dt_ms=%lu\n", millis() - lastStopTime);
    }
    joystickActive = false;
    anyStopIssued = false;
    int home[SERVO_COUNT];
    for (int i = 0; i < SERVO_COUNT; i++) {
      stopIssued[i] = false;
      home[i] = static_cast<int>(JOINT_CONFIGS[i].safeStartupAngle);
    }
    setAllTargets(home);
    lastCommand = "home";
    for (int i = 0; i < SERVO_COUNT; i++) {
      Serial.printf(
        "[HOME] %s GPIO %d target=%d attached=%s estop=%s\n",
        JOINT_CONFIGS[i].motorId,
        JOINT_CONFIGS[i].gpioPin,
        targetAngle[i],
        servoAttached[i] ? "yes" : "no",
        emergencyStopped ? "true" : "false"
      );
    }
    sendResult(200, true, "Home targets accepted", true, ENABLE_SERVO_OUTPUT);
    return;
  }

  sendResult(400, false, "Unknown command type.", false, false);
}

// -------------------- SETUP / LOOP --------------------

void setup() {
  Serial.begin(115200);
  delay(500);

  preferences.begin("micro-robot", false);
  emergencyStopped = preferences.getBool("estop", false);

  for (int i = 0; i < SERVO_COUNT; i++) {
    currentAngle[i] = static_cast<int>(JOINT_CONFIGS[i].safeStartupAngle);
    targetAngle[i] = static_cast<int>(JOINT_CONFIGS[i].safeStartupAngle);
  }

  WiFi.mode(WIFI_AP);
  IPAddress localIp(AP_IP_ADDR);
  IPAddress gateway(AP_GATEWAY_ADDR);
  IPAddress subnet(AP_SUBNET_MASK);
  WiFi.softAPConfig(localIp, gateway, subnet);
  bool apStarted = WiFi.softAP(AP_SSID, AP_PASS);

  Serial.println();
  Serial.println("=================================");
  Serial.println("       MICRO ROBOT ESP32");
  Serial.println("       3DOF + GRIPPER");
  Serial.println("=================================");
  Serial.printf("Wi-Fi AP: %s\n", AP_SSID);
  Serial.printf("AP started: %s\n", apStarted ? "YES" : "NO");
  Serial.printf("IP address: %s\n", WiFi.softAPIP().toString().c_str());
  Serial.printf("Servo output enabled: %s\n", ENABLE_SERVO_OUTPUT ? "TRUE" : "FALSE");
  Serial.printf("Emergency stop persisted: %s\n", emergencyStopped ? "YES" : "NO");

  server.on("/", HTTP_GET, handleRoot);
  server.on("/status", HTTP_GET, handleStatus);
  server.on("/control", HTTP_POST, handleControl);
  server.onNotFound([]() {
    server.send(404, "application/json", "{\"ok\":false,\"message\":\"Not found\"}");
  });

  server.begin();
  Serial.println("HTTP server started on port 80.");
}

void loop() {
  server.handleClient();
  updateJoystickTimeout();
  updateMotion();
  updateSelfTest();
  delay(1);
}
