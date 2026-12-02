#ifndef MICRO_ROBOT_CONFIG_H
#define MICRO_ROBOT_CONFIG_H

#include <Arduino.h>

// Micro Robot: 3DOF + gripper, 4 x SG90 positional servos.
// Verify the GPIO wiring and mechanical safe ranges before powering the arm.
// ============================================================================
// Micro Robot 3DOF – ESP32-WROOM Firmware Configuration
//
// ACTUAL HARDWARE CONFIGURATION:
// - J1 Base     : SG90 on GPIO 13 (safe limits 35-145 deg)
// - J2 Shoulder : SG90 on GPIO 14 (safe limits 55-125 deg)
// - J3 Elbow    : SG90 on GPIO 25 (safe limits 55-125 deg)
// - G1 Gripper  : SG90 on GPIO 26 (safe limits 70-115 deg)
//
// POWER & SAFETY NOTICE:
// - Power 4 x SG90 servos from an external regulated 5V supply (>= 2A-3A)
//   with common GND to the ESP32 and a physical power cutoff switch.
// - SG90 has 3 wires (Signal, VCC, GND) and provides NO position feedback;
//   hardware_connected remains false because no position sensor exists.
// ============================================================================

#define ENABLE_SERVO_OUTPUT true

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

// Default Self-Test Parameters
static const int DEFAULT_SELF_TEST_DELTA    = 3;
static const int DEFAULT_SELF_TEST_DWELL_MS = 250;

// Gripper commanded target angles
static const float GRIPPER_OPEN_ANGLE  = 115.0f;
static const float GRIPPER_CLOSE_ANGLE = 70.0f;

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
  {"J1", "Base",     "SG90", PIN_J1_BASE,     35.0f, 145.0f, 90.0f, false},
  {"J2", "Shoulder", "SG90", PIN_J2_SHOULDER, 55.0f, 125.0f, 90.0f, false},
  {"J3", "Elbow",    "SG90", PIN_J3_ELBOW,    55.0f, 125.0f, 90.0f, false},
  {"G1", "Gripper",  "SG90", PIN_G1_GRIPPER,  70.0f, 115.0f, 90.0f, false},
};

#endif // MICRO_ROBOT_CONFIG_H
