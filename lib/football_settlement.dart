/// Pure football bet settlement calculations. No Firebase dependency.
class FootballSettlementResult {
  final String status;
  final double payout;
  final List<Map<String, dynamic>> selectionResults;

  const FootballSettlementResult({
    required this.status,
    required this.payout,
    required this.selectionResults,
  });
}

double _number(dynamic value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '') ?? double.nan;
}

List<double> _splitAsianLine(double line) {
  final scaled = line * 4;
  if ((scaled - scaled.round()).abs() > 0.000001) {
    throw FormatException('Unsupported Asian line: $line');
  }
  final quarter = scaled.round();
  if (quarter.abs() % 2 == 1) {
    return [(quarter - 1) / 4.0, (quarter + 1) / 4.0];
  }
  return [line];
}

int _grade(double margin) {
  if (margin > 0.000001) return 1;
  if (margin < -0.000001) return -1;
  return 0;
}

/// Gross-return multiplier: full win=odds, half win=(odds+1)/2,
/// push=1, half loss=0.5, full loss=0.
double footballSelectionReturnMultiplier({
  required Map<String, dynamic> selection,
  required int homeScore,
  required int awayScore,
}) {
  final market = selection['marketKey']?.toString() ?? '';
  final team = selection['team']?.toString() ?? '';
  final line = _number(selection['line']);
  final odds = _number(selection['decimalOdds']);
  if (!odds.isFinite || odds <= 1 || !line.isFinite) {
    throw const FormatException('Bet selection has invalid line or decimal odds.');
  }

  double marginFor(double partLine) {
    if (market == 'totals') {
      final total = homeScore + awayScore;
      if (team == 'Over') return total - partLine;
      if (team == 'Under') return partLine - total;
      throw const FormatException('Unknown totals selection.');
    }
    if (market == 'handicap') {
      final matchLabel = selection['match']?.toString() ?? '';
      final separator = matchLabel.indexOf(' vs ');
      if (separator <= 0) {
        throw const FormatException('Cannot identify handicap teams.');
      }
      final home = matchLabel.substring(0, separator).trim();
      final away = matchLabel.substring(separator + 4).trim();
      if (team == home) return homeScore + partLine - awayScore;
      if (team == away) return awayScore + partLine - homeScore;
      throw const FormatException('Selected handicap team does not match fixture.');
    }
    throw const FormatException('Unknown football market.');
  }

  final grades = _splitAsianLine(line).map((part) => _grade(marginFor(part))).toList();
  final wins = grades.where((g) => g > 0).length;
  final pushes = grades.where((g) => g == 0).length;
  return ((wins * odds) + pushes) / grades.length;
}

FootballSettlementResult calculateFootballBetSettlement({
  required Map<String, dynamic> bet,
  Map<String, dynamic> result = const {},
  Map<String, Map<String, dynamic>> resultsByMatchId = const {},
}) {
  final rawStatus = (result['status'] ?? '').toString().toLowerCase();
  final stake = _number(bet['stake']);
  if (!stake.isFinite || stake <= 0) {
    throw const FormatException('Bet stake is invalid.');
  }
  final isVoid = const {'void', 'cancelled', 'canceled', 'abandoned', 'postponed'}
      .contains(rawStatus);
  if (isVoid && resultsByMatchId.isEmpty) {
    return FootballSettlementResult(
      status: 'refunded',
      payout: double.parse(stake.toStringAsFixed(2)),
      selectionResults: const [],
    );
  }
  if (!isVoid && resultsByMatchId.isEmpty &&
      !const {'finished', 'ft', 'full_time', 'completed', 'final'}.contains(rawStatus)) {
    throw const FormatException('Result is not final.');
  }
  final selections = bet['selections'];
  if (selections is! List || selections.isEmpty) {
    throw const FormatException('Bet has no selections.');
  }

  var combinedMultiplier = 1.0;
  final details = <Map<String, dynamic>>[];
  for (final raw in selections) {
    if (raw is! Map) throw const FormatException('Bet selection is invalid.');
    final selection = Map<String, dynamic>.from(raw);
    final matchId = selection['matchId']?.toString() ?? '';
    final selectionResult = resultsByMatchId[matchId] ?? result;
    final selectionStatus = (selectionResult['status'] ?? '').toString().toLowerCase();
    final selectionVoid = const {'void', 'cancelled', 'canceled', 'abandoned', 'postponed'}
        .contains(selectionStatus);
    if (!selectionVoid &&
        !const {'finished', 'ft', 'full_time', 'completed', 'final'}.contains(selectionStatus)) {
      throw FormatException('Result for $matchId is not final or approved.');
    }
    final odds = _number(selection['decimalOdds']);
    final homeScore = selectionResult['homeScore'];
    final awayScore = selectionResult['awayScore'];
    if (!selectionVoid && (homeScore is! num || awayScore is! num ||
        homeScore < 0 || awayScore < 0 ||
        homeScore % 1 != 0 || awayScore % 1 != 0)) {
      throw FormatException('Final score for $matchId is invalid.');
    }
    final multiplier = selectionVoid ? 1.0 : footballSelectionReturnMultiplier(
      selection: selection,
      homeScore: (homeScore as num).toInt(),
      awayScore: (awayScore as num).toInt(),
    );
    combinedMultiplier *= multiplier;
    details.add({
      'matchId': matchId,
      'team': selection['team'],
      'returnMultiplier': multiplier,
      'status': selectionVoid
          ? 'void'
          : multiplier == 0
              ? 'lose'
              : multiplier == 1
                  ? 'push'
                  : multiplier < 1
                      ? 'halfLose'
                      : multiplier < odds
                          ? 'halfWin'
                          : 'win',
    });
  }

  final payout = double.parse((stake * combinedMultiplier).toStringAsFixed(2));
  final status = payout == 0
      ? 'lost'
      : payout < stake
          ? 'halfLost'
          : payout == stake
              ? 'refunded'
              : 'won';
  return FootballSettlementResult(
    status: status,
    payout: payout,
    selectionResults: details,
  );
}
