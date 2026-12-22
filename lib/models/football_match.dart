
enum MatchStatus {
  upcoming,
  live,
  finished,
  postponed,
  cancelled,
}

class FootballMatch {
  final String id;
  final String competitionId;
  final String homeTeam;
  final String awayTeam;
  final DateTime kickoff;
  final MatchStatus status;
  final int? homeScore;
  final int? awayScore;
  final String handicapTeam;
  final String handicapOdds;
  final String totalGoalsOdds;
  final String? overOdds;
  final String? underOdds;
  final bool isActive;
  final bool ownerOddsOverride;

  const FootballMatch({
    required this.id,
    required this.competitionId,
    required this.homeTeam,
    required this.awayTeam,
    required this.kickoff,
    this.status = MatchStatus.upcoming,
    this.homeScore,
    this.awayScore,
    this.handicapTeam = '',
    this.handicapOdds = '',
    this.totalGoalsOdds = '',
    this.overOdds,
    this.underOdds,
    this.isActive = true,
    this.ownerOddsOverride = false,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'competitionId': competitionId,
        'homeTeam': homeTeam,
        'awayTeam': awayTeam,
        'kickoff': kickoff.toUtc().toIso8601String(),
        'status': status.name,
        'homeScore': homeScore,
        'awayScore': awayScore,
        'handicapTeam': handicapTeam,
        'handicapOdds': handicapOdds,
        'totalGoalsOdds': totalGoalsOdds,
        'overOdds': overOdds,
        'underOdds': underOdds,
        'isActive': isActive,
        'ownerOddsOverride': ownerOddsOverride,
      };

  factory FootballMatch.fromMap(Map<String, dynamic> map) {
    final statusName = map['status']?.toString() ?? 'upcoming';

    return FootballMatch(
      id: map['id']?.toString() ?? '',
      competitionId: map['competitionId']?.toString() ?? '',
      homeTeam: map['homeTeam']?.toString() ?? '',
      awayTeam: map['awayTeam']?.toString() ?? '',
      kickoff: DateTime.tryParse(
            map['kickoff']?.toString() ?? '',
          )?.toLocal() ??
          DateTime.now(),
      status: MatchStatus.values.firstWhere(
        (value) => value.name == statusName,
        orElse: () => MatchStatus.upcoming,
      ),
      homeScore: map['homeScore'] as int?,
      awayScore: map['awayScore'] as int?,
      handicapTeam: map['handicapTeam']?.toString() ?? '',
      handicapOdds: map['handicapOdds']?.toString() ?? '',
      totalGoalsOdds: map['totalGoalsOdds']?.toString() ?? '',
      overOdds: map['overOdds']?.toString(),
      underOdds: map['underOdds']?.toString(),
      isActive: map['isActive'] as bool? ?? true,
      ownerOddsOverride:
          map['ownerOddsOverride'] as bool? ?? false,
    );
  }
}
