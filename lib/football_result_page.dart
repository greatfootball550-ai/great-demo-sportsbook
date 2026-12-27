import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'football_settlement.dart';

const String _footballOwnerUid = 'hdUBFrU7loZ6Xm9tqven5xq11WD2';

class FootballResultPage extends StatefulWidget {
  const FootballResultPage({super.key});
  @override
  State<FootballResultPage> createState() => _FootballResultPageState();
}

class _FootballResultPageState extends State<FootballResultPage> {
  final paste = TextEditingController();
  final sourceUrl = TextEditingController();
  final apiKey = TextEditingController();
  bool working = false;
  String message = '';
  DateTime selectedDate = DateTime.now();

  String _dateKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  String _myanmarDate(String value) {
    final raw = value.trim();
    final parts = raw.split('-');
    if (parts.length == 3 && parts[0].length == 4 &&
        parts[1].length == 2 && parts[2].length == 2) return raw;
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return _dateKey(DateTime.now());
    return _dateKey(parsed.toUtc().add(const Duration(hours: 6, minutes: 30)));
  }

  Future<void> chooseDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (picked != null && mounted) setState(() => selectedDate = picked);
  }
  bool get isOwner => FirebaseAuth.instance.currentUser?.uid == _footballOwnerUid;

  @override
  void initState() {
    super.initState();
    if (isOwner) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_migrateLegacyResultDates());
      });
    }
  }

  Future<void> _migrateLegacyResultDates() async {
    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('footballResults')
          .where('matchDate', isNull: true)
          .limit(300)
          .get();
      if (snapshot.docs.isEmpty) return;
      final batch = FirebaseFirestore.instance.batch();
      for (final doc in snapshot.docs) {
        final data = doc.data();
        final kickoff = data['kickoff']?.toString() ?? '';
        final updatedAt = data['updatedAt'];
        final fallback = updatedAt is Timestamp
            ? updatedAt.toDate().toIso8601String()
            : '';
        batch.update(doc.reference, {
          'matchDate': _myanmarDate(kickoff.isNotEmpty ? kickoff : fallback),
        });
      }
      await batch.commit();
    } catch (_) {
      // Legacy backfill is best-effort; current-date imports continue to work.
    }
  }

  @override
  void dispose() {
    paste.dispose();
    sourceUrl.dispose();
    apiKey.dispose();
    super.dispose();
  }

  String _cleanHeader(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  String _pick(Map<String, dynamic> row, List<String> keys, {String fallback = ''}) {
    for (final key in keys) {
      final value = row[key];
      if (value != null && value.toString().trim().isNotEmpty) return value.toString().trim();
    }
    final normalized = <String, dynamic>{};
    for (final entry in row.entries) {
      normalized[_cleanHeader(entry.key)] = entry.value;
    }
    for (final key in keys) {
      final value = normalized[_cleanHeader(key)];
      if (value != null && value.toString().trim().isNotEmpty) return value.toString().trim();
    }
    return fallback;
  }

  Map<String, dynamic> normalize(Map raw, String source) {
    final m = Map<String, dynamic>.from(raw);
    final fixture = m['fixture'] is Map
        ? Map<String, dynamic>.from(m['fixture'] as Map)
        : <String, dynamic>{};
    final teams = m['teams'] is Map
        ? Map<String, dynamic>.from(m['teams'] as Map)
        : <String, dynamic>{};
    final apiHome = teams['home'] is Map
        ? Map<String, dynamic>.from(teams['home'] as Map)
        : <String, dynamic>{};
    final apiAway = teams['away'] is Map
        ? Map<String, dynamic>.from(teams['away'] as Map)
        : <String, dynamic>{};
    final league = m['league'] is Map
        ? Map<String, dynamic>.from(m['league'] as Map)
        : <String, dynamic>{};
    final scoreMap = m['score'] is Map
        ? Map<String, dynamic>.from(m['score'] as Map)
        : <String, dynamic>{};
    final fullTime = scoreMap['fulltime'] is Map
        ? Map<String, dynamic>.from(scoreMap['fulltime'] as Map)
        : <String, dynamic>{};
    final apiStatus = fixture['status'] is Map
        ? Map<String, dynamic>.from(fixture['status'] as Map)
        : <String, dynamic>{};
    final apiStatusShort = (apiStatus['short'] ?? '').toString().toLowerCase();
    final isExtraTimeOrPenalties = {'aet', 'pen'}.contains(apiStatusShort);
    final goals = m['goals'] is Map
        ? Map<String, dynamic>.from(m['goals'] as Map)
        : <String, dynamic>{};
    final openLigaHome = m['team1'] is Map
        ? Map<String, dynamic>.from(m['team1'] as Map)
        : <String, dynamic>{};
    final openLigaAway = m['team2'] is Map
        ? Map<String, dynamic>.from(m['team2'] as Map)
        : <String, dynamic>{};

    final id = _pick(m, ['matchId', 'matchID', 'eventId', 'fixtureId', 'id'],
        fallback: (fixture['id'] ?? '').toString());
    final home = _pick(m, ['home', 'homeTeam', 'home_team', 'teamHome'],
        fallback: (apiHome['name'] ?? openLigaHome['teamName'] ?? '').toString());
    final away = _pick(m, ['away', 'awayTeam', 'away_team', 'teamAway'],
        fallback: (apiAway['name'] ?? openLigaAway['teamName'] ?? '').toString());
    var hsText = _pick(m, ['homeScore', 'scoreHome', 'home_score', 'goalsHome'],
        fallback: (fullTime['home'] ?? (isExtraTimeOrPenalties ? '' : goals['home'] ?? '')).toString());
    var asText = _pick(m, ['awayScore', 'scoreAway', 'away_score', 'goalsAway'],
        fallback: (fullTime['away'] ?? (isExtraTimeOrPenalties ? '' : goals['away'] ?? '')).toString());

    if (m['matchResults'] is List) {
      for (final item in m['matchResults'] as List) {
        if (item is! Map) continue;
        final result = Map<String, dynamic>.from(item);
        final kind = (result['resultTypeKind'] ?? '').toString().toLowerCase();
        final name = _cleanHeader((result['resultName'] ?? '').toString());
        if (kind == 'after90minutes' || name == 'endergebnis') {
          hsText = (result['pointsTeam1'] ?? '').toString();
          asText = (result['pointsTeam2'] ?? '').toString();
          break;
        }
      }
    }

    final score = _pick(m, ['score', 'ftScore', 'fullTimeScore', 'result']);
    if ((hsText.isEmpty || asText.isEmpty) && score.isNotEmpty) {
      final parts = RegExp(r'^\s*(\d+)\s*[-:–—]\s*(\d+)\s*$').firstMatch(score);
      if (parts != null) {
        hsText = parts.group(1)!;
        asText = parts.group(2)!;
      }
    }
    final hs = num.tryParse(hsText), as = num.tryParse(asText);
    final defaultStatus = m.containsKey('matchIsFinished')
        ? (m['matchIsFinished'] == true ? 'finished' : 'scheduled')
        : (apiStatus['short'] ?? apiStatus['long'] ?? 'finished').toString();
    final status = _pick(m, ['status', 'matchStatus', 'state'],
        fallback: defaultStatus).toLowerCase().replaceAll(' ', '_');
    final kickoff = _pick(m,
        ['kickoff', 'date', 'matchDateTimeUTC', 'matchDateTime'],
        fallback: (fixture['date'] ?? '').toString());
    final leagueName = _pick(m, ['leagueName', 'competition'],
        fallback: (league['name'] ?? '').toString());
    const finals = {
      'finished', 'ft', 'full_time', 'completed', 'final',
      'aet', 'pen', 'after_extra_time', 'after_penalties',
      'void', 'cancelled', 'canceled', 'abandoned', 'postponed'
    };
    if (id.contains('/') || home.isEmpty || away.isEmpty) {
      throw const FormatException('Home Team / Away Team မပြည့်စုံပါ။ Match ID ရှိလျှင် / မပါရပါ။');
    }
    if (!finals.contains(status)) {
      throw FormatException(home + ' vs ' + away + ' ပွဲရလဒ် Final မဖြစ်သေးပါ။');
    }
    final isVoid = {
      'void', 'cancelled', 'canceled', 'abandoned', 'postponed'
    }.contains(status);
    if (!isVoid &&
        (hs == null || as == null || hs < 0 || as < 0 || hs % 1 != 0 || as % 1 != 0)) {
      throw FormatException(home + ' vs ' + away + ' Score မမှန်ပါ။');
    }
    return {
      if (id.isNotEmpty) 'matchId': id,
      'home': home,
      'away': away,
      if (!isVoid) 'homeScore': hs!.toInt(),
      if (!isVoid) 'awayScore': as!.toInt(),
      'status': status,
      'approved': false,
      'source': source,
      'matchDate': _myanmarDate(kickoff),
      if (kickoff.isNotEmpty) 'kickoff': kickoff,
      if (leagueName.isNotEmpty) 'leagueName': leagueName,
      'updatedAt': FieldValue.serverTimestamp(),
      'updatedBy': FirebaseAuth.instance.currentUser?.uid ?? '',
    };
  }

  List<String> _parseDelimitedLine(String line, String delimiter) {
    final values = <String>[];
    final buffer = StringBuffer();
    var quoted = false;
    for (var i = 0; i < line.length; i++) {
      final char = line[i];
      if (char == '"') {
        if (quoted && i + 1 < line.length && line[i + 1] == '"') {
          buffer.write('"'); i++;
        } else { quoted = !quoted; }
      } else if (!quoted && char == delimiter) {
        values.add(buffer.toString().trim()); buffer.clear();
      } else { buffer.write(char); }
    }
    if (quoted) throw const FormatException('CSV Quote မပိတ်ထားပါ။');
    values.add(buffer.toString().trim());
    return values;
  }

  List<Map<String, dynamic>> decode(String raw, String source) {
    final input = raw.trim();
    if (input.isEmpty) throw const FormatException('Result Data ထည့်ပါ။');
    if (input.startsWith('{') || input.startsWith('[')) {
      final decoded = jsonDecode(input);
      dynamic rows = decoded;
      if (decoded is Map) {
        rows = decoded['response'] ?? decoded['results'] ?? decoded['data'] ??
            decoded['fixtures'] ?? decoded['events'] ?? decoded['matches'];
        if (rows == null && (decoded['matchId'] != null || decoded['eventId'] != null ||
            decoded['home'] != null || decoded['homeTeam'] != null)) rows = [decoded];
      }
      if (rows is! List) throw const FormatException('JSON results/data/fixtures List မတွေ့ပါ။');
      final isOpenLiga = rows is List &&
          rows.any((e) => e is Map && e.containsKey('matchIsFinished'));
      final selectedRows = isOpenLiga
          ? (rows as List).where((e) {
              if (e is! Map || e['matchIsFinished'] != true) return false;
              final results = e['matchResults'];
              if (results is! List) return false;
              return results.any((item) => item is Map &&
                  ((item['resultTypeKind'] ?? '').toString().toLowerCase() == 'after90minutes' ||
                   _cleanHeader((item['resultName'] ?? '').toString()) == 'endergebnis'));
            }).toList()
          : rows;
      if (selectedRows is! List || selectedRows.isEmpty) {
        throw const FormatException('ပွဲပြီး 90-minute Final Result မတွေ့ပါ။');
      }
      return selectedRows.map((e) {
        if (e is! Map) throw const FormatException('Result row သည် Object ဖြစ်ရပါမည်။');
        return normalize(e, source);
      }).toList();
    }
    final lines = input.split(RegExp(r'\r?\n')).where((e) => e.trim().isNotEmpty).toList();
    if (lines.length < 2) throw const FormatException('Website Result Header နှင့် အနည်းဆုံး Result Row တစ်ကြောင်း လိုအပ်ပါသည်။');
    final delimiter = lines.first.contains('\t') ? '\t' : ',';
    final headers = _parseDelimitedLine(lines.first, delimiter);
    final normalizedHeaders = headers.map(_cleanHeader).toSet();
    final hasHome = normalizedHeaders.intersection({'home','hometeam','team1','hometeamname'}).isNotEmpty;
    final hasAway = normalizedHeaders.intersection({'away','awayteam','team2','awayteamname'}).isNotEmpty;
    if (!hasHome || !hasAway) {
      throw const FormatException('Header မှာ Home / Away (သို့) Home Team / Away Team Column ပါရပါမည်။');
    }
    final results = <Map<String, dynamic>>[];
    for (final line in lines.skip(1)) {
      final values = _parseDelimitedLine(line, delimiter);
      if (values.length != headers.length) {
        throw FormatException('Column အရေအတွက် မတူပါ။ Header နှင့် Result Row ကို တူညီအောင် Copy လုပ်ပါ။');
      }
      results.add(normalize(Map<String, dynamic>.fromIterables(headers, values), source));
    }
    if (results.isEmpty) throw const FormatException('Result Row မတွေ့ပါ။');
    return results;
  }

  String _teamKey(String value) => value.toLowerCase()
      .replaceAll('&', 'and')
      .replaceAll(RegExp(r'\b(fc|afc|cf|sc|ac)\b'), ' ')
      .replaceAll(RegExp(r'[^a-z0-9]'), '');

  Future<List<Map<String, dynamic>>> _resolveFixtureIds(List<Map<String, dynamic>> rows) async {
    final fixtures = await FirebaseFirestore.instance.collection('odds_matches').get();
    final byTeams = <String, List<String>>{};
    final fixtureData = <String, Map<String, dynamic>>{};
    for (final doc in fixtures.docs) {
      final data = doc.data();
      final home = _teamKey((data['home'] ?? '').toString());
      final away = _teamKey((data['away'] ?? '').toString());
      if (home.isEmpty || away.isEmpty) continue;
      final id = (data['eventId'] ?? doc.id).toString();
      final key = home + '::' + away;
      byTeams.putIfAbsent(key, () => []).add(id);
      fixtureData[id] = data;
    }
    final resolved = <Map<String, dynamic>>[];
    for (final row in rows) {
      final suppliedId = (row['matchId'] ?? '').toString();
      if (suppliedId.isNotEmpty && fixtureData.containsKey(suppliedId)) {
        resolved.add(row);
        continue;
      }
      final key = _teamKey(row['home'].toString()) + '::' + _teamKey(row['away'].toString());
      var matches = byTeams[key] ?? const <String>[];
      final sourceKickoff = DateTime.tryParse((row['kickoff'] ?? '').toString());
      if (sourceKickoff != null) {
        matches = matches.where((id) {
          final fixtureKickoff = DateTime.tryParse(
              (fixtureData[id]?['kickoff'] ?? '').toString());
          if (fixtureKickoff == null) return false;
          return fixtureKickoff.toUtc().difference(sourceKickoff.toUtc()).inMinutes.abs() <= 180;
        }).toList();
      }
      if (matches.length != 1) {
        final reason = matches.isEmpty ? 'Fixture မတွေ့ပါ' : 'တူညီသော Fixture ' + matches.length.toString() + ' ခုရှိနေပါသည်';
        throw FormatException(row['home'].toString() + ' vs ' + row['away'].toString() +
            ' — ' + reason + '။ Match ID၊ အသင်းအမည်နှင့် ပွဲချိန်ကို စစ်ဆေးပါ။');
      }
      final fixtureId = matches.single, fixture = fixtureData[matches.single]!;
      resolved.add({...row, 'matchId': fixtureId,
        'externalMatchId': suppliedId.isEmpty ? null : suppliedId,
        'home': fixture['home']?.toString() ?? row['home'],
        'away': fixture['away']?.toString() ?? row['away']});
    }
    return resolved;
  }

  Future<void> saveDrafts(List<Map<String, dynamic>> rows) async {
    for (final row in rows) {
      await FirebaseFirestore.instance.collection('footballResults')
          .doc(row['matchId'].toString()).set(row, SetOptions(merge: true));
    }
  }

  Future<void> importManual() async {
    if (!isOwner || working) return;
    setState(() { working = true; message = ''; });
    try {
      final rows = await _resolveFixtureIds(decode(paste.text, 'manual'));
      await saveDrafts(rows);
      if (mounted) setState(() => message = rows.length.toString() + ' ပွဲ Draft သိမ်းပြီးပါပြီ။');
      paste.clear();
    } catch (e) {
      if (mounted) setState(() => message = 'ထည့်သွင်းမရပါ: ' + e.toString());
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> fetchSource() async {
    if (!isOwner || working) return;
    setState(() { working = true; message = ''; });
    HttpClient? client;
    try {
      final uri = Uri.parse(sourceUrl.text.trim());
      if (uri.scheme != 'https' || uri.host.isEmpty) throw const FormatException('Source URL သည် HTTPS ဖြစ်ရပါမည်။');
      client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 20));
      if (apiKey.text.trim().isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ' + apiKey.text.trim());
      }
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await req.close().timeout(const Duration(seconds: 25));
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('Source HTTP ' + response.statusCode.toString());
      }
      final rows = await _resolveFixtureIds(decode(body, 'api'));
      await saveDrafts(rows);
      if (mounted) setState(() => message = 'Source မှ ' + rows.length.toString() + ' ပွဲ Draft ရရှိပါပြီ။');
    } catch (e) {
      if (mounted) setState(() => message = 'Source ချိတ်ဆက်မရပါ: ' + e.toString());
    } finally {
      client?.close(force: true);
      if (mounted) setState(() => working = false);
    }
  }

  Future<int> settlePending() async {
    final db = FirebaseFirestore.instance;
    final pending = await db.collection('betRecords').where('status', isEqualTo: 'pending').get();
    var count = 0;
    for (final candidate in pending.docs) {
      final betRef = candidate.reference;
      final ledgerRef = db.collection('pointsTransactions').doc('football_' + candidate.id);
      try {
        final done = await db.runTransaction<bool>((tx) async {
          final betSnap = await tx.get(betRef);
          final ledgerSnap = await tx.get(ledgerRef);
          if (!betSnap.exists || betSnap.data()?['status'] != 'pending' || ledgerSnap.exists) return false;
          final bet = betSnap.data()!;
          final selections = bet['selections'];
          if (selections is! List || selections.isEmpty) return false;
          final ids = selections.map((e) => e is Map ? (e['matchId'] ?? '').toString() : '').toSet();
          if (ids.contains('')) return false;
          final refs = ids.map((id) => db.collection('footballResults').doc(id)).toList();
          final snaps = <DocumentSnapshot<Map<String, dynamic>>>[];
          for (final ref in refs) {
            snaps.add(await tx.get(ref));
          }
          final byId = <String, Map<String, dynamic>>{};
          for (var i = 0; i < snaps.length; i++) {
            if (!snaps[i].exists || snaps[i].data()?['approved'] != true) return false;
            byId[refs[i].id] = snaps[i].data()!;
          }
          final uid = (bet['userId'] ?? '').toString();
          if (uid.isEmpty) return false;
          final accountRef = db.collection('pointsAccounts').doc(uid);
          final accountSnap = await tx.get(accountRef);
          if (!accountSnap.exists) return false;
          final before = (accountSnap.data()?['balance'] as num?)?.toDouble();
          if (before == null || !before.isFinite || before < 0) return false;
          final outcome = calculateFootballBetSettlement(bet: bet, resultsByMatchId: byId);
          final after = double.parse((before + outcome.payout).toStringAsFixed(2));
          final transactionId = ledgerRef.id;
          tx.update(accountRef, {
            'balance': after, 'updatedAt': FieldValue.serverTimestamp(),
            'lastTransactionId': transactionId,
          });
          tx.set(ledgerRef, {
            'type': 'footballSettlement', 'actorUid': FirebaseAuth.instance.currentUser!.uid,
            'userId': uid, 'receiverUid': uid, 'amount': outcome.payout,
            'receiverBefore': before, 'receiverAfter': after, 'betRecordId': candidate.id,
            'matchIds': ids.toList(), 'selectionResults': outcome.selectionResults,
            'createdAt': FieldValue.serverTimestamp(),
          });
          tx.update(betRef, {
            'status': outcome.status, 'settled': true, 'payout': outcome.payout,
            'settlementTransactionId': transactionId,
            'settlementDetails': outcome.selectionResults,
            'settledAt': FieldValue.serverTimestamp(),
            'settledBy': FirebaseAuth.instance.currentUser!.uid,
          });
          return true;
        });
        if (done) count++;
      } on FormatException {
        // Keep unsupported or incomplete bets pending for review.
      }
    }
    return count;
  }

  Future<void> approve(String id) async {
    if (!isOwner || working) return;
    setState(() { working = true; message = ''; });
    try {
      final ref = FirebaseFirestore.instance.collection('footballResults').doc(id);
      await FirebaseFirestore.instance.runTransaction((tx) async {
        final snap = await tx.get(ref);
        if (!snap.exists) throw StateError('Result မတွေ့ပါ။');
        if (snap.data()?['approved'] != true) {
          tx.update(ref, {
            'approved': true, 'approvedAt': FieldValue.serverTimestamp(),
            'approvedBy': FirebaseAuth.instance.currentUser!.uid,
          });
        }
      });
      final count = await settlePending();
      if (mounted) setState(() => message = 'Result အတည်ပြုပြီးပါပြီ။ Settlement ' + count.toString() + ' ခု ပြီးပါပြီ။');
    } catch (e) {
      if (mounted) setState(() => message = 'Settlement မအောင်မြင်ပါ: ' + e.toString());
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> retryPendingSettlement() async {
    if (!isOwner || working) return;
    setState(() { working = true; message = ''; });
    try {
      final count = await settlePending();
      if (mounted) {
        setState(() => message = 'Approved Result များအတွက် Pending Settlement ' + count.toString() + ' ခု ပြန်လည်စစ်ဆေးပြီးပါပြီ။');
      }
    } catch (e) {
      if (mounted) setState(() => message = 'Settlement ပြန်စစ်မရပါ: ' + e.toString());
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final selectedDateKey = _dateKey(selectedDate);
    final results = FirebaseFirestore.instance.collection('footballResults')
        .where('matchDate', isEqualTo: selectedDateKey).snapshots();
    return Scaffold(
      appBar: AppBar(title: const Text('Football Results')),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: results,
        builder: (context, snapshot) {
          if (snapshot.hasError) return Center(child: Text('Result ဖတ်မရပါ: ' + snapshot.error.toString()));
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          final docs = snapshot.data!.docs;
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('Result Date: $selectedDateKey',
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  ),
                  TextButton.icon(
                    onPressed: chooseDate,
                    icon: const Icon(Icons.calendar_today),
                    label: const Text('ရက်ရွေးမည်'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (isOwner) ...[
                const Text('Result Source API', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                TextField(controller: sourceUrl, keyboardType: TextInputType.url,
                  decoration: const InputDecoration(labelText: 'HTTPS Source API URL')),
                TextField(controller: apiKey, obscureText: true,
                  decoration: const InputDecoration(labelText: 'Optional Bearer API Key (not API-Football)')),
                const Text(
                  'Production API Key ကို APK ထဲတွင် မထည့်ပါနှင့်။ Provider ခွင့်ပြုချက်ရပြီးမှ GitHub Actions Secret မှတစ်ဆင့် Result Sync လုပ်ပါမည်။',
                  style: TextStyle(color: Colors.orangeAccent, fontSize: 11),
                ),
                ElevatedButton(onPressed: working ? null : fetchSource, child: const Text('FETCH SOURCE RESULTS')),
                const Divider(height: 28),
                const Text('Manual Copy / Paste (JSON / CSV / Website Table)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                TextField(controller: paste, minLines: 4, maxLines: 8,
                  decoration: const InputDecoration(alignLabelWithHint: true,
                    hintText: 'Date\tHome\tScore\tAway\tStatus\n2026-12-27\tLiverpool\t2-1\tArsenal\tFT')),
                ElevatedButton(onPressed: working ? null : importManual, child: const Text('SAVE RESULT DRAFTS')),
                if (working) const LinearProgressIndicator(),
                if (message.isNotEmpty) Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(message, style: const TextStyle(color: Colors.orangeAccent))),
                const Divider(height: 28),
              ],
              if (isOwner)
                ElevatedButton(
                  onPressed: working ? null : retryPendingSettlement,
                  child: const Text('RETRY PENDING SETTLEMENT'),
                ),
              const Text('Result List', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              if (docs.isEmpty) const Padding(padding: EdgeInsets.all(20), child: Text('Result မရှိသေးပါ။')),
              ...docs.map((doc) {
                final d = doc.data();
                final status = (d['status'] ?? '').toString();
                final approved = d['approved'] == true;
                final voided = {'void', 'cancelled', 'canceled', 'abandoned', 'postponed'}.contains(status);
                final score = voided ? status.toUpperCase() : (d['homeScore'] ?? '-').toString() + ' - ' + (d['awayScore'] ?? '-').toString();
                return Card(child: ListTile(
                  title: Text((d['home'] ?? '').toString() + '  ' + score + '  ' + (d['away'] ?? '').toString()),
                  subtitle: Text((d['matchDate'] ?? selectedDateKey).toString() + ' • ' +
                      doc.id + ' • ' + (approved ? 'Approved' : 'Draft') +
                      ' • ' + (d['source'] ?? 'manual').toString()),
                  trailing: isOwner && !approved
                    ? TextButton(onPressed: working ? null : () => approve(doc.id), child: const Text('APPROVE & SETTLE'))
                    : Icon(approved ? Icons.verified : Icons.hourglass_empty,
                        color: approved ? Colors.green : Colors.orange),
                ));
              }),
            ],
          );
        },
      ),
    );
  }
}
).hasMatch(raw)) return raw;
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return _dateKey(DateTime.now());
    return _dateKey(parsed.toUtc().add(const Duration(hours: 6, minutes: 30)));
  }

  Future<void> chooseDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (picked != null && mounted) setState(() => selectedDate = picked);
  }

  bool get isOwner => FirebaseAuth.instance.currentUser?.uid == _footballOwnerUid;

  @override
  void dispose() {
    paste.dispose();
    sourceUrl.dispose();
    apiKey.dispose();
    super.dispose();
  }

  String _cleanHeader(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  String _pick(Map<String, dynamic> row, List<String> keys, {String fallback = ''}) {
    for (final key in keys) {
      final value = row[key];
      if (value != null && value.toString().trim().isNotEmpty) return value.toString().trim();
    }
    final normalized = <String, dynamic>{};
    for (final entry in row.entries) {
      normalized[_cleanHeader(entry.key)] = entry.value;
    }
    for (final key in keys) {
      final value = normalized[_cleanHeader(key)];
      if (value != null && value.toString().trim().isNotEmpty) return value.toString().trim();
    }
    return fallback;
  }

  Map<String, dynamic> normalize(Map raw, String source) {
    final m = Map<String, dynamic>.from(raw);
    final openLigaHome = m['team1'] is Map
        ? Map<String, dynamic>.from(m['team1'] as Map)
        : <String, dynamic>{};
    final openLigaAway = m['team2'] is Map
        ? Map<String, dynamic>.from(m['team2'] as Map)
        : <String, dynamic>{};
    final id = _pick(m, ['matchId', 'matchID', 'eventId', 'fixtureId', 'id']);
    final home = _pick(m, ['home', 'homeTeam', 'home_team', 'teamHome'],
        fallback: (openLigaHome['teamName'] ?? '').toString());
    final away = _pick(m, ['away', 'awayTeam', 'away_team', 'teamAway'],
        fallback: (openLigaAway['teamName'] ?? '').toString());
    var hsText = _pick(m, ['homeScore', 'scoreHome', 'home_score', 'goalsHome']);
    var asText = _pick(m, ['awayScore', 'scoreAway', 'away_score', 'goalsAway']);
    if (m['matchResults'] is List) {
      for (final item in m['matchResults'] as List) {
        if (item is! Map) continue;
        final result = Map<String, dynamic>.from(item);
        final kind = (result['resultTypeKind'] ?? '').toString().toLowerCase();
        final name = _cleanHeader((result['resultName'] ?? '').toString());
        if (kind == 'after90minutes' || name == 'endergebnis') {
          hsText = (result['pointsTeam1'] ?? '').toString();
          asText = (result['pointsTeam2'] ?? '').toString();
          break;
        }
      }
    }
    final score = _pick(m, ['score', 'ftScore', 'fullTimeScore', 'result']);
    if ((hsText.isEmpty || asText.isEmpty) && score.isNotEmpty) {
      final parts = RegExp(r'^\s*(\d+)\s*[-:–—]\s*(\d+)\s*$').firstMatch(score);
      if (parts != null) { hsText = parts.group(1)!; asText = parts.group(2)!; }
    }
    final hs = num.tryParse(hsText), as = num.tryParse(asText);
    final defaultStatus = m.containsKey('matchIsFinished')
        ? (m['matchIsFinished'] == true ? 'finished' : 'scheduled')
        : 'finished';
    final status = _pick(m, ['status', 'matchStatus', 'state'],
        fallback: defaultStatus).toLowerCase().replaceAll(' ', '_');
    final kickoff = _pick(m, ['kickoff', 'matchDateTimeUTC', 'matchDateTime']);
    final leagueName = _pick(m, ['leagueName', 'competition']);
    const finals = {'finished', 'ft', 'full_time', 'completed', 'final',
      'void', 'cancelled', 'canceled', 'abandoned', 'postponed'};
    if (id.contains('/') || home.isEmpty || away.isEmpty) {
      throw const FormatException('Home Team / Away Team မပြည့်စုံပါ။ Match ID ရှိလျှင် / မပါရပါ။');
    }
    if (!finals.contains(status)) throw FormatException(home + ' vs ' + away + ' ပွဲရလဒ် Final မဖြစ်သေးပါ။');
    final isVoid = {'void', 'cancelled', 'canceled', 'abandoned', 'postponed'}.contains(status);
    if (!isVoid && (hs == null || as == null || hs < 0 || as < 0 || hs % 1 != 0 || as % 1 != 0)) {
      throw FormatException(home + ' vs ' + away + ' Score မမှန်ပါ။');
    }
    return {
      if (id.isNotEmpty) 'matchId': id,
      'home': home, 'away': away,
      if (!isVoid) 'homeScore': hs!.toInt(),
      if (!isVoid) 'awayScore': as!.toInt(),
      'status': status, 'approved': false, 'source': source,
      if (kickoff.isNotEmpty) 'kickoff': kickoff,
      if (leagueName.isNotEmpty) 'leagueName': leagueName,
      'updatedAt': FieldValue.serverTimestamp(),
      'updatedBy': FirebaseAuth.instance.currentUser?.uid ?? '',
    };
  }

  List<String> _parseDelimitedLine(String line, String delimiter) {
    final values = <String>[];
    final buffer = StringBuffer();
    var quoted = false;
    for (var i = 0; i < line.length; i++) {
      final char = line[i];
      if (char == '"') {
        if (quoted && i + 1 < line.length && line[i + 1] == '"') {
          buffer.write('"'); i++;
        } else { quoted = !quoted; }
      } else if (!quoted && char == delimiter) {
        values.add(buffer.toString().trim()); buffer.clear();
      } else { buffer.write(char); }
    }
    if (quoted) throw const FormatException('CSV Quote မပိတ်ထားပါ။');
    values.add(buffer.toString().trim());
    return values;
  }

  List<Map<String, dynamic>> decode(String raw, String source) {
    final input = raw.trim();
    if (input.isEmpty) throw const FormatException('Result Data ထည့်ပါ။');
    if (input.startsWith('{') || input.startsWith('[')) {
      final decoded = jsonDecode(input);
      dynamic rows = decoded;
      if (decoded is Map) {
        rows = decoded['results'] ?? decoded['data'] ?? decoded['fixtures'] ?? decoded['events'];
        if (rows == null && (decoded['matchId'] != null || decoded['eventId'] != null ||
            decoded['home'] != null || decoded['homeTeam'] != null)) rows = [decoded];
      }
      if (rows is! List) throw const FormatException('JSON results/data/fixtures List မတွေ့ပါ။');
      final isOpenLiga = rows is List &&
          rows.any((e) => e is Map && e.containsKey('matchIsFinished'));
      final selectedRows = isOpenLiga
          ? (rows as List).where((e) {
              if (e is! Map || e['matchIsFinished'] != true) return false;
              final results = e['matchResults'];
              if (results is! List) return false;
              return results.any((item) => item is Map &&
                  ((item['resultTypeKind'] ?? '').toString().toLowerCase() == 'after90minutes' ||
                   _cleanHeader((item['resultName'] ?? '').toString()) == 'endergebnis'));
            }).toList()
          : rows;
      if (selectedRows is! List || selectedRows.isEmpty) {
        throw const FormatException('ပွဲပြီး 90-minute Final Result မတွေ့ပါ။');
      }
      return selectedRows.map((e) {
        if (e is! Map) throw const FormatException('Result row သည် Object ဖြစ်ရပါမည်။');
        return normalize(e, source);
      }).toList();
    }
    final lines = input.split(RegExp(r'\r?\n')).where((e) => e.trim().isNotEmpty).toList();
    if (lines.length < 2) throw const FormatException('Website Result Header နှင့် အနည်းဆုံး Result Row တစ်ကြောင်း လိုအပ်ပါသည်။');
    final delimiter = lines.first.contains('\t') ? '\t' : ',';
    final headers = _parseDelimitedLine(lines.first, delimiter);
    final normalizedHeaders = headers.map(_cleanHeader).toSet();
    final hasHome = normalizedHeaders.intersection({'home','hometeam','team1','hometeamname'}).isNotEmpty;
    final hasAway = normalizedHeaders.intersection({'away','awayteam','team2','awayteamname'}).isNotEmpty;
    if (!hasHome || !hasAway) {
      throw const FormatException('Header မှာ Home / Away (သို့) Home Team / Away Team Column ပါရပါမည်။');
    }
    final results = <Map<String, dynamic>>[];
    for (final line in lines.skip(1)) {
      final values = _parseDelimitedLine(line, delimiter);
      if (values.length != headers.length) {
        throw FormatException('Column အရေအတွက် မတူပါ။ Header နှင့် Result Row ကို တူညီအောင် Copy လုပ်ပါ။');
      }
      results.add(normalize(Map<String, dynamic>.fromIterables(headers, values), source));
    }
    if (results.isEmpty) throw const FormatException('Result Row မတွေ့ပါ။');
    return results;
  }

  String _teamKey(String value) => value.toLowerCase()
      .replaceAll('&', 'and')
      .replaceAll(RegExp(r'\b(fc|afc|cf|sc|ac)\b'), ' ')
      .replaceAll(RegExp(r'[^a-z0-9]'), '');

  Future<List<Map<String, dynamic>>> _resolveFixtureIds(List<Map<String, dynamic>> rows) async {
    final fixtures = await FirebaseFirestore.instance.collection('odds_matches').get();
    final byTeams = <String, List<String>>{};
    final fixtureData = <String, Map<String, dynamic>>{};
    for (final doc in fixtures.docs) {
      final data = doc.data();
      final home = _teamKey((data['home'] ?? '').toString());
      final away = _teamKey((data['away'] ?? '').toString());
      if (home.isEmpty || away.isEmpty) continue;
      final id = (data['eventId'] ?? doc.id).toString();
      final key = home + '::' + away;
      byTeams.putIfAbsent(key, () => []).add(id);
      fixtureData[id] = data;
    }
    final resolved = <Map<String, dynamic>>[];
    for (final row in rows) {
      final suppliedId = (row['matchId'] ?? '').toString();
      if (suppliedId.isNotEmpty && fixtureData.containsKey(suppliedId)) {
        resolved.add(row);
        continue;
      }
      final key = _teamKey(row['home'].toString()) + '::' + _teamKey(row['away'].toString());
      var matches = byTeams[key] ?? const <String>[];
      final sourceKickoff = DateTime.tryParse((row['kickoff'] ?? '').toString());
      if (sourceKickoff != null) {
        matches = matches.where((id) {
          final fixtureKickoff = DateTime.tryParse(
              (fixtureData[id]?['kickoff'] ?? '').toString());
          if (fixtureKickoff == null) return false;
          return fixtureKickoff.toUtc().difference(sourceKickoff.toUtc()).inMinutes.abs() <= 180;
        }).toList();
      }
      if (matches.length != 1) {
        final reason = matches.isEmpty ? 'Fixture မတွေ့ပါ' : 'တူညီသော Fixture ' + matches.length.toString() + ' ခုရှိနေပါသည်';
        throw FormatException(row['home'].toString() + ' vs ' + row['away'].toString() +
            ' — ' + reason + '။ Match ID၊ အသင်းအမည်နှင့် ပွဲချိန်ကို စစ်ဆေးပါ။');
      }
      final fixtureId = matches.single, fixture = fixtureData[matches.single]!;
      resolved.add({...row, 'matchId': fixtureId,
        'externalMatchId': suppliedId.isEmpty ? null : suppliedId,
        'home': fixture['home']?.toString() ?? row['home'],
        'away': fixture['away']?.toString() ?? row['away']});
    }
    return resolved;
  }

  Future<void> saveDrafts(List<Map<String, dynamic>> rows) async {
    for (final row in rows) {
      await FirebaseFirestore.instance.collection('footballResults')
          .doc(row['matchId'].toString()).set(row, SetOptions(merge: true));
    }
  }

  Future<void> importManual() async {
    if (!isOwner || working) return;
    setState(() { working = true; message = ''; });
    try {
      final rows = await _resolveFixtureIds(decode(paste.text, 'manual'));
      await saveDrafts(rows);
      if (mounted) setState(() => message = rows.length.toString() + ' ပွဲ Draft သိမ်းပြီးပါပြီ။');
      paste.clear();
    } catch (e) {
      if (mounted) setState(() => message = 'ထည့်သွင်းမရပါ: ' + e.toString());
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> fetchSource() async {
    if (!isOwner || working) return;
    setState(() { working = true; message = ''; });
    HttpClient? client;
    try {
      final uri = Uri.parse(sourceUrl.text.trim());
      if (uri.scheme != 'https' || uri.host.isEmpty) throw const FormatException('Source URL သည် HTTPS ဖြစ်ရပါမည်။');
      client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 20));
      if (apiKey.text.trim().isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ' + apiKey.text.trim());
      }
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await req.close().timeout(const Duration(seconds: 25));
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('Source HTTP ' + response.statusCode.toString());
      }
      final rows = await _resolveFixtureIds(decode(body, 'api'));
      await saveDrafts(rows);
      if (mounted) setState(() => message = 'Source မှ ' + rows.length.toString() + ' ပွဲ Draft ရရှိပါပြီ။');
    } catch (e) {
      if (mounted) setState(() => message = 'Source ချိတ်ဆက်မရပါ: ' + e.toString());
    } finally {
      client?.close(force: true);
      if (mounted) setState(() => working = false);
    }
  }

  Future<int> settlePending() async {
    final db = FirebaseFirestore.instance;
    final pending = await db.collection('betRecords').where('status', isEqualTo: 'pending').get();
    var count = 0;
    for (final candidate in pending.docs) {
      final betRef = candidate.reference;
      final ledgerRef = db.collection('pointsTransactions').doc('football_' + candidate.id);
      try {
        final done = await db.runTransaction<bool>((tx) async {
          final betSnap = await tx.get(betRef);
          final ledgerSnap = await tx.get(ledgerRef);
          if (!betSnap.exists || betSnap.data()?['status'] != 'pending' || ledgerSnap.exists) return false;
          final bet = betSnap.data()!;
          final selections = bet['selections'];
          if (selections is! List || selections.isEmpty) return false;
          final ids = selections.map((e) => e is Map ? (e['matchId'] ?? '').toString() : '').toSet();
          if (ids.contains('')) return false;
          final refs = ids.map((id) => db.collection('footballResults').doc(id)).toList();
          final snaps = <DocumentSnapshot<Map<String, dynamic>>>[];
          for (final ref in refs) {
            snaps.add(await tx.get(ref));
          }
          final byId = <String, Map<String, dynamic>>{};
          for (var i = 0; i < snaps.length; i++) {
            if (!snaps[i].exists || snaps[i].data()?['approved'] != true) return false;
            byId[refs[i].id] = snaps[i].data()!;
          }
          final uid = (bet['userId'] ?? '').toString();
          if (uid.isEmpty) return false;
          final accountRef = db.collection('pointsAccounts').doc(uid);
          final accountSnap = await tx.get(accountRef);
          if (!accountSnap.exists) return false;
          final before = (accountSnap.data()?['balance'] as num?)?.toDouble();
          if (before == null || !before.isFinite || before < 0) return false;
          final outcome = calculateFootballBetSettlement(bet: bet, resultsByMatchId: byId);
          final after = double.parse((before + outcome.payout).toStringAsFixed(2));
          final transactionId = ledgerRef.id;
          tx.update(accountRef, {
            'balance': after, 'updatedAt': FieldValue.serverTimestamp(),
            'lastTransactionId': transactionId,
          });
          tx.set(ledgerRef, {
            'type': 'footballSettlement', 'actorUid': FirebaseAuth.instance.currentUser!.uid,
            'userId': uid, 'receiverUid': uid, 'amount': outcome.payout,
            'receiverBefore': before, 'receiverAfter': after, 'betRecordId': candidate.id,
            'matchIds': ids.toList(), 'selectionResults': outcome.selectionResults,
            'createdAt': FieldValue.serverTimestamp(),
          });
          tx.update(betRef, {
            'status': outcome.status, 'settled': true, 'payout': outcome.payout,
            'settlementTransactionId': transactionId,
            'settlementDetails': outcome.selectionResults,
            'settledAt': FieldValue.serverTimestamp(),
            'settledBy': FirebaseAuth.instance.currentUser!.uid,
          });
          return true;
        });
        if (done) count++;
      } on FormatException {
        // Keep unsupported or incomplete bets pending for review.
      }
    }
    return count;
  }

  Future<void> approve(String id) async {
    if (!isOwner || working) return;
    setState(() { working = true; message = ''; });
    try {
      final ref = FirebaseFirestore.instance.collection('footballResults').doc(id);
      await FirebaseFirestore.instance.runTransaction((tx) async {
        final snap = await tx.get(ref);
        if (!snap.exists) throw StateError('Result မတွေ့ပါ။');
        if (snap.data()?['approved'] != true) {
          tx.update(ref, {
            'approved': true, 'approvedAt': FieldValue.serverTimestamp(),
            'approvedBy': FirebaseAuth.instance.currentUser!.uid,
          });
        }
      });
      final count = await settlePending();
      if (mounted) setState(() => message = 'Result အတည်ပြုပြီးပါပြီ။ Settlement ' + count.toString() + ' ခု ပြီးပါပြီ။');
    } catch (e) {
      if (mounted) setState(() => message = 'Settlement မအောင်မြင်ပါ: ' + e.toString());
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> retryPendingSettlement() async {
    if (!isOwner || working) return;
    setState(() { working = true; message = ''; });
    try {
      final count = await settlePending();
      if (mounted) {
        setState(() => message = 'Approved Result များအတွက် Pending Settlement ' + count.toString() + ' ခု ပြန်လည်စစ်ဆေးပြီးပါပြီ။');
      }
    } catch (e) {
      if (mounted) setState(() => message = 'Settlement ပြန်စစ်မရပါ: ' + e.toString());
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final results = FirebaseFirestore.instance.collection('footballResults')
        .orderBy('updatedAt', descending: true).limit(100).snapshots();
    return Scaffold(
      appBar: AppBar(title: const Text('Football Results')),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: results,
        builder: (context, snapshot) {
          if (snapshot.hasError) return Center(child: Text('Result ဖတ်မရပါ: ' + snapshot.error.toString()));
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          final docs = snapshot.data!.docs;
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              if (isOwner) ...[
                const Text('Result Source API', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                TextField(controller: sourceUrl, keyboardType: TextInputType.url,
                  decoration: const InputDecoration(labelText: 'HTTPS Source API URL')),
                TextField(controller: apiKey, obscureText: true,
                  decoration: const InputDecoration(labelText: 'Optional Bearer API Key (local only)')),
                ElevatedButton(onPressed: working ? null : fetchSource, child: const Text('FETCH SOURCE RESULTS')),
                const Divider(height: 28),
                const Text('Manual Copy / Paste (JSON / CSV / Website Table)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                TextField(controller: paste, minLines: 4, maxLines: 8,
                  decoration: const InputDecoration(alignLabelWithHint: true,
                    hintText: 'Website ဇယားကို Copy လုပ်ပြီး Paste လုပ်ပါ။ Home\tScore\tAway\tStatus\nLiverpool\t2-1\tArsenal\tFT')),
                ElevatedButton(onPressed: working ? null : importManual, child: const Text('SAVE RESULT DRAFTS')),
                if (working) const LinearProgressIndicator(),
                if (message.isNotEmpty) Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(message, style: const TextStyle(color: Colors.orangeAccent))),
                const Divider(height: 28),
              ],
              if (isOwner)
                ElevatedButton(
                  onPressed: working ? null : retryPendingSettlement,
                  child: const Text('RETRY PENDING SETTLEMENT'),
                ),
              const Text('Result List', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              if (docs.isEmpty) const Padding(padding: EdgeInsets.all(20), child: Text('Result မရှိသေးပါ။')),
              ...docs.map((doc) {
                final d = doc.data();
                final status = (d['status'] ?? '').toString();
                final approved = d['approved'] == true;
                final voided = {'void', 'cancelled', 'canceled', 'abandoned', 'postponed'}.contains(status);
                final score = voided ? status.toUpperCase() : (d['homeScore'] ?? '-').toString() + ' - ' + (d['awayScore'] ?? '-').toString();
                return Card(child: ListTile(
                  title: Text((d['home'] ?? '').toString() + '  ' + score + '  ' + (d['away'] ?? '').toString()),
                  subtitle: Text(doc.id + ' • ' + (approved ? 'Approved' : 'Draft') + ' • ' + (d['source'] ?? 'manual').toString()),
                  trailing: isOwner && !approved
                    ? TextButton(onPressed: working ? null : () => approve(doc.id), child: const Text('APPROVE & SETTLE'))
                    : Icon(approved ? Icons.verified : Icons.hourglass_empty,
                        color: approved ? Colors.green : Colors.orange),
                ));
              }),
            ],
          );
        },
      ),
    );
  }
}
