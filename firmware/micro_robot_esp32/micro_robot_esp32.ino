/*
  MICRO ROBOT - ESP32 CONTINUOUS-ROTATION SERVO FIRMWARE
  Board: ESP32 DevKit V1 / ESP32-WROOM
  Servos: 4 x continuous-rotation 360-degree servos
  J1 Base GPIO 13 | J2 Shoulder GPIO 14 | J3 Elbow GPIO 25 | G1 Gripper GPIO 26

  IMPORTANT:
  - Continuous-rotation servos are SPEED controlled, not angle/position controlled.
  - 1500 us is the nominal stop pulse. Each servo may need individual calibration.
  - Initial speed range is deliberately limited to +/- 80 us around neutral.
  - Four servos require a separate regulated 5V supply (2-3A or more).
  - Connect servo supply GND to ESP32 GND.
  - Software emergency stop is not a physical power disconnect.
  - No position feedback is available; reported angles are command compatibility fields.
*/

#include <WiFi.h>
#include <WebServer.h>
#include <ESP32Servo.h>
#include <ArduinoJson.h>
#include <Preferences.h>
#include <math.h>

// -------------------- CONFIGURATION --------------------

#define ENABLE_SERVO_OUTPUT true

static const char* AP_SSID = "MicroRobot";
static const char* AP_PASS = "MicroRobot@2026";
static const uint16_t HTTP_PORT = 80;

static const int SERVO_PWM_FREQ_HZ = 50;
static const int SERVO_MIN_PULSE_US = 1000;
static const int SERVO_MAX_PULSE_US = 2000;

// Tune each neutral pulse if a servo creeps at STOP.
// Start at 1500. Adjust in 2-5 us increments after individual testing.
static const int SERVO_NEUTRAL_US[4] = {1500, 1500, 1500, 1500};

// Conservative speed limit. Increase only after safe testing.
static const int MAX_SPEED_OFFSET_US = 80;
static const int SELF_TEST_SPEED_PERCENT = 25;
static const int DEFAULT_SELF_TEST_DWELL_MS = 250;
static const unsigned long JOYSTICK_TIMEOUT_MS = 350;
static const unsigned long COMMAND_PULSE_MS = 350;
static const unsigned long GRIPPER_PULSE_MS = 350;

static const int SERVO_COUNT = 4;
static const int PIN_J1_BASE = 13;
static const int PIN_J2_SHOULDER = 14;
static const int PIN_J3_ELBOW = 25;
static const int PIN_G1_GRIPPER = 26;

struct JointConfig {
  const char* motorId;
  const char* jointKey;
  int gpioPin;
  bool inverted;
};

static const JointConfig JOINT_CONFIGS[SERVO_COUNT] = {
  {"J1", "Base",     PIN_J1_BASE,     false},
  {"J2", "Shoulder", PIN_J2_SHOULDER, false},
  {"J3", "Elbow",    PIN_J3_ELBOW,    false},
  {"G1", "Gripper",  PIN_G1_GRIPPER,  false}
};

// -------------------- GLOBALS --------------------

WebServer server(HTTP_PORT);
Preferences preferences;
Servo servos[SERVO_COUNT];

bool servoAttached[SERVO_COUNT] = {false, false, false, false};
bool emergencyStopped = false;
bool joystickActive = false;
bool selfTestActive = false;
bool selfTestCompleted = false;
bool motionActive = false;

int currentAngle[SERVO_COUNT] = {90, 90, 90, 90}; // compatibility: 90 = STOP
int targetAngle[SERVO_COUNT]  = {90, 90, 90, 90}; // compatibility: 90 = STOP
int currentSpeedPercent[SERVO_COUNT] = {0, 0, 0, 0};

unsigned long motorStopAt[SERVO_COUNT] = {0, 0, 0, 0};
unsigned long lastJoystickCommandTime = 0;
unsigned long lastCommandTime = 0;

int selfTestServoIndex = 0;
int selfTestPhase = 0;
int selfTestPulseMs = DEFAULT_SELF_TEST_DWELL_MS;
unsigned long selfTestPhaseStarted = 0;
String selfTestState = "idle";

