
enum BetType {
  single,
  parley,
  myanmarStyle,
}

enum BetStatus {
  pending,
  won,
  lost,
  voided,
}

class BetRecord {
  final String id;
  final String userId;

  // Agent information at the time the bet was placed.
  final String agentIdAtPlacement;
  final String agentNameAtPlacement;

  final BetType type;
  final List<Map<String, dynamic>> selections;
  final int stake;
  final BetStatus status;
  final int pointsResult;
  final DateTime createdAt;

  const BetRecord({
    required this.id,
    required this.userId,
    required this.agentIdAtPlacement,
    this.agentNameAtPlacement = '',
    required this.type,
    required this.selections,
    required this.stake,
    this.status = BetStatus.pending,
    this.pointsResult = 0,
    required this.createdAt,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'userId': userId,
        'agentIdAtPlacement': agentIdAtPlacement,
        'agentNameAtPlacement': agentNameAtPlacement,
        'type': type.name,
        'selections': selections,
        'stake': stake,
        'status': status.name,
        'pointsResult': pointsResult,
        'createdAt': createdAt.toUtc().toIso8601String(),
      };

  factory BetRecord.fromMap(Map<String, dynamic> map) {
    final typeName = map['type']?.toString() ?? 'single';
    final statusName = map['status']?.toString() ?? 'pending';

    return BetRecord(
      id: map['id']?.toString() ?? '',
      userId: map['userId']?.toString() ?? '',
      agentIdAtPlacement:
          map['agentIdAtPlacement']?.toString() ?? '',
      agentNameAtPlacement:
          map['agentNameAtPlacement']?.toString() ?? '',
      type: BetType.values.firstWhere(
        (value) => value.name == typeName,
        orElse: () => BetType.single,
      ),
      selections: (map['selections'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList(),
      stake: (map['stake'] as num?)?.toInt() ?? 0,
      status: BetStatus.values.firstWhere(
        (value) => value.name == statusName,
        orElse: () => BetStatus.pending,
      ),
      pointsResult: (map['pointsResult'] as num?)?.toInt() ?? 0,
      createdAt: DateTime.tryParse(
            map['createdAt']?.toString() ?? '',
          ) ??
          DateTime.now(),
    );
  }
}
