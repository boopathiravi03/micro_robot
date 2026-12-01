#pragma once

#include <Arduino.h>

// ============================================================================
// Micro Robot 3DOF – ESP32-WROOM Firmware Configuration
//
// HANDOVER SAFETY GATE:
// Keep ENABLE_PHYSICAL_SERVOS set to false until the Hardware Department has:
// 1. Verified external 5V-6V regulated servo power supply (>= 5A recommended).
// 2. Connected Servo PSU GND and ESP32 GND to a common ground.
// 3. Verified physical GPIO pin assignments below against the ESP32-WROOM PCB.
// 4. Detached mechanical horns / linkages for initial single-joint testing.
// ============================================================================
#define ENABLE_PHYSICAL_SERVOS false

// Wi-Fi Access Point Configuration
static const char* AP_SSID = "MicroRobot";
static const char* AP_PASS = "MicroRobot@2026";
static const uint16_t HTTP_PORT = 80;

// SoftAP Network Configuration
#define AP_IP_ADDR      192, 168, 4, 1
#define AP_GATEWAY_ADDR 192, 168, 4, 1
#define AP_SUBNET_MASK  255, 255, 255, 0

// ============================================================================
// GPIO Pin Assignments (PENDING HARDWARE DEPARTMENT PINOUT CONFIRMATION)
// Set to -1 while unverified. Do NOT use GPIO 6-11 (flash) or 34-39 (input-only).
// Safe PWM-capable ESP32-WROOM candidates to verify: 13, 14, 25, 26, 27, 32, 33.
// ============================================================================
static const int PIN_J1_BASE     = -1; // MG996R
static const int PIN_J2_SHOULDER = -1; // MG996R
static const int PIN_J3_ELBOW    = -1; // MG996R
static const int PIN_G1_GRIPPER  = -1; // MG90S

// Servo PWM & Speed Configuration
static const int SERVO_PWM_FREQ_HZ  = 50;
static const int SERVO_MIN_PULSE_US = 500;
static const int SERVO_MAX_PULSE_US = 2500;
static const int MIN_SPEED_PERCENT  = 10;
static const int MAX_SPEED_PERCENT  = 100;
static const int DEFAULT_SPEED_PCT  = 50;

// Gripper commanded target angles (confirm against physical G1 linkage)
static const float GRIPPER_OPEN_ANGLE  = 120.0f;
static const float GRIPPER_CLOSE_ANGLE = 45.0f;

static const int SERVO_COUNT = 4;

struct JointConfig {
  const char* motorId;
  const char* jointKey;
  const char* servoType;
  int gpioPin;
  float minAngle;
  float maxAngle;
  float safeStartupAngle;
  bool inverted;
};

// Matches Flutter Robot3DofConfig / RobotJoint (3 x MG996R + 1 x MG90S)
static const JointConfig JOINT_CONFIGS[SERVO_COUNT] = {
  {"J1", "Base",     "MG996R", PIN_J1_BASE,     0.0f, 180.0f, 90.0f, false},
  {"J2", "Shoulder", "MG996R", PIN_J2_SHOULDER, 0.0f, 180.0f, 90.0f, false},
  {"J3", "Elbow",    "MG996R", PIN_J3_ELBOW,    0.0f, 180.0f, 90.0f, false},
  {"G1", "Gripper",  "MG90S",  PIN_G1_GRIPPER,  0.0f, 180.0f, 90.0f, false},
};