String lastCommand = "none";
String lastError = "";

// -------------------- BASIC HELPERS --------------------

int jointIndex(const String& id) {
  for (int i = 0; i < SERVO_COUNT; ++i) {
    if (id.equalsIgnoreCase(JOINT_CONFIGS[i].motorId) ||
        id.equalsIgnoreCase(JOINT_CONFIGS[i].jointKey)) return i;
  }
  return -1;
}

bool readNumber(JsonVariantConst value, float& result) {
  if (value.is<float>() || value.is<double>() ||
      value.is<int>() || value.is<long>()) {
    result = value.as<float>();
    return true;
  }
  return false;
}

bool readInteger(JsonVariantConst value, int& result) {
  if (value.is<int>() || value.is<long>()) {
    result = value.as<int>();
    return true;
  }
  return false;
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

// -------------------- CONTINUOUS SERVO CONTROL --------------------

void attachServo(int index) {
  if (!ENABLE_SERVO_OUTPUT || index < 0 || index >= SERVO_COUNT ||
      servoAttached[index]) return;

  servos[index].setPeriodHertz(SERVO_PWM_FREQ_HZ);
  bool ok = servos[index].attach(
    JOINT_CONFIGS[index].gpioPin,
    SERVO_MIN_PULSE_US,
    SERVO_MAX_PULSE_US
  );
  servoAttached[index] = ok;

  if (servoAttached[index]) {
    // Immediately issue the calibrated neutral pulse after attaching.
    servos[index].writeMicroseconds(SERVO_NEUTRAL_US[index]);
  }

  Serial.printf("[ATTACH] %s GPIO %d: %s, neutral=%dus\n",
    JOINT_CONFIGS[index].motorId,
    JOINT_CONFIGS[index].gpioPin,
    servoAttached[index] ? "attached" : "FAILED",
    SERVO_NEUTRAL_US[index]);
}

void writeNeutral(int index) {
  if (index < 0 || index >= SERVO_COUNT) return;

  currentSpeedPercent[index] = 0;
  currentAngle[index] = 90;
  targetAngle[index] = 90;
  motorStopAt[index] = 0;

  if (ENABLE_SERVO_OUTPUT && !emergencyStopped) {
    attachServo(index);
    if (servoAttached[index]) {
      servos[index].writeMicroseconds(SERVO_NEUTRAL_US[index]);
    }
  }
}

void stopAllMotors() {
  joystickActive = false;
  motionActive = false;
  for (int i = 0; i < SERVO_COUNT; ++i) {
    writeNeutral(i);
  }
}

void detachAllServos() {
  for (int i = 0; i < SERVO_COUNT; ++i) {
    if (servoAttached[i]) {
      servos[i].detach();
      servoAttached[i] = false;
    }
    currentSpeedPercent[i] = 0;
    currentAngle[i] = 90;
    targetAngle[i] = 90;
    motorStopAt[i] = 0;
  }
  motionActive = false;
  joystickActive = false;
}

int pulseForSpeed(int index, int speedPercent) {
  speedPercent = constrain(speedPercent, -100, 100);
  if (JOINT_CONFIGS[index].inverted) speedPercent = -speedPercent;

  int offset = map(abs(speedPercent), 0, 100, 0, MAX_SPEED_OFFSET_US);
  if (speedPercent < 0) offset = -offset;
  return constrain(SERVO_NEUTRAL_US[index] + offset,
                   SERVO_MIN_PULSE_US, SERVO_MAX_PULSE_US);
}

void setMotorSpeed(int index, int speedPercent, unsigned long durationMs = 0) {
  if (index < 0 || index >= SERVO_COUNT || emergencyStopped ||
      !ENABLE_SERVO_OUTPUT) return;

  speedPercent = constrain(speedPercent, -100, 100);
  if (abs(speedPercent) < 3) {
    writeNeutral(index);
    return;
  }

  attachServo(index);
  if (!servoAttached[index]) return;

  int pulse = pulseForSpeed(index, speedPercent);
  servos[index].writeMicroseconds(pulse);

  currentSpeedPercent[index] = speedPercent;
  currentAngle[index] = constrain(90 + speedPercent * 9 / 10, 0, 180);
  targetAngle[index] = currentAngle[index];
  motorStopAt[index] = durationMs > 0 ? millis() + durationMs : 0;
  motionActive = true;

  Serial.printf("[MOTOR] %s GPIO=%d speed=%d%% pulse=%dus duration=%lu\n",
    JOINT_CONFIGS[index].motorId,
    JOINT_CONFIGS[index].gpioPin,
    speedPercent, pulse, durationMs);
}

// Existing Flutter servo API sends angle 0..180.
// For continuous servos, 90 means STOP; below/above 90 means reverse/forward.
int commandAngleToSpeed(int angle, int speedLimit) {
  angle = constrain(angle, 0, 180);
  int signedValue = angle - 90;
  int magnitude = map(abs(signedValue), 0, 90, 0, speedLimit);
  return signedValue < 0 ? -magnitude : magnitude;
}

void updateTimedStops() {
  unsigned long now = millis();
  for (int i = 0; i < SERVO_COUNT; ++i) {
    if (motorStopAt[i] != 0 &&
        static_cast<long>(now - motorStopAt[i]) >= 0) {
      writeNeutral(i);
      Serial.printf("[AUTO_STOP] %s neutral pulse sent\n",
                    JOINT_CONFIGS[i].motorId);
    }
  }

  motionActive = false;
  for (int i = 0; i < SERVO_COUNT; ++i) {
    if (currentSpeedPercent[i] != 0) {
      motionActive = true;
      break;
    }
  }
}

void updateJoystickTimeout() {
  if (!joystickActive || emergencyStopped || selfTestActive) return;

  if (millis() - lastJoystickCommandTime >= JOYSTICK_TIMEOUT_MS) {
    writeNeutral(0);
    writeNeutral(1);
    joystickActive = false;
    Serial.println("[JOYSTICK_TIMEOUT] J1 and J2 stopped with neutral pulses.");
  }
}

// -------------------- STARTUP MOTOR TEST --------------------
// Continuous-rotation servos have no home angle. This test briefly runs each
// motor forward, stops, runs reverse, then stops before testing the next motor.
// It deliberately does NOT claim to return a joint to a physical home position.

void stopSelfTest(const String& reason) {
  selfTestActive = false;
  stopAllMotors();
  selfTestState = reason;
}

void updateSelfTest() {
  if (!selfTestActive || emergencyStopped) return;

  unsigned long now = millis();
  unsigned long elapsed = now - selfTestPhaseStarted;
  int idx = selfTestServoIndex;

  if (idx < 0 || idx >= SERVO_COUNT) {
    stopSelfTest("failed");
    return;
  }

  switch (selfTestPhase) {
    case 0: // Forward pulse
      setMotorSpeed(idx, SELF_TEST_SPEED_PERCENT);
      selfTestPhase = 1;
      selfTestPhaseStarted = now;
      Serial.printf("[SELF_TEST] %s forward pulse\n", JOINT_CONFIGS[idx].motorId);
      break;

    case 1:
      if (elapsed >= static_cast<unsigned long>(selfTestPulseMs)) {
        writeNeutral(idx);
        selfTestPhase = 2;
        selfTestPhaseStarted = now;
      }
      break;

    case 2: // Neutral pause
      if (elapsed >= 250) {
        setMotorSpeed(idx, -SELF_TEST_SPEED_PERCENT);
        selfTestPhase = 3;
        selfTestPhaseStarted = now;
        Serial.printf("[SELF_TEST] %s reverse pulse\n", JOINT_CONFIGS[idx].motorId);
      }
      break;

    case 3:
      if (elapsed >= static_cast<unsigned long>(selfTestPulseMs)) {
        writeNeutral(idx);
        selfTestPhase = 4;
        selfTestPhaseStarted = now;
      }
      break;

    case 4:
      if (elapsed >= 350) {
        Serial.printf("[SELF_TEST] %s test completed and stopped\n",
                      JOINT_CONFIGS[idx].motorId);
        selfTestServoIndex++;
        if (selfTestServoIndex >= SERVO_COUNT) {
          stopAllMotors();
          selfTestActive = false;
          selfTestCompleted = true;
          selfTestState = "completed";
          lastCommand = "self_test_completed";
          Serial.println("[SELF_TEST] All four motors tested and stopped.");
        } else {
          selfTestState = selfTestStateForJoint(selfTestServoIndex);
          selfTestPhase = 0;
          selfTestPhaseStarted = now;
        }
      }
      break;
  }
}

// -------------------- HTTP RESPONSE HELPERS --------------------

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
  doc["hardware_connected"] = false;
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

// -------------------- API HANDLERS --------------------

void handleRoot() {
  server.send(200, "text/plain",
    "Micro Robot continuous-servo controller is online. GET /status, POST /control.");
}

void handleStatus() {
  StaticJsonDocument<2048> doc;
  doc["online"] = true;
  doc["device"] = "Micro Robot";
  doc["robot"] = "3DOF + Gripper";
  doc["servo_mode"] = "continuous_rotation_speed_control";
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
      ? JOINT_CONFIGS[selfTestServoIndex].motorId : "";
  doc["self_test_progress"] = selfTestCompleted
      ? SERVO_COUNT : (selfTestActive ? selfTestServoIndex : 0);
  doc["last_command"] = lastCommand;

  JsonArray angles = doc.createNestedArray("angles");
  JsonArray targets = doc.createNestedArray("targets");
  JsonArray channels = doc.createNestedArray("servo_channels");

  for (int i = 0; i < SERVO_COUNT; ++i) {
    angles.add(currentAngle[i]);
    targets.add(targetAngle[i]);

    JsonObject channel = channels.createNestedObject();
    channel["id"] = JOINT_CONFIGS[i].motorId;
    channel["gpio"] = JOINT_CONFIGS[i].gpioPin;
    channel["min_angle"] = 0;
    channel["max_angle"] = 180;
    channel["current_angle"] = currentAngle[i];
    channel["target_angle"] = targetAngle[i];
    channel["speed_percent"] = currentSpeedPercent[i];
    channel["direction"] = currentSpeedPercent[i] > 0
        ? "clockwise"
        : (currentSpeedPercent[i] < 0 ? "counter_clockwise" : "stop");
    channel["running"] = (currentSpeedPercent[i] != 0);
    channel["neutral_pulse_us"] = SERVO_NEUTRAL_US[i];
    channel["neutral_us"] = SERVO_NEUTRAL_US[i];
    channel["attached"] = servoAttached[i];
    channel["verified"] = false;
  }

  doc["verified_servo_count"] = 0;
  sendJson(200, doc);
}

void handleControl() {
  StaticJsonDocument<768> doc;
  if (!readBody(doc)) {
    sendResult(400, false, lastError, false, false);
    return;
  }

  String type = doc["type"] | "";
  type.toLowerCase();

  Serial.printf("[CONTROL] type=%s estop=%s selftest=%s\n",
    type.c_str(), emergencyStopped ? "true" : "false",
    selfTestActive ? "true" : "false");

  // Emergency stop is always accepted, even if a test is running.
  if (type == "emergency_stop" || type == "estop") {
    emergencyStopped = true;
    preferences.putBool("estop", true);
    selfTestActive = false;
    selfTestCompleted = false;
    detachAllServos();
    lastCommand = "emergency_stop";
    Serial.println("[ESTOP] PWM outputs detached. Use physical power cutoff if needed.");
    sendResult(200, true, "Emergency stop activated; outputs detached.", true, true);
    return;
  }

  if (type == "reset" || type == "resume") {
    emergencyStopped = false;
    preferences.putBool("estop", false);
    detachAllServos();
    lastCommand = type;
    sendResult(200, true, "Emergency stop cleared. Motors remain stopped.", true, true);
    return;
  }

  if (type == "self_test_stop") {
    stopSelfTest("stopped");
    lastCommand = "self_test_stop";
    sendResult(200, true, "Startup motor test stopped.", true, false);
    return;
  }

  if (emergencyStopped) {
    sendResult(423, false, "Motion locked by Emergency Stop.", false, false);
    return;
  }

  if (type == "self_test") {
    if (selfTestActive) {
      sendResult(409, false, "Startup motor test is already running.", false, false);
      return;
    }

    int requestedDwell = doc["dwell_ms"] | DEFAULT_SELF_TEST_DWELL_MS;
    if (requestedDwell < 150 || requestedDwell > 1000) {
      sendResult(400, false, "dwell_ms must be between 150 and 1000.", false, false);
      return;
    }

    stopAllMotors();
    joystickActive = false;
    selfTestPulseMs = requestedDwell;
    selfTestServoIndex = 0;
    selfTestPhase = 0;
    selfTestPhaseStarted = millis();
    selfTestCompleted = false;
    selfTestActive = true;
    selfTestState = selfTestStateForJoint(0);
    lastCommand = "self_test";
    sendResult(200, true,
      "Sequential continuous-servo test started: short forward/reverse pulses with stops.",
      true, ENABLE_SERVO_OUTPUT);
    return;
  }

  if (selfTestActive) {
    sendResult(409, false, "Startup motor test is running. Wait or stop it first.", false, false);
    return;
  }

  if (type == "joystick") {
    float rawX = 0.0f, rawY = 0.0f;
    if (!readNumber(doc["x"], rawX) || !readNumber(doc["y"], rawY)) {
      sendResult(400, false, "Joystick x and y must be numeric.", false, false);
      return;
    }

    if (fabs(rawX) <= 1.0f && fabs(rawY) <= 1.0f) {
      rawX *= 100.0f;
      rawY *= 100.0f;
    }

    if (rawX < -100 || rawX > 100 || rawY < -100 || rawY > 100) {
      sendResult(400, false, "Joystick values must be -1..1 or -100..100.", false, false);
      return;
    }

    int speed = doc["speed"] | 50;
    if (speed < 0 || speed > 100) {
      sendResult(400, false, "Speed must be between 0 and 100.", false, false);
      return;
    }

    if (speed == 0 || (fabs(rawX) < 5.0f && fabs(rawY) < 5.0f)) {
      writeNeutral(0);
      writeNeutral(1);
      joystickActive = false;
      lastCommand = "joystick:neutral";
      lastCommandTime = millis();
      Serial.println("[JOYSTICK] Neutral input -> J1 and J2 neutral pulses.");
      sendResult(200, true, "Joystick neutral: both motors stopped.", true, true);
      return;
    }

    // Preserve the existing app axis mapping: X -> Base, Y -> Shoulder.
    // Scale joystick deflection by user speed setting and conservative pulse limit.
    int baseSpeed = (int)lroundf(rawX * speed / 100.0f);
    int shoulderSpeed = (int)lroundf(-rawY * speed / 100.0f);

    setMotorSpeed(0, baseSpeed);
    setMotorSpeed(1, shoulderSpeed);
    joystickActive = true;
    lastJoystickCommandTime = millis();
    lastCommandTime = millis();
    lastCommand = "joystick";

    sendResult(200, true, "Joystick motor speeds accepted.", true, ENABLE_SERVO_OUTPUT);
    return;
  }

  if (type == "servo") {
    String actuator = doc["motor"] | "";
    if (actuator.isEmpty()) actuator = doc["actuator"] | "";
    if (actuator.isEmpty()) actuator = doc["servo"] | "";
    int index = jointIndex(actuator);
    int angle = 90;

    if (index < 0 || !readInteger(doc["angle"], angle) || angle < 0 || angle > 180) {
      sendResult(400, false, "Send a valid motor (J1/J2/J3/G1) and angle 0..180.", false, false);
      return;
    }

    int speedLimit = doc["speed"] | 50;
    if (speedLimit < 0 || speedLimit > 100) {
      sendResult(400, false, "Speed must be between 0 and 100.", false, false);
      return;
    }

    int durationMs = doc["duration_ms"] | static_cast<int>(COMMAND_PULSE_MS);
    if (durationMs < 50 || durationMs > 2000) {
      sendResult(400, false, "duration_ms must be between 50 and 2000.", false, false);
      return;
    }

    joystickActive = false;
    if (speedLimit == 0 || angle == 90) {
      writeNeutral(index);
      lastCommand = String("servo:") + JOINT_CONFIGS[index].motorId + ":stop";
      lastCommandTime = millis();
      sendResult(200, true, "Motor stopped with neutral pulse.", true, true);
      return;
    }

    int signedSpeed = commandAngleToSpeed(angle, speedLimit);
    setMotorSpeed(index, signedSpeed, static_cast<unsigned long>(durationMs));
    lastCommand = String("servo:") + JOINT_CONFIGS[index].motorId;
    lastCommandTime = millis();
    sendResult(200, true,
      "Continuous-servo speed pulse accepted; automatic stop is scheduled.",
      true, ENABLE_SERVO_OUTPUT);
    return;
  }

  if (type == "gripper") {
    String actuator = doc["actuator"] | "G1";
    if (jointIndex(actuator) != 3) {
      sendResult(400, false, "Gripper actuator must be G1.", false, false);
      return;
    }

    String action = doc["action"] | "";
    action.toLowerCase();

    if (action == "stop") {
      writeNeutral(3);
      lastCommand = "gripper:stop";
      sendResult(200, true, "Gripper stopped.", true, true);
      return;
    }

    bool open = doc["open"] | false;
    if (action == "open") open = true;
    else if (action == "close") open = false;
    else if (action != "") {
      sendResult(400, false, "Gripper action must be open, close, or stop.", false, false);
      return;
    }

    // Direction is configurable by changing this sign if the linkage is reversed.
    int gripperSpeed = open ? 35 : -35;
    setMotorSpeed(3, gripperSpeed, GRIPPER_PULSE_MS);
    lastCommand = open ? "gripper:open" : "gripper:close";
    sendResult(200, true,
      "Gripper timed movement started; it will stop automatically. Adjust pulse duration for your linkage.",
      true, ENABLE_SERVO_OUTPUT);
    return;
  }

  if (type == "home") {
    // A continuous-rotation motor has no absolute home position.
    stopAllMotors();
    lastCommand = "home";
    sendResult(200, true,
      "All continuous-rotation motors stopped. Physical home positioning is not available without feedback.",
      true, true);
    return;
  }

  if (type == "preset") {
    sendResult(409, false,
      "Angle presets are not supported by continuous-rotation servos. Use timed motor movements instead.",
      false, false);
    return;
  }

  sendResult(400, false, "Unknown command type.", false, false);
}

// -------------------- SETUP / LOOP --------------------

void setup() {
  Serial.begin(115200);
  delay(400);

  preferences.begin("micro-robot", false);
  emergencyStopped = preferences.getBool("estop", false);

  // No servo is attached at boot, so there is no unexpected startup rotation.
  WiFi.mode(WIFI_AP);
  IPAddress localIp(192, 168, 4, 1);
  IPAddress gateway(192, 168, 4, 1);
  IPAddress subnet(255, 255, 255, 0);
  WiFi.softAPConfig(localIp, gateway, subnet);
  bool apStarted = WiFi.softAP(AP_SSID, AP_PASS);

  Serial.println();
  Serial.println("==============================================");
  Serial.println(" MICRO ROBOT - CONTINUOUS SERVO CONTROLLER");
  Serial.println("==============================================");
  Serial.printf("Wi-Fi AP: %s\n", AP_SSID);
  Serial.printf("AP started: %s\n", apStarted ? "YES" : "NO");
  Serial.printf("IP address: %s\n", WiFi.softAPIP().toString().c_str());
  Serial.printf("Servo output enabled: %s\n", ENABLE_SERVO_OUTPUT ? "TRUE" : "FALSE");
  Serial.printf("Emergency stop persisted: %s\n", emergencyStopped ? "YES" : "NO");
  Serial.println("Neutral pulse defaults: 1500 us per servo.");
  Serial.println("No motors are attached or commanded during boot.");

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
  updateTimedStops();
  updateSelfTest();
  delay(1);
}
