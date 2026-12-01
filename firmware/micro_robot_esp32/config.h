#pragma once

#include <Arduino.h>

// ============================================================================
// Micro Robot 3DOF – ESP32-WROOM Firmware Configuration
//
// ACTUAL HARDWARE CONFIGURATION:
// - J1 Base     : SG90 on GPIO 13
// - J2 Shoulder : SG90 on GPIO 14
// - J3 Elbow    : SG90 on GPIO 25
// - G1 Gripper  : SG90 on GPIO 26
//
// POWER & SAFETY NOTICE:
// - A single SG90 may work briefly during a low-load test, but four SG90
//   motors must NOT be powered through the ESP32 3.3V output or assumed USB
//   capacity. Use an external regulated 5V servo supply (>= 2A-3A) with a
//   common GND and a physical power cutoff switch.
// - Keep SERVO_OUTPUT_ENABLED false until power wiring is verified.
// - SG90 has only 3 wires (Signal, VCC, GND) and provides NO electrical
//   connection feedback; hardware_connected remains false unless external
//   sensing hardware is added.
// ============================================================================
#define SERVO_OUTPUT_ENABLED false

// Wi-Fi Access Point Configuration
static const char* AP_SSID = "MicroRobot";
static const char* AP_PASS = "MicroRobot@2026";
static const uint16_t HTTP_PORT = 80;

// SoftAP Network Configuration
#define AP_IP_ADDR      192, 168, 4, 1
#define AP_GATEWAY_ADDR 192, 168, 4, 1
#define AP_SUBNET_MASK  255, 255, 255, 0

// Verified GPIO Pin Assignments (SG90 x 4)
static const int PIN_J1_BASE     = 13;
static const int PIN_J2_SHOULDER = 14;
static const int PIN_J3_ELBOW    = 25;
static const int PIN_G1_GRIPPER  = 26;

// Servo PWM & Speed Configuration
static const int SERVO_PWM_FREQ_HZ  = 50;
static const int SERVO_MIN_PULSE_US = 500;
static const int SERVO_MAX_PULSE_US = 2400;
static const int MIN_SPEED_PERCENT  = 10;
static const int MAX_SPEED_PERCENT  = 100;
static const int DEFAULT_SPEED_PCT  = 50;

// Conservative SG90 individual test sweep angles (never assume 0-180 is safe)
static const int TEST_CENTER_ANGLE = 90;
static const int TEST_MIN_ANGLE    = 80;
static const int TEST_MAX_ANGLE    = 100;
static const int TEST_STEP_DELAY_MS = 250;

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

static const JointConfig JOINT_CONFIGS[SERVO_COUNT] = {
  {"J1", "Base",     "SG90", PIN_J1_BASE,     0.0f, 180.0f, 90.0f, false},
  {"J2", "Shoulder", "SG90", PIN_J2_SHOULDER, 0.0f, 180.0f, 90.0f, false},
  {"J3", "Elbow",    "SG90", PIN_J3_ELBOW,    0.0f, 180.0f, 90.0f, false},
  {"G1", "Gripper",  "SG90", PIN_G1_GRIPPER,  0.0f, 180.0f, 90.0f, false},
};
