
class ThreeDDraw {
  final String id;
  final String drawDate;
  final String winningNumber;
  final bool isOpen;
  final DateTime? closingTime;
  final DateTime? resultConfirmedAt;

  const ThreeDDraw({
    required this.id,
    required this.drawDate,
    this.winningNumber = '',
    this.isOpen = true,
    this.closingTime,
    this.resultConfirmedAt,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'drawDate': drawDate,
        'winningNumber': winningNumber,
        'isOpen': isOpen,
        'closingTime': closingTime?.toUtc().toIso8601String(),
        'resultConfirmedAt':
            resultConfirmedAt?.toUtc().toIso8601String(),
      };

  factory ThreeDDraw.fromMap(Map<String, dynamic> map) {
    return ThreeDDraw(
      id: map['id'] as String? ?? '',
      drawDate: map['drawDate'] as String? ?? '',
      winningNumber: map['winningNumber'] as String? ?? '',
      isOpen: map['isOpen'] as bool? ?? true,
      closingTime: DateTime.tryParse(
        map['closingTime'] as String? ?? '',
      ),
      resultConfirmedAt: DateTime.tryParse(
        map['resultConfirmedAt'] as String? ?? '',
      ),
    );
  }
}
