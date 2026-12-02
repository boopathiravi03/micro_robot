import 'servo_model.dart';

enum PresentRepeatMode {
  playOnce('PLAY ONCE'),
  repeatN('REPEAT N TIMES'),
  continuous('CONTINUOUS');

  final String label;
  const PresentRepeatMode(this.label);
}

class PresentCommand {
  final int offsetMs;
  final Map<String, dynamic> payload;

  const PresentCommand({required this.offsetMs, required this.payload});

  bool get isCompatibleWith3Dof {
    final type = payload['type'] as String?;
    if (type == 'joystick') {
      return !payload.containsKey('wrist') && !payload.containsKey('elbow');
    }
    if (type == 'servo') {
      final servo = payload['servo'] as String?;
      final motor = payload['motor'] as String?;
      return servo != 'Wrist' &&
          motor != 'M4' &&
          motor != 'M5' &&
          const {'Base', 'Shoulder', 'Elbow', 'Gripper'}.contains(servo);
    }
    if (type == 'gripper') {
      return true;
    }
    return false;
  }

  bool isWithinProfiles(Map<String, ServoProfile> profiles) {
    if (!isCompatibleWith3Dof) return false;
    final type = payload['type'] as String?;
    if (type == 'servo') {
      final servo = payload['servo'] as String?;
      final angle = (payload['angle'] as num?)?.toDouble();
      final profile = servo != null ? profiles[servo] : null;
      if (profile == null || angle == null) return false;
      return angle >= profile.minLimit && angle <= profile.maxLimit;
    }
    return true;
  }

  Map<String, dynamic> toJson() => {'offsetMs': offsetMs, 'payload': payload};

  factory PresentCommand.fromJson(Map<String, dynamic> json) {
    return PresentCommand(
      offsetMs: (json['offsetMs'] as num?)?.toInt() ?? 0,
      payload: Map<String, dynamic>.from(json['payload'] as Map),
    );
  }
}

class RobotPresent {
  final String id;
  final String name;
  final DateTime createdAt;
  final List<PresentCommand> commands;
  final int totalDurationMs;
  final String recordingMode; // 'manual' | 'demo'
  final String robotConfig;

  const RobotPresent({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.commands,
    required this.totalDurationMs,
    required this.recordingMode,
    this.robotConfig = '3DOF_4ACTUATOR',
  });

  bool get isDemoRecording => recordingMode == 'demo';

  bool get isCompatibleWith3Dof =>
      commands.every((cmd) => cmd.isCompatibleWith3Dof);

  bool isWithinProfiles(Map<String, ServoProfile> profiles) =>
      commands.every((cmd) => cmd.isWithinProfiles(profiles));

  RobotPresent copyWith({String? name}) {
    return RobotPresent(
      id: id,
      name: name ?? this.name,
      createdAt: createdAt,
      commands: commands,
      totalDurationMs: totalDurationMs,
      recordingMode: recordingMode,
      robotConfig: robotConfig,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'createdAt': createdAt.toIso8601String(),
    'commands': commands.map((c) => c.toJson()).toList(),
    'totalDurationMs': totalDurationMs,
    'recordingMode': recordingMode,
    'robotConfig': robotConfig,
  };

  factory RobotPresent.fromJson(Map<String, dynamic> json) {
    final rawCommands = json['commands'] as List<dynamic>? ?? const [];
    return RobotPresent(
      id: json['id'] as String,
      name: json['name'] as String,
      createdAt:
          DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
      commands: rawCommands
          .map(
            (item) =>
                PresentCommand.fromJson(Map<String, dynamic>.from(item as Map)),
          )
          .toList(),
      totalDurationMs: (json['totalDurationMs'] as num?)?.toInt() ?? 0,
      recordingMode: json['recordingMode'] as String? ?? 'demo',
      robotConfig: json['robotConfig'] as String? ?? '3DOF_4ACTUATOR',
    );
  }
}
