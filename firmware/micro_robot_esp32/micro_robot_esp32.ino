#include <WiFi.h>
#include <WebServer.h>
#include <ArduinoJson.h>

// ============================================================================
// Micro Robot 3DOF – Phase 2 ESP32 HTTP Control Firmware (DRY-RUN ONLY)
//
// SAFETY NOTICE:
// - NO servo libraries (ESP32Servo) are included.
// - NO LEDC/PWM outputs are initialized or attached.
// - NO servo GPIO pins are energized.
// - hardware_connected remains false at all times in Phase 2.
// - Physical movement requests are validated and rejected with
//   hardware_not_connected (dry-run only).
// ============================================================================

static const char* AP_SSID = "MicroRobot";
static const char* AP_PASS = "MicroRobot@2026";
static const IPAddress AP_IP(192, 168, 4, 1);
static const IPAddress AP_GATEWAY(192, 168, 4, 1);
static const IPAddress AP_SUBNET(255, 255, 255, 0);

static const bool HARDWARE_CONNECTED = false;
static const int SERVO_COUNT = 4;

WebServer server(80);

struct JointProfile {
  const char* motorId;
  const char* jointKey;
  const char* servoType;
  float minLimit;
  float maxLimit;
  float logicalCenter;
};

// Matches Flutter Robot3DofConfig / RobotJoint exactly (3 x MG996R + 1 x MG90S)
static const JointProfile JOINTS[SERVO_COUNT] = {
  {"J1", "Base",     "MG996R", 0.0f, 180.0f, 90.0f},
  {"J2", "Shoulder", "MG996R", 0.0f, 180.0f, 90.0f},
  {"J3", "Elbow",    "MG996R", 0.0f, 180.0f, 90.0f},
  {"G1", "Gripper",  "MG90S",  0.0f, 180.0f, 90.0f},
};

static bool emergencyStopped = false;

void sendJsonResponse(int statusCode, JsonDocument& doc) {
  String out;
  serializeJson(doc, out);
  server.send(statusCode, "application/json", out);
}

void sendErrorResponse(
  int statusCode,
  const char* errorCode,
  const char* message,
  bool dryRun = true
) {
  StaticJsonDocument<384> doc;
  doc["ok"] = false;
  doc["dry_run"] = dryRun;
  doc["executed"] = false;
  doc["error"] = errorCode;
  doc["message"] = message;
  doc["hardware_connected"] = HARDWARE_CONNECTED;
  doc["emergency_stopped"] = emergencyStopped;
  sendJsonResponse(statusCode, doc);
}

const JointProfile* findJoint(const char* motorId, const char* jointKey) {
  for (int i = 0; i < SERVO_COUNT; i++) {
    const bool motorMatches =
        (motorId == nullptr || strlen(motorId) == 0 ||
         strcmp(JOINTS[i].motorId, motorId) == 0);
    const bool keyMatches =
        (jointKey == nullptr || strlen(jointKey) == 0 ||
         strcmp(JOINTS[i].jointKey, jointKey) == 0);

    if ((motorId != nullptr && strlen(motorId) > 0 &&
         jointKey != nullptr && strlen(jointKey) > 0 &&
         motorMatches && keyMatches)) {
      return &JOINTS[i];
    }
    if ((motorId == nullptr || strlen(motorId) == 0) &&
        jointKey != nullptr && strlen(jointKey) > 0 && keyMatches) {
      return &JOINTS[i];
    }
    if ((jointKey == nullptr || strlen(jointKey) == 0) &&
        motorId != nullptr && strlen(motorId) > 0 && motorMatches) {
      return &JOINTS[i];
    }
  }
  return nullptr;
}

bool isValidSpeed(JsonVariantConst speedVar, int& outSpeed) {
  if (speedVar.isNull()) {
    outSpeed = 50;
    return true;
  }
  if (!speedVar.is<int>() && !speedVar.is<float>() && !speedVar.is<double>()) {
    return false;
  }
  const float speedVal = speedVar.as<float>();
  if (speedVal < 10.0f || speedVal > 100.0f) {
    return false;
  }
  outSpeed = static_cast<int>(roundf(speedVal));
  return true;
}

