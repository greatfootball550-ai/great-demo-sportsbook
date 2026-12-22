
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
  final String agentIdAtPlacement;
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
        'type': type.name,
        'selections': selections,
        'stake': stake,
        'status': status.name,
        'pointsResult': pointsResult,
        'createdAt': createdAt.toUtc().toIso8601String(),
      };
}
