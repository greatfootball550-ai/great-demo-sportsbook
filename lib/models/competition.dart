
class Competition {
  final String id;
  final String name;
  final String country;
  final String category;
  final bool isActive;
  final int sortOrder;
  final DateTime createdAt;

  const Competition({
    required this.id,
    required this.name,
    required this.country,
    required this.category,
    this.isActive = true,
    this.sortOrder = 0,
    required this.createdAt,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'country': country,
        'category': category,
        'isActive': isActive,
        'sortOrder': sortOrder,
        'createdAt': createdAt.toUtc().toIso8601String(),
      };

  factory Competition.fromMap(Map<String, dynamic> map) {
    return Competition(
      id: map['id'] as String? ?? '',
      name: map['name'] as String? ?? '',
      country: map['country'] as String? ?? '',
      category: map['category'] as String? ?? 'league',
      isActive: map['isActive'] as bool? ?? true,
      sortOrder: (map['sortOrder'] as num?)?.toInt() ?? 0,
      createdAt: DateTime.tryParse(
            map['createdAt'] as String? ?? '',
          ) ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}
