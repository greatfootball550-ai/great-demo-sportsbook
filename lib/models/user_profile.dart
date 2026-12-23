
enum UserRole {
  owner,
  agent,
  user,
}

class UserProfile {
  final String uid;
  final String displayName;
  final String phone;
  final UserRole role;
  final String? agentId;
  final String? agentName;
  final String? agentCode;
  final double minBetLimit;
  final double maxBetLimit;
  final bool isActive;
  final bool is3DEnabled;
  final DateTime createdAt;
  final DateTime? updatedAt;

  const UserProfile({
    required this.uid,
    required this.displayName,
    required this.phone,
    required this.role,
    this.agentId,
    this.agentName,
    this.agentCode,
    this.minBetLimit = 0,
    this.maxBetLimit = 0,
    this.isActive = true,
    this.is3DEnabled = true,
    required this.createdAt,
    this.updatedAt,
  });

  Map<String, dynamic> toMap() => {
        'uid': uid,
        'displayName': displayName,
        'phone': phone,
        'role': role.name,
        'agentId': agentId,
        'agentName': agentName,
        'agentCode': agentCode,
        'minBetLimit': minBetLimit,
        'maxBetLimit': maxBetLimit,
        'isActive': isActive,
        'is3DEnabled': is3DEnabled,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'updatedAt': updatedAt?.toUtc().toIso8601String(),
      };

  factory UserProfile.fromMap(Map<String, dynamic> map) {
    final roleName = map['role']?.toString() ?? 'user';

    return UserProfile(
      uid: map['uid']?.toString() ?? '',
      displayName: map['displayName']?.toString() ?? '',
      phone: map['phone']?.toString() ?? '',
      role: UserRole.values.firstWhere(
        (value) => value.name == roleName,
        orElse: () => UserRole.user,
      ),
      agentId: map['agentId']?.toString(),
      agentName: map['agentName']?.toString(),
      agentCode: map['agentCode']?.toString(),
      minBetLimit: (map['minBetLimit'] as num?)?.toDouble() ?? 0,
      maxBetLimit: (map['maxBetLimit'] as num?)?.toDouble() ?? 0,
      isActive: map['isActive'] as bool? ?? true,
      is3DEnabled: map['is3DEnabled'] as bool? ?? true,
      createdAt: DateTime.tryParse(
            map['createdAt']?.toString() ?? '',
          ) ??
          DateTime.now(),
      updatedAt: DateTime.tryParse(
        map['updatedAt']?.toString() ?? '',
      ),
    );
  }
}
