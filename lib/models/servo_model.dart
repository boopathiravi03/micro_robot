enum RobotJoint {
  base('M1', 'Base', 'BASE', 'MG996R'),
  shoulder('M2', 'Shoulder', 'SHOULDER', 'MG996R'),
  elbow('M3', 'Elbow', 'ELBOW', 'MG996R'),
  wrist('M4', 'Wrist', 'WRIST', 'MG90S'),
  gripper('M5', 'Gripper', 'GRIPPER', 'MG90S');

  final String motorId;
  final String key;
  final String label;
  final String servoType;

  const RobotJoint(this.motorId, this.key, this.label, this.servoType);
}

enum GripperIntent {
  open('OPEN'),
  close('CLOSE'),
  stop('STOP');

  final String label;
  const GripperIntent(this.label);
}

/// Preliminary v4 mechanical linkage design estimates for M5 (Gripper).
/// These are design targets only, NOT verified physical calibration limits.
class GripperReferenceTargets {
  static const double open80mmHornAngle = 75.0;
  static const double grip60mmHornAngle = 132.0;
  static const double closedLimitHornAngle = 172.0;
  static const String disclaimer =
      'Preliminary v4 design estimates (~75° open 80mm, ~132° grip 60mm, '
      '~172° closed). Not verified physical calibration limits.';
}

class ServoProfile {
  final String motorId;
  final String jointKey;
  final String label;
  final String servoType;
  final double logicalCenter;
  final double minLimit;
  final double maxLimit;
  final double minSpeedPercent;
  final double maxSpeedPercent;
  final bool isCalibrated;

  const ServoProfile({
    required this.motorId,
    required this.jointKey,
    required this.label,
    required this.servoType,
    this.logicalCenter = 90.0,
    this.minLimit = 0.0,
    this.maxLimit = 180.0,
    this.minSpeedPercent = 10.0,
    this.maxSpeedPercent = 100.0,
    this.isCalibrated = false,
  });

  ServoProfile copyWith({
    double? logicalCenter,
    double? minLimit,
    double? maxLimit,
    double? maxSpeedPercent,
    bool? isCalibrated,
  }) {
    return ServoProfile(
      motorId: motorId,
      jointKey: jointKey,
      label: label,
      servoType: servoType,
      logicalCenter: logicalCenter ?? this.logicalCenter,
      minLimit: minLimit ?? this.minLimit,
      maxLimit: maxLimit ?? this.maxLimit,
      minSpeedPercent: minSpeedPercent,
      maxSpeedPercent: maxSpeedPercent ?? this.maxSpeedPercent,
      isCalibrated: isCalibrated ?? this.isCalibrated,
    );
  }

  Map<String, dynamic> toJson() => {
    'motorId': motorId,
    'jointKey': jointKey,
    'logicalCenter': logicalCenter,
    'minLimit': minLimit,
    'maxLimit': maxLimit,
    'maxSpeedPercent': maxSpeedPercent,
    'isCalibrated': isCalibrated,
  };

  factory ServoProfile.fromJson(
    Map<String, dynamic> json,
    ServoProfile fallback,
  ) {
    return fallback.copyWith(
      logicalCenter:
          (json['logicalCenter'] as num?)?.toDouble() ?? fallback.logicalCenter,
      minLimit: (json['minLimit'] as num?)?.toDouble() ?? fallback.minLimit,
      maxLimit: (json['maxLimit'] as num?)?.toDouble() ?? fallback.maxLimit,
      maxSpeedPercent:
          (json['maxSpeedPercent'] as num?)?.toDouble() ??
          fallback.maxSpeedPercent,
      isCalibrated: json['isCalibrated'] as bool? ?? false,
    );
  }
}

/// Central configuration for Smart Robotic Arm v4.
class RobotV4Config {
  static Map<String, ServoProfile> defaultProfiles() {
    return {
      for (final joint in RobotJoint.values)
        joint.key: ServoProfile(
          motorId: joint.motorId,
          jointKey: joint.key,
          label: joint.label,
          servoType: joint.servoType,
        ),
    };
  }
}

class RobotPreset {
  final String id;
  final String name;
  final Map<String, double> angles;
  final bool isCustom;
  final bool isCalibrated;

  const RobotPreset({
    required this.id,
    required this.name,
    required this.angles,
    this.isCustom = false,
    this.isCalibrated = false,
  });

  bool isWithinProfiles(Map<String, ServoProfile> profiles) {
    for (final entry in angles.entries) {
      final profile = profiles[entry.key];
      if (profile == null) return false;
      if (entry.value < profile.minLimit || entry.value > profile.maxLimit) {
        return false;
      }
    }
    return true;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'angles': angles,
    'isCustom': isCustom,
    'isCalibrated': isCalibrated,
  };

  factory RobotPreset.fromJson(Map<String, dynamic> json) {
    return RobotPreset(
      id: json['id'] as String,
      name: json['name'] as String,
      angles: (json['angles'] as Map<String, dynamic>).map(
        (key, value) => MapEntry(key, (value as num).toDouble()),
      ),
      isCustom: json['isCustom'] as bool? ?? true,
      isCalibrated: json['isCalibrated'] as bool? ?? false,
    );
  }
}
