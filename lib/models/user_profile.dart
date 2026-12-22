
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
  final bool isActive;
  final DateTime createdAt;

  const UserProfile({
    required this.uid,
    required this.displayName,
    required this.phone,
    required this.role,
    this.agentId,
    this.isActive = true,
    required this.createdAt,
  });

  Map<String, dynamic> toMap() {
    return {
      'uid': uid,
      'displayName': displayName,
      'phone': phone,
      'role': role.name,
      'agentId': agentId,
      'isActive': isActive,
      'createdAt': createdAt.toUtc().toIso8601String(),
    };
  }

  factory UserProfile.fromMap(Map<String, dynamic> map) {
    final roleName = map['role'] as String? ?? 'user';

    return UserProfile(
      uid: map['uid'] as String? ?? '',
      displayName: map['displayName'] as String? ?? '',
      phone: map['phone'] as String? ?? '',
      role: UserRole.values.firstWhere(
        (role) => role.name == roleName,
        orElse: () => UserRole.user,
      ),
      agentId: map['agentId'] as String?,
      isActive: map['isActive'] as bool? ?? true,
      createdAt: DateTime.tryParse(
            map['createdAt'] as String? ?? '',
          ) ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}
