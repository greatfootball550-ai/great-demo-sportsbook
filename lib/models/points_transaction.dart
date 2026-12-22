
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
  final String? relatedUserName;
  final PointsTransactionType type;
  final int amount;
  final int balanceAfter;
  final String description;
  final String? referenceId;
  final DateTime createdAt;

  const PointsTransaction({
    required this.id,
    required this.userId,
    this.relatedUserId,
    this.relatedUserName,
    required this.type,
    required this.amount,
    required this.balanceAfter,
    required this.description,
    this.referenceId,
    required this.createdAt,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'userId': userId,
        'relatedUserId': relatedUserId,
        'relatedUserName': relatedUserName,
        'type': type.name,
        'amount': amount,
        'balanceAfter': balanceAfter,
        'description': description,
        'referenceId': referenceId,
        'createdAt': createdAt.toUtc().toIso8601String(),
      };

  factory PointsTransaction.fromMap(Map<String, dynamic> map) {
    final typeName = map['type']?.toString() ?? 'credit';

    return PointsTransaction(
      id: map['id']?.toString() ?? '',
      userId: map['userId']?.toString() ?? '',
      relatedUserId: map['relatedUserId']?.toString(),
      relatedUserName: map['relatedUserName']?.toString(),
      type: PointsTransactionType.values.firstWhere(
        (value) => value.name == typeName,
        orElse: () => PointsTransactionType.credit,
      ),
      amount: (map['amount'] as num?)?.toInt() ?? 0,
      balanceAfter: (map['balanceAfter'] as num?)?.toInt() ?? 0,
      description: map['description']?.toString() ?? '',
      referenceId: map['referenceId']?.toString(),
      createdAt: DateTime.tryParse(
            map['createdAt']?.toString() ?? '',
          ) ??
          DateTime.now(),
    );
  }
}
