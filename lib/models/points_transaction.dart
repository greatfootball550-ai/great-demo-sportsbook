
enum PointsTransactionType {
  credit,
  debit,
  transferIn,
  transferOut,
  bet,
  win,
  loss,
  refund,
}

class PointsTransaction {
  final String id;
  final String userId;
  final String? relatedUserId;
  final PointsTransactionType type;
  final int amount;
  final int balanceAfter;
  final String description;
  final DateTime createdAt;

  const PointsTransaction({
    required this.id,
    required this.userId,
    this.relatedUserId,
    required this.type,
    required this.amount,
    required this.balanceAfter,
    required this.description,
    required this.createdAt,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'userId': userId,
        'relatedUserId': relatedUserId,
        'type': type.name,
        'amount': amount,
        'balanceAfter': balanceAfter,
        'description': description,
        'createdAt': createdAt.toUtc().toIso8601String(),
      };

  factory PointsTransaction.fromMap(Map<String, dynamic> map) {
    return PointsTransaction(
      id: map['id'] as String? ?? '',
      userId: map['userId'] as String? ?? '',
      relatedUserId: map['relatedUserId'] as String?,
      type: PointsTransactionType.values.firstWhere(
        (value) => value.name == map['type'],
        orElse: () => PointsTransactionType.credit,
      ),
      amount: (map['amount'] as num?)?.toInt() ?? 0,
      balanceAfter: (map['balanceAfter'] as num?)?.toInt() ?? 0,
      description: map['description'] as String? ?? '',
      createdAt: DateTime.tryParse(
            map['createdAt'] as String? ?? '',
          ) ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}
