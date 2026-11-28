class RobotPreset {
  final String id;
  final String name;
  final Map<String, double> angles;
  final bool isCustom;

  const RobotPreset({
    required this.id,
    required this.name,
    required this.angles,
    this.isCustom = false,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'angles': angles,
        'isCustom': isCustom,
      };

  factory RobotPreset.fromJson(Map<String, dynamic> json) {
    return RobotPreset(
      id: json['id'] as String,
      name: json['name'] as String,
      angles: (json['angles'] as Map<String, dynamic>).map(
        (key, value) => MapEntry(key, (value as num).toDouble()),
      ),
      isCustom: json['isCustom'] as bool? ?? true,
    );
  }
}
