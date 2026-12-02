#pragma once

// ============================================================================
// Micro Robot 3DOF – Continuous-Rotation Servo Reference Configuration
//
// ACTUAL HARDWARE CONFIGURATION (4 x 360-degree continuous-rotation servos):
// - J1 Base     : GPIO 13 (speed & direction control, nominal stop 1500 us)
// - J2 Shoulder : GPIO 14 (speed & direction control, nominal stop 1500 us)
// - J3 Elbow    : GPIO 25 (speed & direction control, nominal stop 1500 us)
// - G1 Gripper  : GPIO 26 (speed & direction control, nominal stop 1500 us)
//
// NOTE:
// - Continuous-rotation servos do NOT support absolute angle positioning.
// - micro_robot_esp32.ino is self-contained and compiles independently in
//   Arduino IDE without requiring this header.
// - Power 4 servos from an external regulated 5V supply (>= 2A-3A) with
//   common GND to the ESP32 and a physical power cutoff switch.
// ============================================================================
#define ENABLE_SERVO_OUTPUT true

static const char* AP_SSID = "MicroRobot";
static const char* AP_PASS = "MicroRobot@2026";
static const uint16_t HTTP_PORT = 80;

static const int PIN_J1_BASE     = 13;
static const int PIN_J2_SHOULDER = 14;
static const int PIN_J3_ELBOW    = 25;
static const int PIN_G1_GRIPPER  = 26;

static const int SERVO_PWM_FREQ_HZ   = 50;
static const int SERVO_MIN_PULSE_US  = 1000;
static const int SERVO_MAX_PULSE_US  = 2000;
static const int MAX_SPEED_OFFSET_US = 80;
