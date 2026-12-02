enum RobotJoint {
  base('J1', 'Base', 'BASE', '360° Continuous', 13, 35.0, 350),
  shoulder('J2', 'Shoulder', 'SHOULDER', '360° Continuous', 14, 35.0, 350),
  elbow('J3', 'Elbow', 'ELBOW', '360° Continuous', 25, 35.0, 350),
  gripper('G1', 'Gripper', 'GRIPPER', '360° Continuous', 26, 35.0, 350);

  final String motorId;
  final String key;
  final String label;
  final String servoType;
  final int defaultGpio;
  final double defaultMaxSpeedPercent;
  final int defaultPulseDurationMs;

  const RobotJoint(
    this.motorId,
    this.key,
    this.label,
    this.servoType,
    this.defaultGpio,
    this.defaultMaxSpeedPercent,
    this.defaultPulseDurationMs,
  );
}

enum MotorDirection {
  stop('STOP', 0),
  clockwise('CW', 1),
  counterClockwise('CCW', -1);

  final String label;
  final int sign;
  const MotorDirection(this.label, this.sign);
}

enum GripperIntent {
  open('OPEN'),
  close('CLOSE'),
  stop('STOP');

  final String label;
  const GripperIntent(this.label);
}

class ContinuousServoMotor {
  final String motorId;
  final String jointName;
  final int gpioPin;
  final MotorDirection direction;
  final double speedPercent;
  final bool isRunning;
  final Duration commandDuration;
  final String lastCommand;
  final int neutralPulseMicroseconds;

  const ContinuousServoMotor({
    required this.motorId,
    required this.jointName,
    required this.gpioPin,
    this.direction = MotorDirection.stop,
    this.speedPercent = 0.0,
    this.isRunning = false,
    this.commandDuration = const Duration(milliseconds: 350),
    this.lastCommand = 'STOP',
    this.neutralPulseMicroseconds = 1500,
  });

  double get signedSpeedPercent {
    if (!isRunning || direction == MotorDirection.stop || speedPercent <= 0) {
      return 0.0;
    }
    return direction == MotorDirection.clockwise ? speedPercent : -speedPercent;
  }

  /// Maps continuous direction and speed (0..100%) to the legacy firmware
  /// `angle` parameter around 90 (90 = stop, >90 = CW, <90 = CCW).
  /// This is strictly a speed-direction encoding, NOT a physical angle.
  int toLegacySpeedAngle() {
    if (!isRunning || direction == MotorDirection.stop || speedPercent <= 0.0) {
      return 90;
    }
    final delta = (speedPercent.clamp(1.0, 100.0) * 0.9).round().clamp(1, 90);
    return direction == MotorDirection.clockwise
        ? (90 + delta).clamp(91, 180)
        : (90 - delta).clamp(0, 89);
  }

  ContinuousServoMotor copyWith({
    MotorDirection? direction,
    double? speedPercent,
    bool? isRunning,
    Duration? commandDuration,
    String? lastCommand,
    int? neutralPulseMicroseconds,
  }) {
    return ContinuousServoMotor(
      motorId: motorId,
      jointName: jointName,
      gpioPin: gpioPin,
      direction: direction ?? this.direction,
      speedPercent: speedPercent ?? this.speedPercent,
      isRunning: isRunning ?? this.isRunning,
      commandDuration: commandDuration ?? this.commandDuration,
      lastCommand: lastCommand ?? this.lastCommand,
      neutralPulseMicroseconds:
          neutralPulseMicroseconds ?? this.neutralPulseMicroseconds,
    );
  }
}

class ServoProfile {
  final String motorId;
  final String jointKey;
  final String label;
  final String servoType;
  final int gpioPin;
  final int neutralPulseMicroseconds;
  final double minSpeedPercent;
  final double maxSpeedPercent;
  final int defaultDurationMs;
  final bool isCalibrated;

  const ServoProfile({
    required this.motorId,
    required this.jointKey,
    required this.label,
    this.servoType = '360° Continuous',
    this.gpioPin = 13,
    this.neutralPulseMicroseconds = 1500,
    this.minSpeedPercent = 0.0,
    this.maxSpeedPercent = 35.0,
    this.defaultDurationMs = 350,
    this.isCalibrated = false,
  });

  ServoProfile copyWith({
    int? neutralPulseMicroseconds,
    double? maxSpeedPercent,
    int? defaultDurationMs,
    bool? isCalibrated,
  }) {
    return ServoProfile(
      motorId: motorId,
      jointKey: jointKey,
      label: label,
      servoType: servoType,
      gpioPin: gpioPin,
      neutralPulseMicroseconds:
          neutralPulseMicroseconds ?? this.neutralPulseMicroseconds,
      minSpeedPercent: minSpeedPercent,
      maxSpeedPercent: maxSpeedPercent ?? this.maxSpeedPercent,
      defaultDurationMs: defaultDurationMs ?? this.defaultDurationMs,
      isCalibrated: isCalibrated ?? this.isCalibrated,
    );
  }

