#include <WiFi.h>
#include <WebServer.h>
#include <ArduinoJson.h>
#include "config.h"

#if ENABLE_PHYSICAL_SERVOS
  #include <ESP32Servo.h>
#endif

// ============================================================================
// Micro Robot 3DOF – ESP32-WROOM HTTP Control Firmware
//
// Compatible with ESP32 Arduino Core 2.x / 3.x + ArduinoJson + ESP32Servo.
// When ENABLE_PHYSICAL_SERVOS is false (default handover state), zero PWM
// channels are attached or energized and hardware_connected stays false.
// ============================================================================

static const IPAddress AP_IP(AP_IP_ADDR);
static const IPAddress AP_GATEWAY(AP_GATEWAY_ADDR);
static const IPAddress AP_SUBNET(AP_SUBNET_MASK);

WebServer server(HTTP_PORT);

static bool emergencyStopped = false;
static bool hardwareAttached = false;
static float commandedAngles[SERVO_COUNT] = {90.0f, 90.0f, 90.0f, 90.0f};
static float targetAngles[SERVO_COUNT]    = {90.0f, 90.0f, 90.0f, 90.0f};
static int activeSpeedPercent = DEFAULT_SPEED_PCT;

#if ENABLE_PHYSICAL_SERVOS
static Servo servos[SERVO_COUNT];
#endif

bool isHardwareConnected() {
#if ENABLE_PHYSICAL_SERVOS
  if (!hardwareAttached) return false;
  for (int i = 0; i < SERVO_COUNT; i++) {
    if (!servos[i].attached()) return false;
  }
  return true;
#else
  return false;
#endif
}

void attachVerifiedHardwareIfEnabled() {
#if ENABLE_PHYSICAL_SERVOS
  for (int i = 0; i < SERVO_COUNT; i++) {
    if (JOINT_CONFIGS[i].gpioPin < 0) {
      hardwareAttached = false;
      return;
    }
  }
  bool allOk = true;
  for (int i = 0; i < SERVO_COUNT; i++) {
    servos[i].setPeriodHertz(SERVO_PWM_FREQ_HZ);
    const int channel = servos[i].attach(
      JOINT_CONFIGS[i].gpioPin,
      SERVO_MIN_PULSE_US,
      SERVO_MAX_PULSE_US
    );
    if (channel < 0 || !servos[i].attached()) {
      allOk = false;
    }
    commandedAngles[i] = JOINT_CONFIGS[i].safeStartupAngle;
    targetAngles[i] = JOINT_CONFIGS[i].safeStartupAngle;
    // Note: Do NOT command sudden movement on boot.
  }
  hardwareAttached = allOk;
#else
  hardwareAttached = false;
#endif
}

