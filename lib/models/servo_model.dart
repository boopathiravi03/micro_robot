enum RobotJoint {
  base('J1', 'Base', 'BASE', 'SG90', 13, 35.0, 145.0),
  shoulder('J2', 'Shoulder', 'SHOULDER', 'SG90', 14, 55.0, 125.0),
  elbow('J3', 'Elbow', 'ELBOW', 'SG90', 25, 55.0, 125.0),
  gripper('G1', 'Gripper', 'GRIPPER', 'SG90', 26, 70.0, 115.0);

  final String motorId;
  final String key;
  final String label;
  final String servoType;
  final int defaultGpio;
  final double defaultMinLimit;
  final double defaultMaxLimit;

  const RobotJoint(
    this.motorId,
    this.key,
    this.label,
    this.servoType,
    this.defaultGpio,
    this.defaultMinLimit,
    this.defaultMaxLimit,
  );
}

enum GripperIntent {
  open('OPEN'),
  close('CLOSE'),
  stop('STOP');

  final String label;
  const GripperIntent(this.label);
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
    this.servoType = 'Pending hardware confirmation',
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

/// Central configuration for Smart Robotic Arm – 3DOF (4 × SG90).
class Robot3DofConfig {
  static Map<String, ServoProfile> defaultProfiles() {
    return {
      for (final joint in RobotJoint.values)
        joint.key: ServoProfile(
          motorId: joint.motorId,
          jointKey: joint.key,
          label: joint.label,
          servoType: joint.servoType,
          minLimit: joint.defaultMinLimit,
          maxLimit: joint.defaultMaxLimit,
        ),
    };
  }
}

class RobotPreset {
  final String id;
  final String name;
  final Map<String, double> angles;
  final GripperIntent gripperState;
  final bool isCustom;
  final bool isCalibrated;

  const RobotPreset({
    required this.id,
    required this.name,
    required this.angles,
    this.gripperState = GripperIntent.open,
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
    'gripperState': gripperState.label,
    'isCustom': isCustom,
    'isCalibrated': isCalibrated,
  };

  factory RobotPreset.fromJson(Map<String, dynamic> json) {
    final validKeys = {for (final j in RobotJoint.values) j.key};
    final rawAngles = json['angles'] as Map<String, dynamic>;
    final migratedAngles = <String, double>{};
    for (final entry in rawAngles.entries) {
      // Do not silently map removed joints (e.g. Wrist) to another joint.
      if (validKeys.contains(entry.key)) {
        migratedAngles[entry.key] = (entry.value as num).toDouble();
      }
    }

    final rawGripper = json['gripperState'] as String?;
    final gripperState = GripperIntent.values.firstWhere(
      (g) => g.label == rawGripper,
      orElse: () => GripperIntent.open,
    );

    return RobotPreset(
      id: json['id'] as String,
      name: json['name'] as String,
      angles: migratedAngles,
      gripperState: gripperState,
      isCustom: json['isCustom'] as bool? ?? true,
      isCalibrated: json['isCalibrated'] as bool? ?? false,
    );
  }
}