  Map<String, dynamic> toJson() => {
    'motorId': motorId,
    'jointKey': jointKey,
    'gpioPin': gpioPin,
    'neutralPulseMicroseconds': neutralPulseMicroseconds,
    'maxSpeedPercent': maxSpeedPercent,
    'defaultDurationMs': defaultDurationMs,
    'isCalibrated': isCalibrated,
  };

  factory ServoProfile.fromJson(
    Map<String, dynamic> json,
    ServoProfile fallback,
  ) {
    return fallback.copyWith(
      neutralPulseMicroseconds:
          (json['neutralPulseMicroseconds'] as num?)?.toInt() ??
          fallback.neutralPulseMicroseconds,
      maxSpeedPercent:
          (json['maxSpeedPercent'] as num?)?.toDouble().clamp(5.0, 100.0) ??
          fallback.maxSpeedPercent,
      defaultDurationMs:
          (json['defaultDurationMs'] as num?)?.toInt().clamp(50, 3000) ??
          fallback.defaultDurationMs,
      isCalibrated: json['isCalibrated'] as bool? ?? false,
    );
  }
}

/// Central configuration for Smart Robotic Arm – 3DOF (4 × 360° Continuous Servos).
class Robot3DofConfig {
  static const double defaultInitialSpeedLimit = 35.0;

  static Map<String, ServoProfile> defaultProfiles() {
    return {
      for (final joint in RobotJoint.values)
        joint.key: ServoProfile(
          motorId: joint.motorId,
          jointKey: joint.key,
          label: joint.label,
          servoType: joint.servoType,
          gpioPin: joint.defaultGpio,
          maxSpeedPercent: joint.defaultMaxSpeedPercent,
          defaultDurationMs: joint.defaultPulseDurationMs,
        ),
    };
  }

  static Map<String, ContinuousServoMotor> defaultMotors() {
    return {
      for (final joint in RobotJoint.values)
        joint.key: ContinuousServoMotor(
          motorId: joint.motorId,
          jointName: joint.key,
          gpioPin: joint.defaultGpio,
          commandDuration: Duration(milliseconds: joint.defaultPulseDurationMs),
        ),
    };
  }
}

class TimedMotorStep {
  final String motorId;
  final String jointKey;
  final MotorDirection direction;
  final int speedPercent;
  final int durationMs;
  final String? gripperAction; // 'open' | 'close' | 'stop'

  const TimedMotorStep({
    required this.motorId,
    required this.jointKey,
    required this.direction,
    required this.speedPercent,
    required this.durationMs,
    this.gripperAction,
  });

  String get summary {
    if (gripperAction != null) {
      return '$motorId $jointKey: ${gripperAction!.toUpperCase()} (${durationMs}ms)';
    }
    return '$motorId $jointKey: ${direction.label} $speedPercent% for ${durationMs}ms';
  }

  Map<String, dynamic> toJson() => {
    'motorId': motorId,
    'jointKey': jointKey,
    'direction': direction.name,
    'speedPercent': speedPercent,
    'durationMs': durationMs,
    if (gripperAction != null) 'gripperAction': gripperAction,
  };

  factory TimedMotorStep.fromJson(Map<String, dynamic> json) {
    final rawDir = json['direction'] as String? ?? 'stop';
    final dir = MotorDirection.values.firstWhere(
      (d) => d.name == rawDir,
      orElse: () => MotorDirection.stop,
    );
    return TimedMotorStep(
      motorId: json['motorId'] as String? ?? 'J1',
      jointKey: json['jointKey'] as String? ?? 'Base',
      direction: dir,
      speedPercent: ((json['speedPercent'] as num?)?.toInt() ?? 25).clamp(
        0,
        100,
      ),
      durationMs: ((json['durationMs'] as num?)?.toInt() ?? 250).clamp(
        50,
        3000,
      ),
      gripperAction: json['gripperAction'] as String?,
    );
  }
}

class RobotPreset {
  final String id;
  final String name;
  final String description;
  final List<TimedMotorStep> steps;
  final bool isCustom;

  const RobotPreset({
    required this.id,
    required this.name,
    this.description = '',
    required this.steps,
    this.isCustom = false,
  });

  bool isWithinProfiles(Map<String, ServoProfile> profiles) {
    final validKeys = {for (final j in RobotJoint.values) j.key};
    return steps.isNotEmpty &&
        steps.every(
          (s) =>
              validKeys.contains(s.jointKey) &&
              s.speedPercent >= 0 &&
              s.speedPercent <= 100 &&
              s.durationMs >= 50 &&
              s.durationMs <= 3000,
        );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'steps': steps.map((s) => s.toJson()).toList(),
    'isCustom': isCustom,
  };

  factory RobotPreset.fromJson(Map<String, dynamic> json) {
    final rawSteps = json['steps'] as List<dynamic>? ?? const [];
    final validKeys = {for (final j in RobotJoint.values) j.key};
    final parsedSteps = rawSteps
        .whereType<Map>()
        .map((m) => TimedMotorStep.fromJson(Map<String, dynamic>.from(m)))
        .where((s) => validKeys.contains(s.jointKey))
        .toList();

    return RobotPreset(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      description: json['description'] as String? ?? '',
      steps: parsedSteps,
      isCustom: json['isCustom'] as bool? ?? true,
    );
  }
}
