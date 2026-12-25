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

  bool get isOwner => FirebaseAuth.instance.currentUser?.uid == _footballOwnerUid;

  @override
  void dispose() {
    paste.dispose();
    sourceUrl.dispose();
    apiKey.dispose();
    super.dispose();
  }

  Map<String, dynamic> normalize(Map raw, String source) {
    final m = Map<String, dynamic>.from(raw);
    final id = (m['matchId'] ?? m['eventId'] ?? m['id'] ?? '').toString().trim();
    final home = (m['home'] ?? m['homeTeam'] ?? '').toString().trim();
    final away = (m['away'] ?? m['awayTeam'] ?? '').toString().trim();
    final hs = num.tryParse((m['homeScore'] ?? m['scoreHome'] ?? m['home_score'] ?? '').toString());
    final as = num.tryParse((m['awayScore'] ?? m['scoreAway'] ?? m['away_score'] ?? '').toString());
    final status = (m['status'] ?? 'finished').toString().toLowerCase().trim();
    const finals = {'finished', 'ft', 'full_time', 'completed', 'void', 'cancelled', 'canceled', 'abandoned', 'postponed'};
    if (id.isEmpty || id.contains('/') || home.isEmpty || away.isEmpty) {
      throw const FormatException('matchId, home, away မပြည့်စုံပါ။');
    }
    if (!finals.contains(status)) throw FormatException(id + ' ပွဲရလဒ် Final မဖြစ်သေးပါ။');
    final isVoid = {'void', 'cancelled', 'canceled', 'abandoned', 'postponed'}.contains(status);
    if (!isVoid && (hs == null || as == null || hs < 0 || as < 0 || hs % 1 != 0 || as % 1 != 0)) {
      throw FormatException(id + ' Score မမှန်ပါ။');
    }
    return {
      'matchId': id, 'home': home, 'away': away,
      if (!isVoid) 'homeScore': hs!.toInt(),
      if (!isVoid) 'awayScore': as!.toInt(),
      'status': status, 'approved': false, 'source': source,
      'updatedAt': FieldValue.serverTimestamp(),
      'updatedBy': FirebaseAuth.instance.currentUser?.uid ?? '',
    };
  }

  List<Map<String, dynamic>> decode(String raw, String source) {
    final input = raw.trim();
    if (input.isEmpty) throw const FormatException('Result Data ထည့်ပါ။');
    if (input.startsWith('{') || input.startsWith('[')) {
      final decoded = jsonDecode(input);
      dynamic rows = decoded;
      if (decoded is Map) {
        rows = decoded['results'] ?? decoded['data'] ?? decoded['fixtures'] ?? decoded['events'];
        if (rows == null && (decoded['matchId'] != null || decoded['eventId'] != null)) rows = [decoded];
      }
      if (rows is! List) throw const FormatException('JSON results/data/fixtures List မတွေ့ပါ။');
      return rows.map((e) {
        if (e is! Map) throw const FormatException('Result row သည် Object ဖြစ်ရပါမည်။');
        return normalize(e, source);
      }).toList();
    }
    final lines = input.split(RegExp(r'\r?\n')).where((e) => e.trim().isNotEmpty).toList();
    if (lines.length < 2) throw const FormatException('CSV Header နှင့် Result Row ထည့်ပါ။');
    final headers = lines.first.split(',').map((e) => e.trim()).toList();
    return lines.skip(1).map((line) {
      final values = line.split(',').map((e) => e.trim()).toList();
      if (values.length != headers.length) throw FormatException('CSV Column မတူပါ: ' + line);
      return normalize(Map.fromIterables(headers, values), source);
    }).toList();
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
      final rows = decode(paste.text, 'manual');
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
      final rows = decode(body, 'api');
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
                const Text('Manual Copy / Paste (JSON or CSV)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                TextField(controller: paste, minLines: 4, maxLines: 8,
                  decoration: const InputDecoration(alignLabelWithHint: true,
                    hintText: '{"results":[{"matchId":"event-123","home":"Team A","away":"Team B","homeScore":2,"awayScore":1,"status":"finished"}]}')),
                ElevatedButton(onPressed: working ? null : importManual, child: const Text('SAVE RESULT DRAFTS')),
                if (working) const LinearProgressIndicator(),
                if (message.isNotEmpty) Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(message, style: const TextStyle(color: Colors.orangeAccent))),
                const Divider(height: 28),
              ],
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