void detachHardwareServos() {
#if ENABLE_PHYSICAL_SERVOS
  for (int i = 0; i < SERVO_COUNT; i++) {
    if (servos[i].attached()) {
      servos[i].detach();
    }
  }
#endif
  hardwareAttached = false;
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
  StaticJsonDocument<384> doc;
  doc["ok"] = false;
  doc["accepted"] = accepted;
  doc["executed"] = false;
  doc["dry_run"] = !isHardwareConnected();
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

bool writeJointSetpoint(int idx, float angle) {
  targetAngles[idx] = angle;
#if ENABLE_PHYSICAL_SERVOS
  if (!isHardwareConnected() || emergencyStopped) {
    return false;
  }
  const float physicalAngle = applyDirection(idx, angle);
  servos[idx].write(static_cast<int>(roundf(physicalAngle)));
  commandedAngles[idx] = angle;
  return true;
#else
  (void)applyDirection(idx, angle);
  return false;
#endif
}

// Preserved GET /
void handleRoot() {
  server.send(
    200,
    "text/plain",
    isHardwareConnected()
      ? "Micro Robot ESP32 HTTP Server Online"
      : "Micro Robot ESP32 HTTP Server Online (Dry-Run Mode)"
  );
}

// Preserved GET /status exact contract
void handleStatus() {
  StaticJsonDocument<256> doc;
  doc["device"] = "Micro Robot ESP32";
  doc["status"] = "online";
  doc["wifi"] = "connected";
  doc["ip"] = "192.168.4.1";
  doc["mode"] = "manual";
  doc["servo_count"] = SERVO_COUNT;
  doc["hardware_connected"] = isHardwareConnected();
  sendJsonResponse(200, doc);
}

void handleEmergencyStopCommand() {
  emergencyStopped = true;
  // Hold current setpoints and detach PWM outputs if physical servos are enabled.
  for (int i = 0; i < SERVO_COUNT; i++) {
    targetAngles[i] = commandedAngles[i];
  }
  detachHardwareServos();

  StaticJsonDocument<256> doc;
  doc["ok"] = true;
  doc["accepted"] = true;
  doc["executed"] = false;
  doc["dry_run"] = !isHardwareConnected();
  doc["type"] = "emergency_stop";
  doc["emergency_stopped"] = true;
  doc["hardware_connected"] = isHardwareConnected();
  doc["message"] =
      "Emergency Stop latched. Software E-stop is not a substitute for physical power isolation.";
  sendJsonResponse(200, doc);
}

void handleClearEmergencyStopCommand() {
  emergencyStopped = false;
#if ENABLE_PHYSICAL_SERVOS
  attachVerifiedHardwareIfEnabled();
#endif

  StaticJsonDocument<256> doc;
  doc["ok"] = true;
  doc["accepted"] = true;
  doc["executed"] = false;
  doc["dry_run"] = !isHardwareConnected();
  doc["type"] = "clear_emergency_stop";
  doc["emergency_stopped"] = false;
  doc["hardware_connected"] = isHardwareConnected();
  doc["message"] = "Emergency Stop cleared. No automatic joint movement performed.";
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

  if (!isHardwareConnected()) {
    sendErrorResponse(
      409,
      "hardware_not_connected",
      "Reset validated in dry-run only; no joints moved because hardware_connected=false.",
      true
    );
    return;
  }

  // Never automatically jump joints to 90 degrees during reset.
  StaticJsonDocument<256> doc;
  doc["ok"] = true;
  doc["accepted"] = true;
  doc["executed"] = false;
  doc["dry_run"] = false;
  doc["type"] = "reset";
  doc["hardware_connected"] = true;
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
    sendErrorResponse(
      400,
      "invalid_speed",
      "Speed must be between 10 and 100."
    );
    return;
  }
  activeSpeedPercent = speed;

  if (!isHardwareConnected()) {
    sendErrorResponse(
      409,
      "hardware_not_connected",
      "Valid servo command parsed (dry-run only; hardware_connected=false).",
      true
    );
    return;
  }

  const bool executed = writeJointSetpoint(idx, angle);
  StaticJsonDocument<384> doc;
  doc["ok"] = true;
  doc["accepted"] = true;
  doc["executed"] = executed;
  doc["dry_run"] = false;
  doc["type"] = "servo";
  doc["motor"] = JOINT_CONFIGS[idx].motorId;
  doc["servo"] = JOINT_CONFIGS[idx].jointKey;
  doc["commanded_angle"] = angle;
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
    sendErrorResponse(
      400,
      "invalid_speed",
      "Speed must be between 10 and 100."
    );
    return;
  }
  activeSpeedPercent = speed;

  if (!isHardwareConnected()) {
    sendErrorResponse(
      409,
      "hardware_not_connected",
      "Valid joystick command parsed (dry-run only; hardware_connected=false).",
      true
    );
    return;
  }

  // Map normalized [-1.0, 1.0] to calibrated Base (J1) & Shoulder (J2) spans.
  const float baseHalf =
      (JOINT_CONFIGS[0].maxAngle - JOINT_CONFIGS[0].minAngle) / 2.0f;
  const float shoulderHalf =
      (JOINT_CONFIGS[1].maxAngle - JOINT_CONFIGS[1].minAngle) / 2.0f;
  const float baseAngle = JOINT_CONFIGS[0].safeStartupAngle + x * baseHalf;
  const float shoulderAngle =
      JOINT_CONFIGS[1].safeStartupAngle + y * shoulderHalf;

  const bool okBase = writeJointSetpoint(0, baseAngle);
  const bool okShoulder = writeJointSetpoint(1, shoulderAngle);

  StaticJsonDocument<384> doc;
  doc["ok"] = true;
  doc["accepted"] = true;
  doc["executed"] = (okBase && okShoulder);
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

  if (!isHardwareConnected()) {
    sendErrorResponse(
      409,
      "hardware_not_connected",
      "Valid gripper command parsed (dry-run only; hardware_connected=false).",
      true
    );
    return;
  }

  bool executed = false;
  if (strcmp(action, "OPEN") == 0) {
    executed = writeJointSetpoint(3, GRIPPER_OPEN_ANGLE);
  } else if (strcmp(action, "CLOSE") == 0) {
    executed = writeJointSetpoint(3, GRIPPER_CLOSE_ANGLE);
  } else {
    targetAngles[3] = commandedAngles[3];
    executed = false;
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
      "Unsupported command type. Allowed: servo, joystick, gripper, emergency_stop, clear_emergency_stop, reset."
    );
  }
}

void setup() {
  Serial.begin(115200);
  delay(100);

  // Attach hardware ONLY if ENABLE_PHYSICAL_SERVOS is true and GPIOs are valid.
  attachVerifiedHardwareIfEnabled();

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