// Preserved GET /
void handleRoot() {
  server.send(
    200,
    "text/plain",
    "Micro Robot ESP32 HTTP Server Online (Dry-Run Mode)"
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
  doc["hardware_connected"] = HARDWARE_CONNECTED;
  sendJsonResponse(200, doc);
}

void handleEmergencyStopCommand() {
  emergencyStopped = true;

  StaticJsonDocument<256> doc;
  doc["ok"] = true;
  doc["dry_run"] = true;
  doc["executed"] = false;
  doc["type"] = "emergency_stop";
  doc["emergency_stopped"] = true;
  doc["hardware_connected"] = HARDWARE_CONNECTED;
  doc["message"] = "Emergency Stop latched (dry-run; no physical servos attached).";
  sendJsonResponse(200, doc);
}

void handleResetCommand() {
  if (emergencyStopped) {
    sendErrorResponse(
      423,
      "emergency_stop_active",
      "Reset blocked while Emergency Stop is active. Do not move joints automatically."
    );
    return;
  }

  // Phase 2: Never move joints to 90 degrees or energize hardware.
  sendErrorResponse(
    409,
    "hardware_not_connected",
    "Reset validated in dry-run only; no joints moved because hardware_connected=false."
  );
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
  if (strlen(motorId) == 0 && strlen(servoKey) == 0) {
    sendErrorResponse(
      400,
      "unknown_actuator",
      "Missing actuator identifier ('motor' or 'servo')."
    );
    return;
  }

  const JointProfile* joint = findJoint(motorId, servoKey);
  if (joint == nullptr) {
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
      angle < joint->minLimit || angle > joint->maxLimit) {
    sendErrorResponse(
      400,
      "angle_out_of_limits",
      "Angle outside valid 0-180 or calibrated joint limits."
    );
    return;
  }

  int speed = 50;
  if (!isValidSpeed(root["speed"], speed)) {
    sendErrorResponse(
      400,
      "invalid_speed",
      "Speed must be between 10 and 100."
    );
    return;
  }

  // Validated, but physical execution is disabled in Phase 2 dry-run.
  StaticJsonDocument<384> doc;
  doc["ok"] = false;
  doc["dry_run"] = true;
  doc["executed"] = false;
  doc["error"] = "hardware_not_connected";
  doc["message"] =
      "Valid servo command parsed (dry-run only; no physical movement executed).";
  doc["hardware_connected"] = HARDWARE_CONNECTED;
  JsonObject validated = doc.createNestedObject("validated");
  validated["type"] = "servo";
  validated["motor"] = joint->motorId;
  validated["servo"] = joint->jointKey;
  validated["angle"] = angle;
  validated["speed"] = speed;
  sendJsonResponse(409, doc);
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

  int speed = 50;
  if (!isValidSpeed(root["speed"], speed)) {
    sendErrorResponse(
      400,
      "invalid_speed",
      "Speed must be between 10 and 100."
    );
    return;
  }

  StaticJsonDocument<384> doc;
  doc["ok"] = false;
  doc["dry_run"] = true;
  doc["executed"] = false;
  doc["error"] = "hardware_not_connected";
  doc["message"] =
      "Valid joystick command parsed (dry-run only; no physical movement executed).";
  doc["hardware_connected"] = HARDWARE_CONNECTED;
  JsonObject validated = doc.createNestedObject("validated");
  validated["type"] = "joystick";
  validated["x"] = x;
  validated["y"] = y;
  validated["speed"] = speed;
  sendJsonResponse(409, doc);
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

  StaticJsonDocument<384> doc;
  doc["ok"] = false;
  doc["dry_run"] = true;
  doc["executed"] = false;
  doc["error"] = "hardware_not_connected";
  doc["message"] =
      "Valid gripper command parsed (dry-run only; no physical movement executed).";
  doc["hardware_connected"] = HARDWARE_CONNECTED;
  JsonObject validated = doc.createNestedObject("validated");
  validated["type"] = "gripper";
  validated["actuator"] = "G1";
  validated["action"] = action;
  sendJsonResponse(409, doc);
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
      "Unsupported command type. Allowed: servo, joystick, gripper, emergency_stop, reset."
    );
  }
}

void setup() {
  Serial.begin(115200);
  delay(100);

  WiFi.mode(WIFI_AP);
  WiFi.softAPConfig(AP_IP, AP_GATEWAY, AP_SUBNET);
  WiFi.softAP(AP_SSID, AP_PASS);

  server.on("/", HTTP_GET, handleRoot);
  server.on("/status", HTTP_GET, handleStatus);
  server.on("/control", HTTP_POST, handleControl);

  server.begin();
  Serial.println("Micro Robot ESP32 HTTP Server started (Phase 2 DRY-RUN ONLY).");
}

void loop() {
  server.handleClient();
}
