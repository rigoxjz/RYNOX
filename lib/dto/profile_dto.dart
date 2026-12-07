import 'dart:ui';

/// Local user profile DTO. Each profile owns an isolated offline download library
/// so downloaded tracks in one profile are never visible or played in another.
class ProfileDto {
  final String id;
  final String name;
  final int colorValue;
  final String? avatarPath;
  final DateTime createdAt;

  const ProfileDto({
    required this.id,
    required this.name,
    required this.colorValue,
    this.avatarPath,
    required this.createdAt,
  });

  Color get color => Color(colorValue);

  String get initials {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return 'P';
    if (parts.length == 1) {
      return parts.first.substring(0, parts.first.length >= 2 ? 2 : 1).toUpperCase();
    }
    return (parts[0][0] + parts[1][0]).toUpperCase();
  }

  ProfileDto copyWith({
    String? name,
    int? colorValue,
    String? avatarPath,
  }) =>
      ProfileDto(
        id: id,
        name: name ?? this.name,
        colorValue: colorValue ?? this.colorValue,
        avatarPath: avatarPath ?? this.avatarPath,
        createdAt: createdAt,
      );

  factory ProfileDto.fromJson(Map<String, dynamic> json) => ProfileDto(
        id: (json['id'] as String?) ?? 'default',
        name: (json['name'] as String?) ?? 'Principal',
        colorValue: (json['colorValue'] as num?)?.toInt() ?? 0xFFFA243C,
        avatarPath: json['avatarPath'] as String?,
        createdAt: DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
            DateTime.now(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'colorValue': colorValue,
        if (avatarPath != null) 'avatarPath': avatarPath,
        'createdAt': createdAt.toIso8601String(),
      };
}

