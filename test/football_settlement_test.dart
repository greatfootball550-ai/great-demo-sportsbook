import 'package:flutter_test/flutter_test.dart';
import 'package:great_demo_sportsbook/football_settlement.dart';

Map<String, dynamic> selection({
  required String matchId,
  required String team,
  required String marketKey,
  required double line,
  double odds = 2.0,
  String match = 'Home FC vs Away FC',
}) => {
  'matchId': matchId,
  'match': match,
  'team': team,
  'marketKey': marketKey,
  'line': line,
  'decimalOdds': odds,
};

Map<String, dynamic> bet(
  List<Map<String, dynamic>> selections, {
  double stake = 10,
}) => {
  'stake': stake,
  'selections': selections,
};

void main() {
  group('Football Asian handicap settlement', () {
    test('quarter handicap half-win returns half stake plus half profit', () {
      final result = calculateFootballBetSettlement(
        bet: bet([
          selection(
            matchId: 'm1',
            team: 'Home FC',
            marketKey: 'handicap',
            line: 0.25,
          ),
        ]),
        resultsByMatchId: {
          'm1': {'status': 'finished', 'homeScore': 1, 'awayScore': 1},
        },
      );
      expect(result.status, 'won');
      expect(result.payout, 15);
      expect(result.selectionResults.single['status'], 'halfWin');
    });

    test('quarter handicap half-loss returns half stake', () {
      final result = calculateFootballBetSettlement(
        bet: bet([
          selection(
            matchId: 'm1',
            team: 'Home FC',
            marketKey: 'handicap',
            line: -0.25,
          ),
        ]),
        resultsByMatchId: {
          'm1': {'status': 'finished', 'homeScore': 1, 'awayScore': 1},
        },
      );
      expect(result.status, 'halfLost');
      expect(result.payout, 5);
      expect(result.selectionResults.single['status'], 'halfLose');
    });
  });

  group('Football totals settlement', () {
    test('Over 2.25 at exactly two goals is half-loss', () {
      final result = calculateFootballBetSettlement(
        bet: bet([
          selection(
            matchId: 'm1',
            team: 'Over',
            marketKey: 'totals',
            line: 2.25,
          ),
        ]),
        resultsByMatchId: {
          'm1': {'status': 'ft', 'homeScore': 1, 'awayScore': 1},
        },
      );
      expect(result.status, 'halfLost');
      expect(result.payout, 5);
    });

    test('Under 2.25 at exactly two goals is half-win', () {
      final result = calculateFootballBetSettlement(
        bet: bet([
          selection(
            matchId: 'm1',
            team: 'Under',
            marketKey: 'totals',
            line: 2.25,
          ),
        ]),
        resultsByMatchId: {
          'm1': {'status': 'completed', 'homeScore': 1, 'awayScore': 1},
        },
      );
      expect(result.status, 'won');
      expect(result.payout, 15);
    });
  });

  test('Parley multiplies full-win returns across selections', () {
    final result = calculateFootballBetSettlement(
      bet: bet([
        selection(
          matchId: 'm1',
          team: 'Home FC',
          marketKey: 'handicap',
          line: 0,
          odds: 2,
        ),
        selection(
          matchId: 'm2',
          team: 'Over',
          marketKey: 'totals',
          line: 1.5,
          odds: 2,
          match: 'North FC vs South FC',
        ),
      ], stake: 5),
      resultsByMatchId: {
        'm1': {'status': 'finished', 'homeScore': 2, 'awayScore': 0},
        'm2': {'status': 'finished', 'homeScore': 1, 'awayScore': 1},
      },
    );
    expect(result.status, 'won');
    expect(result.payout, 20);
  });

  test('void selection refunds while other Parley selection settles', () {
    final result = calculateFootballBetSettlement(
      bet: bet([
        selection(
          matchId: 'm1',
          team: 'Home FC',
          marketKey: 'handicap',
          line: 0,
        ),
        selection(
          matchId: 'm2',
          team: 'Over',
          marketKey: 'totals',
          line: 1.5,
          match: 'North FC vs South FC',
        ),
      ], stake: 5),
      resultsByMatchId: {
        'm1': {'status': 'postponed'},
        'm2': {'status': 'finished', 'homeScore': 1, 'awayScore': 1},
      },
    );
    expect(result.payout, 10);
    expect(result.selectionResults.first['status'], 'void');
  });

  test('all-void Parley refunds original stake', () {
    final result = calculateFootballBetSettlement(
      bet: bet([
        selection(
          matchId: 'm1',
          team: 'Home FC',
          marketKey: 'handicap',
          line: 0,
        ),
      ], stake: 7),
      resultsByMatchId: {
        'm1': {'status': 'cancelled'},
      },
    );
    expect(result.status, 'refunded');
    expect(result.payout, 7);
  });

  group('Myanmar Style settlement compatibility', () {
    test('Myanmar Style negative quarter handicap settles half-loss on a draw', () {
      final result = calculateFootballBetSettlement(
        bet: {
          'sourceMode': 'Myanmar Style',
          'stake': 20,
          'selections': [
            selection(
              matchId: 'myanmar-1',
              team: 'Home FC',
              marketKey: 'handicap',
              line: -0.25,
              odds: 1.95,
            ),
          ],
        },
        resultsByMatchId: {
          'myanmar-1': {
            'status': 'finished',
            'homeScore': 1,
            'awayScore': 1,
          },
        },
      );
      expect(result.status, 'halfLost');
      expect(result.payout, 10);
      expect(result.selectionResults.single['status'], 'halfLose');
    });

    test('Myanmar Style negative handicap returns selected decimal odds on a win', () {
      final result = calculateFootballBetSettlement(
        bet: {
          'sourceMode': 'Myanmar Style',
          'stake': 20,
          'selections': [
            selection(
              matchId: 'myanmar-2',
              team: 'Home FC',
              marketKey: 'handicap',
              line: -0.25,
              odds: 1.95,
            ),
          ],
        },
        resultsByMatchId: {
          'myanmar-2': {
            'status': 'ft',
            'homeScore': 2,
            'awayScore': 0,
          },
        },
      );
      expect(result.status, 'won');
      expect(result.payout, 39);
      expect(result.selectionResults.single['status'], 'win');
    });
  });
  group('Myanmar Style O/U settlement compatibility', () {
    test('Myanmar Style Over uses saved totals line and selected decimal odds', () {
      final result = calculateFootballBetSettlement(
        bet: {
          'sourceMode': 'Myanmar Style',
          'stake': 20,
          'selections': [
            selection(
              matchId: 'myanmar-over-1',
              team: 'Over',
              marketKey: 'totals',
              line: 2.5,
              odds: 1.95,
            ),
          ],
        },
        resultsByMatchId: {
          'myanmar-over-1': {
            'status': 'finished',
            'homeScore': 2,
            'awayScore': 1,
          },
        },
      );
      expect(result.status, 'won');
      expect(result.payout, 39);
      expect(result.selectionResults.single['status'], 'win');
    });

    test('Myanmar Style Under loses when final goals exceed its line', () {
      final result = calculateFootballBetSettlement(
        bet: {
          'sourceMode': 'Myanmar Style',
          'stake': 20,
          'selections': [
            selection(
              matchId: 'myanmar-under-1',
              team: 'Under',
              marketKey: 'totals',
              line: 2.5,
              odds: 1.90,
            ),
          ],
        },
        resultsByMatchId: {
          'myanmar-under-1': {
            'status': 'ft',
            'homeScore': 2,
            'awayScore': 1,
          },
        },
      );
      expect(result.status, 'lost');
      expect(result.payout, 0);
      expect(result.selectionResults.single['status'], 'lose');
    });
  });

}
