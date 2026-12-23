import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_core/firebase_core.dart';
import 'firebase_options.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

const navy = Color(0xFF07152F);
const panel = Color(0xFF10264D);
const appRole = String.fromEnvironment('APP_ROLE', defaultValue: 'user');
const appAccent = appRole == 'owner' ? Color(0xFFDC2626) : appRole == 'agent' ? Color(0xFF2563EB) : Color(0xFF08C66A);
const green = appAccent;
const pale = Color(0xFFEAF0FA);
const adminUid = 'hdUBFrU7loZ6Xm9tqven5xq11WD2';
const phoneDomain = '@greatsportsbook.app';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  } catch (e) {
    debugPrint('Firebase initialization: $e');
  }
  await AppStore.instance.load();
  runApp(const GreatApp());
}

String phoneToEmail(String phone) {
  final digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
  return '$digits$phoneDomain';
}

String normalizePhone(String phone) =>
    phone.replaceAll(RegExp(r'[^0-9]'), '');

int threeDPayoutMultiplier(String bet, String winner) {
  if (!RegExp(r'^\d{3}$').hasMatch(bet) ||
      !RegExp(r'^\d{3}$').hasMatch(winner)) return 0;
  if (bet == winner) return 550;
  final betDigits = bet.split('')..sort();
  final winnerDigits = winner.split('')..sort();
  if (betDigits.join() == winnerDigits.join()) return 10;
  if (bet.substring(0, 2) == winner.substring(0, 2) &&
      (int.parse(bet[2]) - int.parse(winner[2])).abs() == 1) return 10;
  return 0;
}

int timeValue(String value) {
  try {
    final parts = value.trim().split(' ');
    final hm = parts[0].split(':');
    var hour = int.parse(hm[0]);
    final minute = int.parse(hm[1]);
    final period = parts.length > 1 ? parts[1].toUpperCase() : '';
    if (period == 'PM' && hour != 12) hour += 12;
    if (period == 'AM' && hour == 12) hour = 0;
    return hour * 60 + minute;
  } catch (_) {
    return 99999;
  }
}

class AppStore extends ChangeNotifier {
  AppStore._();
  static final instance = AppStore._();

  double balance = 1000;
  bool english = false;
  String slipType = 'Single';
  bool sortByTime = false;

  final List<Map<String, dynamic>> slip = [];
  final List<Map<String, dynamic>> betHistory = [];
  List<Map<String, dynamic>> announcements = [];
  List<Map<String, dynamic>> competitions = [];
  List<Map<String, dynamic>> agents = [];
  String? lastBetError;

  Map<String, dynamic>? get currentAgent {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return null;
    for (final agent in agents) {
      if (agent['uid']?.toString() == uid) return agent;
    }
    return null;
  }

  final List<Map<String, dynamic>> matches = [
    {
      'id': 'm1',
      'league': 'England - Premier League',
      'time': '7:30 PM',
      'home': 'Chelsea',
      'away': 'Aston Villa',
      'handicapTeam': 'Aston Villa',
      'handicap': 'L-80',
      'overUnder': '2-100'
    },
    {
      'id': 'm2',
      'league': 'Spain - La Liga',
      'time': '8:00 PM',
      'home': 'Real Madrid',
      'away': 'Barcelona',
      'handicapTeam': 'Real Madrid',
      'handicap': '1+80',
      'overUnder': '3+50'
    },
    {
      'id': 'm3',
      'league': 'Italy - Serie A',
      'time': '9:00 PM',
      'home': 'Inter Milan',
      'away': 'AC Milan',
      'handicapTeam': 'Inter Milan',
      'handicap': 'L-50',
      'overUnder': '2-50'
    },
    {
      'id': 'm4',
      'league': 'Germany - Bundesliga',
      'time': '10:00 PM',
      'home': 'Bayern Munich',
      'away': 'Dortmund',
      'handicapTeam': 'Bayern Munich',
      'handicap': '1-80',
      'overUnder': '3-50'
    },
    {
      'id': 'm5',
      'league': 'France - Ligue 1',
      'time': '10:30 PM',
      'home': 'PSG',
      'away': 'Marseille',
      'handicapTeam': 'PSG',
      'handicap': '1+50',
      'overUnder': '3+80'
    },
  ];

  bool get isOwner =>
      FirebaseAuth.instance.currentUser?.uid == adminUid;

  List<String> get leagueNames {
    final names = <String>{};
    for (final m in matches) {
      names.add(m['league'].toString());
    }
    for (final c in competitions) {
      if (c['active'] != false) {
        names.add(c['name'].toString());
      }
    }
    return names.toList();
  }

  int rankOf(String name) {
    for (final c in competitions) {
      if (c['name'] == name) {
        return (c['rank'] as num?)?.toInt() ?? 999;
      }
    }
    final defaults = [
      'England - Premier League',
      'Spain - La Liga',
      'Italy - Serie A',
      'Germany - Bundesliga',
      'France - Ligue 1',
    ];
    final index = defaults.indexOf(name);
    return index < 0 ? 999 : index + 1;
  }

  bool isTopFive(String name) => rankOf(name) <= 5;

  bool pointsAccountLoaded = false;
  String? pointsAccountListeningUid;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
      pointsAccountSubscription;
  String? agentsListeningUid;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>?
      agentsCollectionSubscription;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
      ownAgentSubscription;
  String? pointsAccountError;

  Future<void> loadPointsAccount() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    try {
      if (pointsAccountListeningUid != user.uid) {
        await pointsAccountSubscription?.cancel();
        pointsAccountSubscription = null;
        pointsAccountListeningUid = user.uid;
        pointsAccountLoaded = false;
        balance = 0;
        pointsAccountError = null;
        notifyListeners();
      }

      if (isOwner) {
        await pointsAccountSubscription?.cancel();
        pointsAccountSubscription = null;
        balance = 0;
        pointsAccountLoaded = true;
        pointsAccountError = null;
        notifyListeners();
        return;
      }

      final accountRef = FirebaseFirestore.instance
          .collection('pointsAccounts').doc(user.uid);
      final snapshot = await accountRef.get();
      if (FirebaseAuth.instance.currentUser?.uid != user.uid ||
          pointsAccountListeningUid != user.uid) return;

      balance = snapshot.exists
          ? ((snapshot.data()?['balance'] as num?)?.toDouble() ?? 0)
          : 0;
      pointsAccountLoaded = true;
      pointsAccountError = snapshot.exists
          ? null
          : 'Demo Points Account မရှိသေးပါ။ Agent ထံမှ Points လက်ခံပြီးမှ အသုံးပြုနိုင်ပါသည်။';

      if (pointsAccountSubscription == null) {
        pointsAccountSubscription = accountRef.snapshots().listen((liveSnapshot) {
          if (FirebaseAuth.instance.currentUser?.uid != user.uid ||
              pointsAccountListeningUid != user.uid) return;
          balance = liveSnapshot.exists
              ? ((liveSnapshot.data()?['balance'] as num?)?.toDouble() ?? 0)
              : 0;
          pointsAccountError = liveSnapshot.exists
              ? null
              : 'Demo Points Account မရှိသေးပါ။ Agent ထံမှ Points လက်ခံပြီးမှ အသုံးပြုနိုင်ပါသည်။';
          pointsAccountLoaded = true;
          notifyListeners();
        }, onError: (Object error) {
          if (FirebaseAuth.instance.currentUser?.uid != user.uid ||
              pointsAccountListeningUid != user.uid) return;
          pointsAccountError = 'Demo Points လက်ကျန် Update မရပါ။';
          debugPrint('Points account listener: $error');
          notifyListeners();
        });
      }
      notifyListeners();
    } catch (e) {
      if (FirebaseAuth.instance.currentUser?.uid == user.uid) {
        pointsAccountLoaded = false;
        pointsAccountError = 'Demo Points လက်ကျန် ဖတ်မရပါ။ Internet / Firestore Rules စစ်ဆေးပါ။';
        debugPrint('Points account load: $e');
        notifyListeners();
      }
      rethrow;
    }
  }

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    balance = 0;
    pointsAccountLoaded = false;
    english = p.getBool('english') ?? false;

    final saved = p.getString('betHistory');
    if (saved != null) {
      try {
        final data = jsonDecode(saved);
        if (data is List) {
          betHistory.addAll(
            data.map((e) => Map<String, dynamic>.from(e)),
          );
        }
      } catch (e) {
        debugPrint('History load: $e');
      }
    }

    try {
      final ref = FirebaseFirestore.instance
          .collection('app_config')
          .doc('main');

      final snapshot = await ref.get();
      final data = snapshot.data() ?? {};

      if (data['announcements'] is List) {
        announcements = List<Map<String, dynamic>>.from(
          (data['announcements'] as List)
              .map((e) => Map<String, dynamic>.from(e)),
        );
      }

      if (data['competitions'] is List) {
        competitions = List<Map<String, dynamic>>.from(
          (data['competitions'] as List)
              .map((e) => Map<String, dynamic>.from(e)),
        );
      }

      if (isOwner && data['agents'] is List) {
        await migrateLegacyAgents(data['agents'] as List);
      }
      await loadPrivateAgents();
      ref.snapshots().listen((s) {
        if (!s.exists) return;
        final d = s.data() ?? {};

        if (d['announcements'] is List) {
          announcements = List<Map<String, dynamic>>.from(
            (d['announcements'] as List)
                .map((e) => Map<String, dynamic>.from(e)),
          );
        }

        if (d['competitions'] is List) {
          competitions = List<Map<String, dynamic>>.from(
            (d['competitions'] as List)
                .map((e) => Map<String, dynamic>.from(e)),
          );
        }

        notifyListeners();
      });
    } catch (e) {
      debugPrint('Firestore load: $e');
    }

    notifyListeners();
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    // Demo Points are Firestore-authoritative; only preferences/history stay local.
    await p.setBool('english', english);
    await p.setString('betHistory', jsonEncode(betHistory));
  }

  Future<void> saveCompetitions() async {
    await FirebaseFirestore.instance
        .collection('app_config')
        .doc('main')
        .set({'competitions': competitions}, SetOptions(merge: true));
    notifyListeners();
  }

  Future<void> migrateLegacyAgents(List legacyAgents) async {
    final db = FirebaseFirestore.instance;
    final batch = db.batch();
    final usedCodes = <String>{};

    for (final item in legacyAgents) {
      if (item is! Map) continue;
      final agent = Map<String, dynamic>.from(item);
      final uid = agent['uid']?.toString() ?? '';
      if (uid.isEmpty) continue;

      var code = agent['agentCode']?.toString() ?? '';
      if (code.length != 6 || int.tryParse(code) == null || usedCodes.contains(code)) {
        do {
          code = (100000 + Random.secure().nextInt(900000)).toString();
        } while (usedCodes.contains(code));
      }
      usedCodes.add(code);
      agent['agentCode'] = code;

      batch.set(db.collection('agents').doc(uid), agent);
      batch.set(db.collection('agentCodes').doc(code), {
        'uid': uid,
        'name': agent['name']?.toString() ?? '',
        'phone': agent['phone']?.toString() ?? '',
        'minLimit': agent['minLimit'] ?? 0,
        'maxLimit': agent['maxLimit'] ?? 0,
        'active': agent['active'] != false,
        'bettingEnabled': agent['bettingEnabled'] != false,
      });
    }

    batch.set(
      db.collection('app_config').doc('main'),
      {'agents': FieldValue.delete()},
      SetOptions(merge: true),
    );
    await batch.commit();
  }

  Future<void> loadPrivateAgents() async {
    final db = FirebaseFirestore.instance;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    final owner = isOwner;

    if (agentsListeningUid != user.uid) {
      await agentsCollectionSubscription?.cancel();
      await ownAgentSubscription?.cancel();
      agentsCollectionSubscription = null;
      ownAgentSubscription = null;
      agentsListeningUid = user.uid;
      agents = [];
      notifyListeners();
    }

    bool isCurrentLoad() =>
        FirebaseAuth.instance.currentUser?.uid == user.uid &&
        agentsListeningUid == user.uid;

    try {
      QuerySnapshot<Map<String, dynamic>>? result;
      if (owner) {
        final configSnapshot =
            await db.collection('app_config').doc('main').get();
        if (!isCurrentLoad()) return;
        final legacyAgents = configSnapshot.data()?['agents'];
        if (legacyAgents is List && legacyAgents.isNotEmpty) {
          await migrateLegacyAgents(legacyAgents);
          if (!isCurrentLoad()) return;
        }
        result = await db.collection('agents').get();
      } else {
        final own = await db.collection('agents').doc(user.uid).get();
        if (!isCurrentLoad()) return;
        agents = own.exists ? [own.data()!] : [];
        notifyListeners();
      }

      if (!isCurrentLoad()) return;
      if (result != null) {
        agents = result.docs.map((doc) => doc.data()).toList();
        agents.sort((a, b) =>
            (a['name'] ?? '').toString().compareTo((b['name'] ?? '').toString()));

        // Upgrade existing lookup documents with current Owner-set limit ceilings.
        final codeBatch = db.batch();
        var codeUpdates = 0;
        for (final agent in agents) {
          final code = agent['agentCode']?.toString() ?? '';
          final uid = agent['uid']?.toString() ?? '';
          if (code.length != 6 || uid.isEmpty) continue;
          codeBatch.set(db.collection('agentCodes').doc(code), {
            'uid': uid,
            'name': agent['name']?.toString() ?? '',
            'minLimit': agent['minLimit'] ?? 0,
            'maxLimit': agent['maxLimit'] ?? 0,
            'active': agent['active'] != false,
            'bettingEnabled': agent['bettingEnabled'] != false,
          });
          codeUpdates++;
        }
        if (codeUpdates > 0) await codeBatch.commit();
        if (!isCurrentLoad()) return;
        notifyListeners();
      }

      if (!isCurrentLoad()) return;
      if (owner) {
        if (agentsCollectionSubscription == null) {
          agentsCollectionSubscription =
              db.collection('agents').snapshots().listen((snapshot) {
            if (!isCurrentLoad() || !isOwner) return;
            agents = snapshot.docs.map((doc) => doc.data()).toList();
            agents.sort((a, b) =>
                (a['name'] ?? '').toString().compareTo((b['name'] ?? '').toString()));
            notifyListeners();
          });
        }
      } else if (ownAgentSubscription == null) {
        ownAgentSubscription =
            db.collection('agents').doc(user.uid).snapshots().listen((snapshot) {
          if (!isCurrentLoad() || isOwner) return;
          agents = snapshot.exists ? [snapshot.data()!] : [];
          notifyListeners();
        });
      }
    } catch (e) {
      if (isCurrentLoad()) {
        debugPrint('Private Agent load: $e');
      }
    }
  }

  Future<void> saveAgents() async {
    final db = FirebaseFirestore.instance;
    final batch = db.batch();

    for (final agent in agents) {
      final uid = agent['uid']?.toString() ?? '';
      final code = agent['agentCode']?.toString() ?? '';
      if (uid.isEmpty || code.length != 6) {
        throw StateError('Agent UID သို့မဟုတ် Agent Code မမှန်ပါ။');
      }

      batch.set(db.collection('agents').doc(uid), agent);
      batch.set(db.collection('agentCodes').doc(code), {
        'uid': uid,
        'name': agent['name']?.toString() ?? '',
        'phone': agent['phone']?.toString() ?? '',
        'minLimit': agent['minLimit'] ?? 0,
        'maxLimit': agent['maxLimit'] ?? 0,
        'active': agent['active'] != false,
        'bettingEnabled': agent['bettingEnabled'] != false,
      });
    }

    batch.set(
      db.collection('app_config').doc('main'),
      {'agents': FieldValue.delete()},
      SetOptions(merge: true),
    );
    await batch.commit();
    notifyListeners();
  }

  Map<String, dynamic>? pickFor(String id) {
    for (final p in slip) {
      if (p['matchId'] == id) return p;
    }
    return null;
  }

  void addPick({
    required String matchId,
    required String match,
    required String team,
    required String odds,
    required String type,
  }) {
    final existing = pickFor(matchId);

    if (existing != null &&
        existing['team'] == team &&
        existing['odds'] == odds &&
        existing['type'] == type) {
      slip.removeWhere((p) => p['matchId'] == matchId);
    } else {
      if (slipType == 'Parley' &&
          existing == null &&
          slip.length >= 6) return;

      slip.removeWhere((p) => p['matchId'] == matchId);
      slip.add({
        'matchId': matchId,
        'match': match,
        'team': team,
        'odds': odds,
        'type': type,
        'amount': 0.0,
      });
    }
    notifyListeners();
  }

  void removePick(String id) {
    slip.removeWhere((p) => p['matchId'] == id);
    notifyListeners();
  }

  void clearSlip() {
    slip.clear();
    notifyListeners();
  }

  void setSlipType(String type) {
    slipType = type;
    notifyListeners();
  }

  void changeAmount(String id, double amount) {
    final p = pickFor(id);
    if (p == null) return;
    p['amount'] = amount;
    notifyListeners();
  }

  double get totalAmount => slip.fold<double>(
    0,
    (sum, p) => sum + ((p['amount'] ?? 0) as num).toDouble(),
  );

  Future<bool> confirmBet(double stake, {String? singleMatchId}) async {
    lastBetError = null;
    final signedInUser = FirebaseAuth.instance.currentUser;
    if (signedInUser == null || isOwner || appRole == 'owner') {
      lastBetError = 'Owner အကောင့်တွင် Betting လုပ်ခွင့်မရှိပါ။';
      return false;
    }
    if (!pointsAccountLoaded) {
      try {
        await loadPointsAccount();
      } catch (_) {
        lastBetError = pointsAccountError ?? 'Demo Points လက်ကျန် ဖတ်မရပါ။';
        return false;
      }
    }
    final betPicks = slipType == 'Single' && singleMatchId != null
        ? slip.where((p) => p['matchId'] == singleMatchId).toList()
        : slip;
    if (slip.isEmpty || betPicks.isEmpty ||
        (slipType == 'Single' && singleMatchId == null) ||
        stake <= 0 || stake > balance) {
      lastBetError = 'Bet ပမာဏ သို့မဟုတ် ရွေးချယ်ထားသောပွဲကို စစ်ဆေးပါ။';
      return false;
    }

    Map<String, dynamic>? agent = currentAgent;
    if (agent != null) {
      final freshAgent = await FirebaseFirestore.instance.collection('agents').doc(signedInUser.uid).get();
      final agentData = freshAgent.data();
      if (!freshAgent.exists || agentData == null || agentData['active'] != true) {
        lastBetError = 'Agent အကောင့်သည် Active မဖြစ်ပါ။';
        return false;
      }
      agent = agentData;
      if (agentData['bettingEnabled'] == false) { lastBetError = 'Owner က Agent Betting ခွင့်ကို ပိတ်ထားပါသည်။'; return false; }
      final minLimit = (agentData['minLimit'] as num?)?.toDouble() ?? 0;
      final maxLimit = (agentData['maxLimit'] as num?)?.toDouble() ?? 0;
      if (stake < minLimit || stake > maxLimit) {
        lastBetError = 'Agent Bet Limit သည် $minLimit မှ $maxLimit အတွင်း ဖြစ်ရပါမည်။';
        return false;
      }
    }

    String agentIdAtPlacement = '';
    String agentNameAtPlacement = '';
    String accountDisplayName = 'Account';
    try {
      final profileSnapshot = await FirebaseFirestore.instance
          .collection('userProfiles').doc(signedInUser.uid).get();
      final profile = profileSnapshot.data();
      accountDisplayName = profile?['displayName']?.toString()
          ?? agent?['name']?.toString() ?? 'Account';
      if (agent == null && (profile == null || profile['role'] != 'user' || profile['isActive'] == false || profile['bettingEnabled'] == false)) {
        lastBetError = 'User အကောင့်တွင် Betting လုပ်ခွင့်မရှိပါ။'; return false;
      }
      final assignedAgentId = profile?['agentId']?.toString() ?? '';
      if (assignedAgentId.isNotEmpty) {
        final code = profile?['agentCode']?.toString() ?? '';
        final codeSnapshot = code.isEmpty ? null : await FirebaseFirestore.instance
            .collection('agentCodes').doc(code).get();
        final linked = codeSnapshot?.data();
        if (codeSnapshot == null || !codeSnapshot.exists ||
            linked?['uid'] != assignedAgentId || linked?['active'] != true || linked?['bettingEnabled'] == false) {
          lastBetError = 'ချိတ်ဆက်ထားသော Agent သည် Active မဖြစ်တော့ပါ။';
          return false;
        }
        final minLimit = (profile?['minBetLimit'] as num?)?.toDouble() ?? 0;
        final maxLimit = (profile?['maxBetLimit'] as num?)?.toDouble() ?? 0;
        final agentMin = (linked?['minLimit'] as num?)?.toDouble() ?? 0;
        final agentMax = (linked?['maxLimit'] as num?)?.toDouble() ?? 0;
        if (maxLimit <= 0 || stake < minLimit || stake > maxLimit ||
            stake < agentMin || stake > agentMax) {
          lastBetError = maxLimit <= 0
              ? 'Agent မှ User Bet Limit မသတ်မှတ်ရသေးပါ။'
              : 'User Bet Limit သည် $minLimit မှ $maxLimit အတွင်း ဖြစ်ရပါမည်။';
          return false;
        }
        agentIdAtPlacement = assignedAgentId;
        agentNameAtPlacement = profile?['agentName']?.toString() ?? '';
      } else if (agent != null) {
        agentIdAtPlacement = signedInUser.uid;
        agentNameAtPlacement = agent['name']?.toString() ?? '';
      }
    } catch (e) {
      debugPrint('Bet Agent attribution read: $e');
      lastBetError = 'User / Agent Limit စစ်ဆေးမရပါ။ Internet / Firestore Rules စစ်ဆေးပါ။';
      return false;
    }

    final selections = betPicks.map((p) => <String, dynamic>{
      'matchId': p['matchId'], 'match': p['match'], 'team': p['team'],
      'odds': p['odds'], 'type': p['type'],
      'amount': slipType == 'Single' ? p['amount'] : stake,
    }).toList();
    final record = <String, dynamic>{
      'userId': signedInUser.uid,
      'userName': accountDisplayName,
      'betType': slipType, 'type': slipType, 'stake': stake,
      'agentIdAtPlacement': agentIdAtPlacement,
      'agentNameAtPlacement': agentNameAtPlacement,
      'selections': selections, 'status': 'pending',
      'createdAt': DateTime.now().toIso8601String(),
    };

    try {
      final db = FirebaseFirestore.instance;
      final accountRef = db.collection('pointsAccounts').doc(signedInUser.uid);
      final betRef = db.collection('betRecords').doc();
      final txRef = db.collection('pointsTransactions').doc();
      var updatedBalance = 0.0;
      await db.runTransaction((transaction) async {
        final accountSnapshot = await transaction.get(accountRef);
        if (!accountSnapshot.exists) {
          throw StateError('Demo Points Account မရှိသေးပါ။ Agent ထံမှ Points လက်ခံပါ။');
        }
        final account = accountSnapshot.data()!;
        final before = (account['balance'] as num?)?.toDouble() ?? 0;
        if (before < stake) throw StateError('Demo Points မလုံလောက်ပါ။');
        if (account['role'] != 'user' && account['role'] != 'agent') {
          throw StateError('Demo Points Account အမျိုးအစား မမှန်ပါ။');
        }
        updatedBalance = before - stake;
        transaction.update(accountRef, {
          'balance': updatedBalance,
          'updatedAt': FieldValue.serverTimestamp(),
          'lastTransactionId': txRef.id,
        });
        transaction.set(betRef, {
          ...record,
          'createdAt': FieldValue.serverTimestamp(),
          'pointsTransactionId': txRef.id,
        });
        transaction.set(txRef, {
          'type': 'bet', 'actorUid': signedInUser.uid,
          'senderUid': signedInUser.uid, 'receiverUid': '',
          'senderName': accountDisplayName,
          'receiverName': '', 'userId': signedInUser.uid,
          'agentId': agentIdAtPlacement, 'amount': stake,
          'senderBefore': before, 'senderAfter': updatedBalance,
          'receiverBefore': 0, 'receiverAfter': 0,
          'balanceBefore': before, 'balanceAfter': updatedBalance,
          'betType': slipType,
          'selections': selections,
          'betRecordId': betRef.id,
          'createdAt': FieldValue.serverTimestamp(),
        });
      });

      balance = updatedBalance;
      pointsAccountLoaded = true;
      betHistory.insert(0, record);
      try {
        await save();
      } catch (e) {
        debugPrint('Local bet history cache save: $e');
      }
      slip.clear();
      notifyListeners();
      return true;
    } catch (e) {
      lastBetError = e is StateError
          ? e.message
          : 'Bet သိမ်းမရပါ။ Internet / Firestore Rules ကို စစ်ဆေးပါ။';
      debugPrint('Firestore bet transaction: $e');
      return false;
    }
  }


  void toggleLanguage() {
    english = !english;
    save();
    notifyListeners();
  }
}

// APP
class GreatApp extends StatelessWidget {
  const GreatApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: appRole == 'owner' ? 'Great Owner' : appRole == 'agent' ? 'Great Agent' : 'Great User',
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: navy,
        primaryColor: green,
        colorScheme: const ColorScheme.dark(
          primary: green,
          secondary: green,
          surface: panel,
        ),
        useMaterial3: true,
      ),
      home: const AuthGate(),
    );
  }
}

// LOGIN GATE
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  String? _checkingUid;
  Future<bool>? _roleCheck;

  Future<bool> _checkRole(User user) {
    if (_checkingUid != user.uid || _roleCheck == null) {
      _checkingUid = user.uid;
      _roleCheck = _accountMatchesAppRole(user).timeout(
        const Duration(seconds: 15),
        onTimeout: () => throw TimeoutException(
          'အကောင့်အခန်းကဏ္ဍ စစ်ဆေးချိန်ကြာမြင့်နေပါသည်။ Internet နှင့် Firestore ချိတ်ဆက်မှုကို စစ်ဆေးပါ။',
        ),
      );
    }
    return _roleCheck!;
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator(color: green)),
          );
        }

        final user = snapshot.data;
        if (user == null) {
          _checkingUid = null;
          _roleCheck = null;
          return const UserLoginPage();
        }

        return FutureBuilder<bool>(
          future: _checkRole(user),
          builder: (context, roleSnapshot) {
            if (roleSnapshot.connectionState == ConnectionState.waiting) {
              return const Scaffold(
                body: Center(child: CircularProgressIndicator(color: green)),
              );
            }
            if (roleSnapshot.hasError) {
              final error = roleSnapshot.error;
              var message = 'အကောင့်အချက်အလက် စစ်ဆေးမရပါ။';
              if (error is FirebaseException) {
                if (error.code == 'permission-denied') {
                  message = 'Firestore ခွင့်ပြုချက် မရှိပါ။ Firebase Console မှ Firestore Rules ကို Publish လုပ်ထားခြင်း ရှိ၊ မရှိ စစ်ဆေးပါ။';
                } else if (error.code == 'unavailable' ||
                    error.code == 'deadline-exceeded') {
                  message = 'Firebase ချိတ်ဆက်မှု မရပါ။ Internet ပြန်စစ်ပြီး ထပ်ကြိုးစားပါ။';
                } else {
                  message = 'Firebase အမှား (' + error.code + '): ' + (error.message ?? '');
                }
              } else if (error is TimeoutException) {
                message = error.message ?? message;
              }
              return RoleCheckErrorPage(
                message: message,
                onRetry: () => setState(() => _roleCheck = _accountMatchesAppRole(user).timeout(
                  const Duration(seconds: 15),
                )),
                onLogout: () => FirebaseAuth.instance.signOut(),
              );
            }
            if (roleSnapshot.data != true) {
              final retryRoleCheck = () {
                setState(() {
                  _checkingUid = null;
                  _roleCheck = null;
                });
              };
              if (appRole == 'user') {
                return UserProfileRecoveryPage(
                  user: user,
                  onCompleted: retryRoleCheck,
                  onLogout: () => FirebaseAuth.instance.signOut(),
                );
              }
              return RoleMismatchPage(user: user, onRetry: retryRoleCheck);
            }
            return const MainShell();
          },
        );
      },
    );
  }
}

Future<bool> _accountMatchesAppRole(User user) async {
  if (appRole == 'owner') return user.uid == adminUid;
  if (user.uid == adminUid) return false;
  if (appRole == 'agent') {
    final d = await FirebaseFirestore.instance
        .collection('agents')
        .doc(user.uid)
        .get()
        .timeout(const Duration(seconds: 12));
    return d.exists && d.data()?['active'] == true;
  }
  final d = await FirebaseFirestore.instance
      .collection('userProfiles')
      .doc(user.uid)
      .get()
      .timeout(const Duration(seconds: 12));
  return d.exists && d.data()?['role'] == 'user';
}

class RoleCheckErrorPage extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  final VoidCallback onLogout;

  const RoleCheckErrorPage({
    super.key,
    required this.message,
    required this.onRetry,
    required this.onLogout,
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, color: Colors.orangeAccent, size: 42),
              const SizedBox(height: 16),
              const Text('အကောင့်ဝင်ပြီးပါပြီ။ Agent ခွင့်ပြုချက်စစ်ဆေးရာတွင် ပြဿနာရှိနေပါသည်။',
                textAlign: TextAlign.center,
                style: TextStyle(color: pale, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              Text(message, textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70)),
              const SizedBox(height: 20),
              ElevatedButton(onPressed: onRetry, child: const Text('ပြန်စစ်မည်')),
              TextButton(onPressed: onLogout, child: const Text('LOG OUT')),
            ],
          ),
        ),
      ),
    ),
  );
}

// Self-service repair for an authenticated User whose Firestore profile is missing.
class UserProfileRecoveryPage extends StatefulWidget {
  final User user;
  final VoidCallback onCompleted;
  final VoidCallback onLogout;

  const UserProfileRecoveryPage({
    super.key,
    required this.user,
    required this.onCompleted,
    required this.onLogout,
  });

  @override
  State<UserProfileRecoveryPage> createState() => _UserProfileRecoveryPageState();
}

class _UserProfileRecoveryPageState extends State<UserProfileRecoveryPage> {
  final agentCode = TextEditingController();
  bool loading = false;
  String? errorText;

  @override
  void dispose() {
    agentCode.dispose();
    super.dispose();
  }

  Future<void> linkProfile() async {
    final code = agentCode.text.trim();
    if (code.length != 6 || int.tryParse(code) == null) {
      setState(() => errorText = 'Agent Code ဂဏန်း ၆ လုံး ထည့်ပါ။');
      return;
    }
    if (FirebaseAuth.instance.currentUser?.uid != widget.user.uid) {
      setState(() => errorText = 'Login အကောင့် ပြောင်းလဲသွားပါသည်။ ပြန်ဝင်ပါ။');
      return;
    }

    setState(() {
      loading = true;
      errorText = null;
    });

    try {
      final db = FirebaseFirestore.instance;
      final profileRef = db.collection('userProfiles').doc(widget.user.uid);
      final existingProfile = await profileRef.get();
      if (existingProfile.exists) {
        throw StateError('ဒီအကောင့်အတွက် Profile ရှိပြီးသားဖြစ်နေပါသည်။ Agent သို့ Owner ထံ ဆက်သွယ်ပါ။');
      }

      final codeSnapshot = await db.collection('agentCodes').doc(code).get();
      final codeData = codeSnapshot.data();
      if (!codeSnapshot.exists ||
          codeData == null ||
          codeData['active'] != true ||
          (codeData['uid']?.toString() ?? '').isEmpty) {
        throw StateError('Agent Code မမှန်ပါ သို့မဟုတ် Agent အသုံးပြုခွင့် ပိတ်ထားပါသည်။');
      }

      final agentUid = codeData['uid'].toString();
      final minLimit = (codeData['minLimit'] as num?)?.toDouble() ?? -1;
      final maxLimit = (codeData['maxLimit'] as num?)?.toDouble() ?? -1;
      if (minLimit < 0 || maxLimit <= 0 || minLimit > maxLimit) {
        throw StateError('Agent Bet Limit အချက်အလက် မမှန်ပါ။ Agent ထံ ဆက်သွယ်ပါ။');
      }

      final email = widget.user.email ?? '';
      final emailLocal = email.contains('@') ? email.split('@').first : '';
      final phoneNumber = normalizePhone(emailLocal);
      final now = DateTime.now().toUtc().toIso8601String();
      final profile = <String, dynamic>{
        'uid': widget.user.uid,
        'displayName': (widget.user.displayName ?? '').trim().isEmpty
            ? 'User'
            : widget.user.displayName!.trim(),
        'role': 'user',
        'agentId': agentUid,
        'agentName': codeData['name']?.toString() ?? '',
        'agentCode': code,
        'minBetLimit': minLimit,
        'maxBetLimit': maxLimit,
        'isActive': true,
        'bettingEnabled': true,
        'is3DEnabled': true,
        'createdAt': now,
        'updatedAt': now,
      };
      if (phoneNumber.isNotEmpty) profile['phone'] = phoneNumber;

      await profileRef.set(profile);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Agent နှင့် ချိတ်ဆက်ပြီးပါပြီ။ Home Page ဝင်နေပါသည်။')),
      );
      widget.onCompleted();
    } on FirebaseException catch (e) {
      if (mounted) {
        setState(() => errorText = e.code == 'permission-denied'
            ? 'Profile ဖန်တီးခွင့် မရှိပါ။ လက်ရှိ Firestore Rules ကို Publish လုပ်ထားခြင်း ရှိ၊ မရှိ စစ်ဆေးပါ။'
            : 'Firebase အမှား: ${e.message ?? e.code}');
      }
    } catch (e) {
      if (mounted) {
        final message = e is StateError ? e.message.toString() : e.toString();
        setState(() => errorText = message);
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(Icons.link, color: green, size: 48),
                  const SizedBox(height: 16),
                  const Text(
                    'USER ACCOUNT ချိတ်ဆက်ရန်',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: green, fontSize: 21, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'ဒီ Login အကောင့်အတွက် User Profile မတွေ့သေးပါ။ မိမိကို ဖန်တီးပေးထားသော Agent ရဲ့ ၆ လုံးပါ Agent Code ကို ထည့်ပါ။',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white70),
                  ),
                  const SizedBox(height: 18),
                  TextField(
                    controller: agentCode,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    textAlign: TextAlign.center,
                    decoration: const InputDecoration(
                      labelText: 'Agent Code',
                      hintText: 'ဥပမာ 606924',
                      filled: true,
                      fillColor: panel,
                      counterText: '',
                    ),
                  ),
                  if (errorText != null) ...[
                    const SizedBox(height: 12),
                    Text(errorText!, textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.orangeAccent)),
                  ],
                  const SizedBox(height: 18),
                  ElevatedButton(
                    onPressed: loading ? null : linkProfile,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: green,
                      foregroundColor: navy,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    child: loading
                        ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('AGENT နှင့် ချိတ်ဆက်မည်'),
                  ),
                  TextButton(
                    onPressed: loading ? null : widget.onLogout,
                    child: const Text('LOG OUT'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class RoleMismatchPage extends StatelessWidget {
  final User user;
  final VoidCallback onRetry;

  const RoleMismatchPage({
    super.key,
    required this.user,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final agentDoc = FirebaseFirestore.instance
        .collection('agents')
        .doc(user.uid)
        .get();

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.no_accounts_outlined,
                    color: Colors.orangeAccent, size: 42),
                const SizedBox(height: 16),
                const Text(
                  'ဒီ App အတွက် ခွင့်ပြုထားသော Account မဟုတ်ပါ။',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: pale, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 18),
                Text('App Role: $appRole',
                    style: const TextStyle(color: Colors.white70)),
                const SizedBox(height: 8),
                SelectableText('Login UID: ${user.uid}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70)),
                const SizedBox(height: 16),
                if (appRole == 'agent')
                  FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                    future: agentDoc,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return const CircularProgressIndicator();
                      }
                      if (snapshot.hasError) {
                        return Text(
                          'Agent Document ဖတ်မရပါ: ${snapshot.error}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.orangeAccent),
                        );
                      }
                      final exists = snapshot.data?.exists ?? false;
                      final data = snapshot.data?.data();
                      final active = data?['active'];
                      return Column(
                        children: [
                          Text('agents/${user.uid} ရှိ/မရှိ: ${exists ? "ရှိသည်" : "မရှိပါ"}',
                              style: const TextStyle(color: Colors.white70)),
                          const SizedBox(height: 6),
                          Text('active: ${active ?? "မတွေ့ပါ"} (${active.runtimeType})',
                              style: const TextStyle(color: Colors.white70)),
                          const SizedBox(height: 6),
                          Text('Document UID Field: ${data?['uid'] ?? "မတွေ့ပါ"}',
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white70)),
                        ],
                      );
                    },
                  ),
                const SizedBox(height: 22),
                ElevatedButton(
                  onPressed: onRetry,
                  child: const Text('ပြန်စစ်မည်'),
                ),
                TextButton(
                  onPressed: () => FirebaseAuth.instance.signOut(),
                  child: const Text('LOG OUT'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// USER LOGIN / REGISTER
class UserLoginPage extends StatefulWidget {
  const UserLoginPage({super.key});

  @override
  State<UserLoginPage> createState() => _UserLoginPageState();
}

class _UserLoginPageState extends State<UserLoginPage> {
  final phone = TextEditingController();
  final password = TextEditingController();
  final displayName = TextEditingController();
  final agentCode = TextEditingController();

  bool registerMode = false;
  bool loading = false;
  bool hidePassword = true;

  @override
  void dispose() {
    phone.dispose();
    password.dispose();
    displayName.dispose();
    agentCode.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    final entered = phone.text.trim();
    final pass = password.text;

    if (entered.isEmpty) {
      showMessage(
        context,
        registerMode
            ? 'ဖုန်းနံပါတ် ထည့်ပါ။'
            : 'ဖုန်းနံပါတ် သို့မဟုတ် Owner Email ထည့်ပါ။',
      );
      return;
    }

    if (pass.length < 6) {
      showMessage(context, 'Password အနည်းဆုံး ၆ လုံး ထည့်ပါ။');
      return;
    }

    final name = displayName.text.trim();
    final code = agentCode.text.trim();
    if (registerMode && name.isEmpty) {
      showMessage(context, 'အမည် ထည့်ပါ။');
      return;
    }
    if (registerMode && code.isNotEmpty &&
        (code.length != 6 || int.tryParse(code) == null)) {
      showMessage(context, 'Agent Code သည် ဂဏန်း ၆ လုံး ဖြစ်ရပါမည်။');
      return;
    }

    String loginEmail;

    if (registerMode) {
      final number = normalizePhone(entered);
      if (number.length < 7 || number.length > 15) {
        showMessage(context, 'မှန်ကန်တဲ့ ဖုန်းနံပါတ် ထည့်ပါ။');
        return;
      }
      loginEmail = phoneToEmail(number);
    } else {
      if (entered.contains('@')) {
        loginEmail = entered.toLowerCase();
      } else {
        final number = normalizePhone(entered);
        if (number.length < 7 || number.length > 15) {
          showMessage(
            context,
            'ဖုန်းနံပါတ် သို့မဟုတ် မှန်ကန်တဲ့ Email ထည့်ပါ။',
          );
          return;
        }
        loginEmail = phoneToEmail(number);
      }
    }

    setState(() => loading = true);

    try {
      if (registerMode) {
        final credential =
            await FirebaseAuth.instance.createUserWithEmailAndPassword(
          email: loginEmail,
          password: pass,
        );
        final uid = credential.user!.uid;
        String? assignedAgentId;
        String? assignedAgentName;
        String? assignedAgentCode;
        double assignedMinLimit = 0;
        double assignedMaxLimit = 0;

        if (code.isNotEmpty) {
          final codeSnapshot = await FirebaseFirestore.instance
              .collection('agentCodes')
              .doc(code)
              .get();
          final codeData = codeSnapshot.data();
          if (!codeSnapshot.exists ||
              codeData == null ||
              codeData['active'] != true ||
              (codeData['uid']?.toString() ?? '').isEmpty) {
            await credential.user!.delete();
            throw StateError('Agent Code မမှန်ပါ သို့မဟုတ် အသုံးပြုခွင့်မရှိပါ။');
          }
          assignedAgentId = codeData['uid'].toString();
          assignedAgentName = codeData['name']?.toString() ?? '';
          assignedMinLimit = (codeData['minLimit'] as num?)?.toDouble() ?? 0;
          assignedMaxLimit = (codeData['maxLimit'] as num?)?.toDouble() ?? 0;
          assignedAgentCode = code;
        }

        try {
          final now = DateTime.now().toUtc().toIso8601String();
          await FirebaseFirestore.instance
              .collection('userProfiles')
              .doc(uid)
              .set({
            'uid': uid,
            'displayName': name,
            'phone': normalizePhone(entered),
            'role': 'user',
            'agentId': assignedAgentId,
            'agentName': assignedAgentName,
            'agentCode': assignedAgentCode,
            'minBetLimit': assignedMinLimit,
            'maxBetLimit': assignedMaxLimit,
            'isActive': true,
            'bettingEnabled': true,
            'is3DEnabled': true,
            'createdAt': now,
            'updatedAt': now,
          });
        } catch (_) {
          try {
            await credential.user!.delete();
          } catch (_) {}
          rethrow;
        }

        if (mounted) {
          showMessage(context, 'အကောင့်ဖွင့်ခြင်း အောင်မြင်ပါသည်။');
        }
      } else {
        await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: loginEmail,
          password: pass,
        );
      }
    } on FirebaseAuthException catch (e) {
      var message = e.message ?? e.code;

      if (e.code == 'email-already-in-use') {
        message = 'ဒီဖုန်းနံပါတ်ဖြင့် အကောင့်ရှိပြီးသားပါ။';
      } else if (e.code == 'user-not-found' ||
          e.code == 'wrong-password' ||
          e.code == 'invalid-credential') {
        message = 'Email / ဖုန်းနံပါတ် သို့မဟုတ် Password မှားနေပါတယ်။';
      } else if (e.code == 'weak-password') {
        message = 'Password ပိုမိုခိုင်မာအောင် ထည့်ပါ။';
      } else if (e.code == 'invalid-email') {
        message = 'Email ပုံစံ မှန်ကန်မှုမရှိပါ။';
      } else if (e.code == 'network-request-failed') {
        message = 'Internet Connection စစ်ဆေးပါ။';
      } else if (e.code == 'too-many-requests') {
        message = 'Login ကြိုးစားမှုများလွန်းနေပါသည်။ ခဏစောင့်ပါ။';
      }

      if (mounted) showMessage(context, message);
    } catch (e) {
      if (mounted) showMessage(context, 'လုပ်ဆောင်မရပါ: $e');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: Column(
              children: [
                const SizedBox(height: 25),
                const Text(
                  'Great✅',
                  style: TextStyle(
                    color: green,
                    fontSize: 42,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 5),
                const Text(
                  appRole == 'owner' ? 'GREAT OWNER' : appRole == 'agent' ? 'GREAT AGENT' : 'GREAT USER',
                  style: TextStyle(
                    color: pale,
                    fontSize: 21,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.5,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  appRole == 'owner' ? 'OWNER MANAGEMENT APP' : appRole == 'agent' ? 'AGENT MANAGEMENT APP' : 'USER SPORTSBOOK APP',
                  style: TextStyle(color: Colors.white54, fontSize: 11),
                ),
                const SizedBox(height: 35),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: panel,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: Colors.white10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        registerMode ? 'CREATE ACCOUNT' : (appRole == 'owner' ? 'OWNER LOGIN' : appRole == 'agent' ? 'AGENT LOGIN' : 'USER LOGIN'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: green,
                          fontWeight: FontWeight.bold,
                          fontSize: 20,
                        ),
                      ),
                      const SizedBox(height: 22),
                      if (registerMode) ...[
                        TextField(
                          controller: displayName,
                          decoration: const InputDecoration(
                            labelText: 'အမည်',
                            prefixIcon: Icon(Icons.badge_outlined),
                            filled: true,
                            fillColor: navy,
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],
                      TextField(
                        controller: phone,
                        keyboardType: appRole == 'owner' ? TextInputType.emailAddress : TextInputType.phone,
                        decoration: InputDecoration(
                          labelText: appRole == 'owner' ? 'Owner Email' : 'Phone Number',
                          prefixIcon: Icon(
                            registerMode ? Icons.phone : Icons.person,
                          ),
                          filled: true,
                          fillColor: navy,
                        ),
                      ),
                      if (registerMode) ...[
                        const SizedBox(height: 14),
                        TextField(
                          controller: agentCode,
                          keyboardType: TextInputType.number,
                          maxLength: 6,
                          decoration: const InputDecoration(
                            labelText: 'Agent Code (ရှိပါက ထည့်ပါ)',
                            prefixIcon: Icon(Icons.support_agent),
                            filled: true,
                            fillColor: navy,
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      TextField(
                        controller: password,
                        obscureText: hidePassword,
                        decoration: InputDecoration(
                          labelText: 'Password',
                          prefixIcon: const Icon(Icons.lock),
                          filled: true,
                          fillColor: navy,
                          suffixIcon: IconButton(
                            onPressed: () => setState(
                              () => hidePassword = !hidePassword,
                            ),
                            icon: Icon(
                              hidePassword
                                  ? Icons.visibility
                                  : Icons.visibility_off,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      ElevatedButton(
                        onPressed: loading ? null : submit,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: green,
                          foregroundColor: navy,
                          minimumSize: const Size(double.infinity, 50),
                        ),
                        child: Text(
                          loading
                              ? 'PLEASE WAIT...'
                              : registerMode ? 'REGISTER' : 'LOGIN',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (appRole == 'user') OutlinedButton(
                        onPressed: loading
                            ? null
                            : () {
                                setState(() {
                                  registerMode = !registerMode;
                                  phone.clear();
                                  password.clear();
                                  displayName.clear();
                                  agentCode.clear();
                                });
                              },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: green,
                          side: const BorderSide(color: green),
                          minimumSize: const Size(double.infinity, 48),
                        ),
                        child: Text(
                          registerMode
                              ? 'BACK TO LOGIN'
                              : 'CREATE NEW ACCOUNT / REGISTER',
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Demo points only • No cash value',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white38,
                          fontSize: 10,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// MAIN SHELL
class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int current = 0;
  bool initializing = true;

  @override
  void initState() {
    super.initState();
    _initializeAccount();
  }

  Future<void> _initializeAccount() async {
    try {
      await AppStore.instance.loadPrivateAgents();
      await AppStore.instance.loadPointsAccount();
    } catch (e) {
      debugPrint('Account initialization: $e');
    } finally {
      if (mounted) setState(() => initializing = false);
    }
  }

  final pages = const [
    HomePage(),
    FootballPage(),
    BetSlipPage(),
    AccountPage(),
  ];

  @override
  Widget build(BuildContext context) {
    if (initializing) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator(color: green)),
      );
    }
    return Scaffold(
      body: SafeArea(child: pages[current]),
      bottomNavigationBar: NavigationBar(
        backgroundColor: panel,
        indicatorColor: green.withOpacity(.2),
        selectedIndex: current,
        onDestinationSelected: (i) => setState(() => current = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Icon(Icons.sports_soccer_outlined),
            selectedIcon: Icon(Icons.sports_soccer),
            label: 'Football',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long),
            label: 'Bet Slip',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
            label: 'Account',
          ),
        ],
      ),
    );
  }
}

Widget pageTitle(String title, {Widget? trailing}) => Padding(
  padding: const EdgeInsets.fromLTRB(16, 18, 16, 14),
  child: Row(
    children: [
      Expanded(
        child: Text(
          title,
          style: const TextStyle(
            fontSize: 21,
            fontWeight: FontWeight.bold,
            color: pale,
          ),
        ),
      ),
      if (trailing != null) trailing,
    ],
  ),
);

Widget balanceCard() => Container(
  width: double.infinity,
  padding: const EdgeInsets.all(18),
  decoration: BoxDecoration(
    gradient: const LinearGradient(
      colors: [Color(0xFF123C61), appAccent],
    ),
    borderRadius: BorderRadius.circular(16),
  ),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text(
        'YOUR DEMO POINTS',
        style: TextStyle(color: Colors.white70, fontSize: 12),
      ),
      const SizedBox(height: 8),
      AnimatedBuilder(
        animation: AppStore.instance,
        builder: (context, _) => Text(
          '${AppStore.instance.balance.toStringAsFixed(0)} PTS',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 28,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      const SizedBox(height: 5),
      const Text(
        'Demo points only • No cash value',
        style: TextStyle(color: Colors.white70, fontSize: 11),
      ),
    ],
  ),
);

Widget sectionTitle(String title) => Padding(
  padding: const EdgeInsets.fromLTRB(16, 22, 16, 12),
  child: Text(
    title,
    style: const TextStyle(
      color: pale,
      fontSize: 17,
      fontWeight: FontWeight.bold,
    ),
  ),
);

void showMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message)),
  );
}

// HOME
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.only(bottom: 20),
      children: [
        pageTitle('Great✅ SPORTSBOOK'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: balanceCard(),
        ),
        sectionTitle('Announcement'),
        AnimatedBuilder(
          animation: AppStore.instance,
          builder: (context, _) {
            final items = AppStore.instance.announcements;
            if (items.isEmpty) {
              return Container(
                margin: const EdgeInsets.symmetric(horizontal: 16),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: panel,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text(
                  'Welcome to Great SPORTSBOOK Demo.',
                  style: TextStyle(color: pale),
                ),
              );
            }

            return Column(
              children: items.map((item) => Container(
                width: double.infinity,
                margin: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: panel,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if ((item['imageUrl']?.toString() ?? '').startsWith('https://') ||
                        (item['imageUrl']?.toString() ?? '').startsWith('http://')) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.network(
                          item['imageUrl'].toString(),
                          width: double.infinity,
                          height: 150,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    Text(
                      item['title']?.toString() ?? '',
                      style: const TextStyle(
                        color: green,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      item['message']?.toString() ?? '',
                      style: const TextStyle(color: pale),
                    ),
                  ],
                ),
              )).toList(),
            );
          },
        ),
        sectionTitle('Quick Access'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: GridView.count(
            crossAxisCount: 3,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.1,
            children: [
              _shortcut(context, 'Parley', Icons.link, 'Parley'),
              _shortcut(context, 'Single', Icons.sports_soccer, 'Single'),
              _shortcut(context, '3D Demo', Icons.confirmation_number, '3D Demo'),
              _shortcut(context, 'Result', Icons.emoji_events, 'Result'),
              _shortcut(context, 'Myanmar Style', Icons.chat, 'Myanmar Style'),
              _shortcut(context, 'My Bet Slip', Icons.receipt_long, 'Bet Slip'),
              _shortcut(context, 'Recharge', Icons.add_circle, 'Recharge'),
              _shortcut(context, 'Withdraw', Icons.remove_circle, 'Withdraw'),
              if (appRole == 'agent') _shortcut(context, 'My Users', Icons.people_alt, 'My Users'),
              if (appRole == 'user') _shortcut(context, 'My Agent', Icons.support_agent, 'My Agent'),
            ],
          ),
        ),
      ],
    );
  }

  Widget _shortcut(
    BuildContext context,
    String title,
    IconData icon,
    String action,
  ) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () {
        if (action == 'Single' || action == 'Parley') {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => FixturePage(mode: action),
            ),
          );
        } else if (action == 'Bet Slip') {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => const BetHistoryPage(),
            ),
          );
        } else if (action == 'My Agent') {
          Navigator.push(context, MaterialPageRoute(builder: (_) => const MyAgentPage()));
        } else if (action == 'My Users') {
          Navigator.push(context, MaterialPageRoute(builder: (_) => const UserManagementPage()));
        } else if (action == '3D Demo') {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const ThreeDDemoPage()),
          );
        } else {
          showMessage(
            context,
            action == 'Recharge' || action == 'Withdraw'
                ? '$action သည် Demo Points အတွက်သာ ဖြစ်ပါတယ်။'
                : '$action ကို နောက်အဆင့်တွင် ထည့်သွင်းပါမည်။',
          );
        }
      },
      child: Container(
        decoration: BoxDecoration(
          color: panel,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: green, size: 27),
            const SizedBox(height: 9),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: pale,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class MyAgentPage extends StatefulWidget {
  const MyAgentPage({super.key});

  @override
  State<MyAgentPage> createState() => _MyAgentPageState();
}

class _MyAgentPageState extends State<MyAgentPage> {
  final codeController = TextEditingController();
  bool loading = true;
  bool saving = false;
  Map<String, dynamic>? profile;

  @override
  void initState() {
    super.initState();
    loadProfile();
  }

  @override
  void dispose() {
    codeController.dispose();
    super.dispose();
  }

  Future<void> loadProfile() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      if (mounted) setState(() => loading = false);
      return;
    }
    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('userProfiles')
          .doc(user.uid)
          .get();
      profile = snapshot.data();
      final linkedCode = profile?['agentCode']?.toString() ?? '';
      if (linkedCode.isNotEmpty) {
        final codeSnapshot = await FirebaseFirestore.instance.collection('agentCodes').doc(linkedCode).get();
        final agentData = codeSnapshot.data();
        profile = {...?profile, 'agentName': agentData?['name']?.toString() ?? profile?['agentName'] ?? '', 'agentPhone': agentData?['phone']?.toString() ?? ''};
      }
      codeController.text = linkedCode;
    } catch (e) {
      if (mounted) showMessage(context, 'Agent အချက်အလက် ဖတ်မရပါ: $e');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> saveAgentCode() async {
    final user = FirebaseAuth.instance.currentUser;
    final code = codeController.text.trim();
    if (user == null) return;
    if (code.isNotEmpty && (code.length != 6 || int.tryParse(code) == null)) {
      showMessage(context, 'Agent Code သည် ဂဏန်း ၆ လုံး ဖြစ်ရပါမည်။');
      return;
    }

    setState(() => saving = true);
    try {
      String? agentId;
      String? agentName;
      String? agentCode;
      double minBetLimit = 0;
      double maxBetLimit = 0;
      if (code.isNotEmpty) {
        final snapshot = await FirebaseFirestore.instance
            .collection('agentCodes')
            .doc(code)
            .get();
        final data = snapshot.data();
        if (!snapshot.exists ||
            data == null ||
            data['active'] != true ||
            (data['uid']?.toString() ?? '').isEmpty) {
          throw StateError('Agent Code မမှန်ပါ သို့မဟုတ် အသုံးပြုခွင့်မရှိပါ။');
        }
        agentId = data['uid'].toString();
        agentName = data['name']?.toString() ?? '';
        minBetLimit = (data['minLimit'] as num?)?.toDouble() ?? 0;
        maxBetLimit = (data['maxLimit'] as num?)?.toDouble() ?? 0;
        agentCode = code;
      }

      await FirebaseFirestore.instance
          .collection('userProfiles')
          .doc(user.uid)
          .update({
        'agentId': agentId,
        'agentName': agentName,
        'agentCode': agentCode,
        'minBetLimit': minBetLimit,
        'maxBetLimit': maxBetLimit,
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
      });
      await loadProfile();
      if (mounted) {
        showMessage(
          context,
          code.isEmpty
              ? 'Agent ချိတ်ဆက်မှု ဖြုတ်ပြီးပါပြီ။'
              : 'Agent Code ချိတ်ဆက်ပြီးပါပြီ။',
        );
      }
    } catch (e) {
      if (mounted) showMessage(context, 'သိမ်းမရပါ: $e');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final linked = (profile?['agentId']?.toString() ?? '').isNotEmpty;
    return Scaffold(
      appBar: AppBar(title: const Text('My Agent')),
      body: loading
          ? const Center(child: CircularProgressIndicator(color: green))
          : profile == null
              ? const Center(
                  child: Text(
                    'User Profile မရှိသေးပါ။ အကောင့်အသစ်ဖွင့်ပြီး ပြန်ဝင်ပါ။',
                    style: TextStyle(color: pale),
                    textAlign: TextAlign.center,
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Card(
                      color: panel,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'CURRENT AGENT',
                              style: TextStyle(
                                color: green,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(linked ? 'Agent Code: ' + (profile?['agentCode']?.toString() ?? '') : 'Agent မချိတ်ဆက်ရသေးပါ။', style: const TextStyle(color: pale)),
                            if (linked) ...[
                              const SizedBox(height: 6),
                              Text('Agent Name: ' + (profile?['agentName']?.toString() ?? 'မရှိသေးပါ'), style: const TextStyle(color: pale)),
                              const SizedBox(height: 4),
                              Text('Phone Number: ' + (profile?['agentPhone']?.toString() ?? 'မရှိသေးပါ'), style: const TextStyle(color: pale)),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: codeController,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      decoration: const InputDecoration(
                        labelText: 'Agent Code (၆ လုံး)',
                        prefixIcon: Icon(Icons.support_agent),
                        filled: true,
                        fillColor: panel,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ElevatedButton(
                      onPressed: saving ? null : saveAgentCode,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: green,
                        foregroundColor: navy,
                        minimumSize: const Size(double.infinity, 48),
                      ),
                      child: Text(
                        saving ? 'PLEASE WAIT...' : 'SAVE AGENT CODE',
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Agent ပြောင်းလဲပါက ယခင် Bet History မှတ်တမ်းများကို မပြောင်းလဲပါ။ နောက်ထပ် Bet များတွင် Agent အသစ်ကို အသုံးပြုမည်ဖြစ်သည်။',
                      style: TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                  ],
                ),
    );
  }
}

// FOOTBALL PAGE
class FootballPage extends StatelessWidget {
  const FootballPage({super.key});

  @override
  Widget build(BuildContext context) =>
      const FixturePage(mode: 'Football');
}

// FIXTURE PAGE
class FixturePage extends StatefulWidget {
  final String mode;
  const FixturePage({super.key, required this.mode});

  @override
  State<FixturePage> createState() => _FixturePageState();
}

class _FixturePageState extends State<FixturePage> {
  String selectedLeague = 'All';

  @override
  void initState() {
    super.initState();
    if (widget.mode == 'Single' || widget.mode == 'Parley') {
      AppStore.instance.setSlipType(widget.mode);
    }
  }

  Future<void> showLeagueFilter() async {
    final store = AppStore.instance;
    final result = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: panel,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'FILTER LEAGUE',
                style: TextStyle(
                  color: green,
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                ),
              ),
            ),
            ListTile(
              title: const Text('All Leagues'),
              onTap: () => Navigator.pop(context, 'All'),
            ),
            ...store.leagueNames.map((name) => ListTile(
              title: Text(name),
              onTap: () => Navigator.pop(context, name),
            )),
          ],
        ),
      ),
    );

    if (result != null && mounted) {
      setState(() => selectedLeague = result);
    }
  }

  Future<void> singleBet(Map<String, dynamic> pick) async {
    final amount = TextEditingController();
    final store = AppStore.instance;

    final stake = await showDialog<double>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: panel,
        title: const Text('SINGLE BET', style: TextStyle(color: green)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              pick['team'].toString(),
              style: const TextStyle(
                color: pale,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              'ကြေး: ${pick['odds']} • ${pick['type']}',
              style: const TextStyle(color: green),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'ENTER BET AMT',
                filled: true,
                fillColor: navy,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: green,
              foregroundColor: navy,
            ),
            onPressed: () => Navigator.pop(
              d,
              double.tryParse(amount.text.trim()),
            ),
            child: const Text('CONFIRM'),
          ),
        ],
      ),
    );

    amount.dispose();
    if (stake == null || !mounted) return;

    if (stake <= 0) {
      showMessage(context, 'မှန်ကန်တဲ့ BET AMT ထည့်ပါ။');
      return;
    }
    if (stake > store.balance) {
      showMessage(context, 'Demo Points မလုံလောက်ပါ။');
      return;
    }

    store.changeAmount(pick['matchId'].toString(), stake);
    final ok = await store.confirmBet(
      stake,
      singleMatchId: pick['matchId'].toString(),
    );

    if (mounted) {
      showMessage(
        context,
        ok ? 'Single Bet အတည်ပြုပြီးပါပြီ။' : (store.lastBetError ?? 'Bet သိမ်းမရပါ။'),
      );
    }
  }

  Future<void> parleyConfirm() async {
    final store = AppStore.instance;

    if (store.slip.length < 3 || store.slip.length > 6) {
      showMessage(context, 'Parley အတွက် ပွဲ ၃ ပွဲမှ ၆ ပွဲအထိ ရွေးပါ။');
      return;
    }

    final amount = TextEditingController();
    final stake = await showDialog<double>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: panel,
        title: const Text(
          'PARLEY BET CONFIRM',
          style: TextStyle(color: green),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ...store.slip.map((p) => ListTile(
              dense: true,
              title: Text(
                p['team'].toString(),
                style: const TextStyle(color: pale),
              ),
              subtitle: Text(
                '${p['match']} • ${p['odds']}',
                style: const TextStyle(color: green, fontSize: 11),
              ),
            )),
            TextField(
              controller: amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'BET AMT',
                filled: true,
                fillColor: navy,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: green,
              foregroundColor: navy,
            ),
            onPressed: () => Navigator.pop(
              d,
              double.tryParse(amount.text.trim()),
            ),
            child: const Text('CONFIRM'),
          ),
        ],
      ),
    );

    amount.dispose();
    if (stake == null || !mounted) return;

    if (stake <= 0) {
      showMessage(context, 'BET AMT ထည့်ပေးပါ။');
      return;
    }
    if (stake > store.balance) {
      showMessage(context, 'Demo Points မလုံလောက်ပါ။');
      return;
    }

    final ok = await store.confirmBet(stake);
    if (mounted) {
      showMessage(
        context,
        ok ? 'Parley Bet အတည်ပြုပြီးပါပြီ။' : (store.lastBetError ?? 'Bet သိမ်းမရပါ။'),
      );
    }
  }

  void onPick(Map<String, String> p) {
    final store = AppStore.instance;
    if (store.isOwner) {
      showMessage(context, 'Owner အကောင့်တွင် Betting လုပ်ခွင့်မရှိပါ။');
      return;
    }
    final matchId = p['matchId'] ?? '';
    final old = store.pickFor(matchId);

    if (widget.mode == 'Parley' &&
        old == null &&
        store.slip.length >= 6) {
      showMessage(context, 'Parley မှာ ၆ ပွဲအထိသာ ရွေးနိုင်ပါတယ်။');
      return;
    }

    store.setSlipType(
      widget.mode == 'Football' ? store.slipType : widget.mode,
    );

    store.addPick(
      matchId: matchId,
      match: p['match'] ?? '',
      team: p['team'] ?? '',
      odds: p['odds'] ?? '',
      type: p['type'] ?? '',
    );

    if (widget.mode == 'Single' &&
        store.pickFor(matchId) != null) {
      singleBet(store.pickFor(matchId)!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = AppStore.instance;

    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        final visible = store.matches.where((m) {
          return selectedLeague == 'All' ||
              m['league'] == selectedLeague;
        }).toList();

        final leagues = <String, List<Map<String, dynamic>>>{};
        for (final m in visible) {
          final name = m['league'].toString();
          leagues.putIfAbsent(name, () => []);
          leagues[name]!.add(m);
        }

        for (final list in leagues.values) {
          list.sort((a, b) =>
              timeValue(a['time'].toString())
                  .compareTo(timeValue(b['time'].toString())));
        }

        final names = leagues.keys.toList();
        names.sort((a, b) {
          final atop = store.isTopFive(a);
          final btop = store.isTopFive(b);
          if (atop != btop) return atop ? -1 : 1;
          if (atop && btop) {
            return store.rankOf(a).compareTo(store.rankOf(b));
          }
          if (store.sortByTime) {
            final at = timeValue(leagues[a]!.first['time'].toString());
            final bt = timeValue(leagues[b]!.first['time'].toString());
            return at.compareTo(bt);
          }
          return store.rankOf(a).compareTo(store.rankOf(b));
        });

        return Scaffold(
          body: ListView(
            padding: const EdgeInsets.only(bottom: 100),
            children: [
              pageTitle(
                widget.mode == 'Football' ? 'Football' : widget.mode,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Filter League',
                      onPressed: showLeagueFilter,
                      icon: Icon(
                        Icons.filter_list,
                        color: selectedLeague == 'All'
                            ? green
                            : Colors.orangeAccent,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Fixture Sorting',
                      onPressed: () {
                        store.sortByTime = !store.sortByTime;
                        store.notifyListeners();
                      },
                      icon: Icon(
                        Icons.swap_vert,
                        color: store.sortByTime
                            ? Colors.orangeAccent
                            : green,
                      ),
                    ),
                  ],
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  "Today's Fixtures",
                  style: TextStyle(
                    color: green,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              if (visible.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(30),
                  child: Text(
                    'ဒီ League မှာ ပွဲစဉ်မရှိသေးပါ။',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white60),
                  ),
                ),
              ...names.map((name) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.fromLTRB(12, 12, 12, 5),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: panel,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      name,
                      style: const TextStyle(
                        color: green,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  ...leagues[name]!.map((m) => MatchCard(
                    match: m,
                    onPick: onPick,
                  )),
                ],
              )),
            ],
          ),
          bottomNavigationBar: widget.mode == 'Parley'
              ? Container(
                  color: panel,
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Total Matches: ${store.slip.length}',
                          style: const TextStyle(
                            color: pale,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: green,
                          foregroundColor: navy,
                        ),
                        onPressed: parleyConfirm,
                        child: const Text('CONFIRM'),
                      ),
                    ],
                  ),
                )
              : null,
        );
      },
    );
  }
}

// MATCH CARD
class MatchCard extends StatelessWidget {
  final Map<String, dynamic> match;
  final void Function(Map<String, String>) onPick;

  const MatchCard({
    super.key,
    required this.match,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final store = AppStore.instance;
    final id = match['id'].toString();
    final home = match['home'].toString();
    final away = match['away'].toString();
    final giving = match['handicapTeam'].toString();
    final handicap = match['handicap'].toString();
    final total = match['overUnder'].toString();
    final selected = store.pickFor(id);

    void choose(String team, String odds, String type) {
      onPick({
        'matchId': id,
        'match': '$home vs $away',
        'team': team,
        'odds': odds,
        'type': type,
      });
    }

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12),
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: const BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Colors.white30, width: .7),
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  match['time'].toString(),
                  style: const TextStyle(
                    color: Colors.white60,
                    fontSize: 11,
                  ),
                ),
              ),
              Text(
                match['league'].toString(),
                style: const TextStyle(
                  color: Colors.white60,
                  fontSize: 11,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _teamButton(
                  home,
                  giving == home,
                  selected?['team'] == home,
                  () => choose(
                    home,
                    handicap,
                    giving == home ? 'အပေါ်ကြေး' : 'အောက်ကြေး',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                handicap,
                style: const TextStyle(
                  color: green,
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _teamButton(
                  away,
                  giving == away,
                  selected?['team'] == away,
                  () => choose(
                    away,
                    handicap,
                    giving == away ? 'အပေါ်ကြေး' : 'အောက်ကြေး',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _marketButton(
                  'Over',
                  total,
                  selected?['team'] == 'Over',
                  () => choose('Over', total, 'Over'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _marketButton(
                  'Under',
                  total,
                  selected?['team'] == 'Under',
                  () => choose('Under', total, 'Under'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _teamButton(
    String name,
    bool giving,
    bool active,
    VoidCallback tap,
  ) => InkWell(
    onTap: tap,
    child: Container(
      height: 46,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: active ? green : navy,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: active ? green : Colors.white10,
        ),
        boxShadow: active
            ? [
                BoxShadow(
                  color: green.withOpacity(.55),
                  blurRadius: 12,
                  spreadRadius: 1,
                ),
              ]
            : [],
      ),
      child: Text(
        name,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: active
              ? navy
              : (giving ? Colors.redAccent : pale),
          fontWeight: FontWeight.bold,
          fontSize: 13,
        ),
      ),
    ),
  );

  Widget _marketButton(
    String name,
    String odds,
    bool active,
    VoidCallback tap,
  ) => InkWell(
    onTap: tap,
    child: Container(
      height: 46,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: active ? green : navy,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: active ? green : Colors.white12,
        ),
        boxShadow: active
            ? [
                BoxShadow(
                  color: green.withOpacity(.55),
                  blurRadius: 12,
                  spreadRadius: 1,
                ),
              ]
            : [],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            name,
            style: TextStyle(
              color: active ? navy : pale,
              fontSize: 12,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            odds,
            style: TextStyle(
              color: active ? navy : green,
              fontSize: 12,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    ),
  );
}

// BET SLIP
class BetSlipPage extends StatelessWidget {
  const BetSlipPage({super.key});

  @override
  Widget build(BuildContext context) => const BetHistoryPage();
}

// MY PROFILE
class MyProfilePage extends StatelessWidget {
  const MyProfilePage({super.key});

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return Scaffold(
        backgroundColor: panel,
        appBar: AppBar(title: const Text('My Profile')),
        body: const Center(child: Text('အကောင့်ဝင်ထားခြင်း မရှိပါ။')),
      );
    }

    return Scaffold(
      backgroundColor: panel,
      appBar: AppBar(
        title: const Text('My Profile'),
        backgroundColor: panel,
      ),
      body: FutureBuilder<List<DocumentSnapshot<Map<String, dynamic>>>>(
        future: Future.wait([
          FirebaseFirestore.instance.collection('userProfiles').doc(user.uid).get(),
          FirebaseFirestore.instance.collection('pointsAccounts').doc(user.uid).get(),
        ]),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('Profile အချက်အလက် ဖတ်မရပါ။ Internet / Firestore Rules ကို စစ်ဆေးပါ။',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: pale)),
              ),
            );
          }
          final profile = snapshot.data?[0].data() ?? <String, dynamic>{};
          final points = snapshot.data?[1].data() ?? <String, dynamic>{};
          final role = (profile['role'] ?? points['role'] ??
              (AppStore.instance.isOwner ? 'owner' : 'user'))
              .toString().toLowerCase();
          final roleLabel = role == 'owner' ? 'Owner'
              : role == 'agent' ? 'Agent' : 'User';
          final name = profile['displayName']?.toString() ??
              profile['name']?.toString() ?? user.displayName ?? 'မသတ်မှတ်ရသေးပါ';
          final rows = <MapEntry<String, String>>[
            MapEntry('အမည်', name),
            MapEntry('Account အမျိုးအစား', roleLabel),
            MapEntry('Email', user.email ?? 'မရှိပါ'),
            MapEntry('ဖုန်းနံပါတ်', profile['phone']?.toString() ?? 'မရှိပါ'),
            if ((profile['agentCode']?.toString() ?? '').isNotEmpty)
              MapEntry('Agent Code', profile['agentCode'].toString()),
            if ((profile['agentName']?.toString() ?? '').isNotEmpty)
              MapEntry('ချိတ်ဆက်ထားသော Agent', profile['agentName'].toString()),
            MapEntry('Account UID', user.uid),
          ];
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: panel,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: green.withOpacity(.35)),
                ),
                child: Column(
                  children: [
                    CircleAvatar(
                      radius: 30,
                      backgroundColor: green.withOpacity(.15),
                      child: const Icon(Icons.person, color: green, size: 32),
                    ),
                    const SizedBox(height: 10),
                    Text(name, style: const TextStyle(
                      color: pale, fontSize: 18, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 5),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                      decoration: BoxDecoration(
                        color: green.withOpacity(.14),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(roleLabel, style: const TextStyle(
                        color: green, fontWeight: FontWeight.bold)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              ...rows.map((entry) => Card(
                color: panel,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(entry.key, style: const TextStyle(
                        color: Colors.white54, fontSize: 12)),
                      const SizedBox(height: 5),
                      SelectableText(entry.value, style: const TextStyle(color: pale)),
                    ],
                  ),
                ),
              )),
            ],
          );
        },
      ),
    );
  }
}

// ACCOUNT
class AccountPage extends StatelessWidget {
  const AccountPage({super.key});

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;

    return ListView(
      children: [
        pageTitle('Account'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: balanceCard(),
        ),
        const SizedBox(height: 15),
        _accountItem(
          Icons.person,
          'My Profile',
          user?.email ?? 'User',
          () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const MyProfilePage(),
              ),
            );
          },
        ),
        _accountItem(
          Icons.history,
          'My Bet History',
          'View prediction history',
          () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const BetHistoryPage(),
              ),
            );
          },
        ),
        _accountItem(
          Icons.account_balance_wallet,
          'Points History',
          'Demo points transactions',
          () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const PointsHistoryPage(),
              ),
            );
          },
        ),
        if (appRole == 'user') _accountItem(
          Icons.support_agent,
          'My Agent',
          'View assigned Agent',
          () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const MyAgentPage(),
              ),
            );
          },
        ),
        if (appRole == 'agent') AnimatedBuilder(
          animation: AppStore.instance,
          builder: (context, _) {
            if (AppStore.instance.currentAgent == null) return const SizedBox.shrink();
            return _accountItem(
              Icons.account_balance_wallet,
              'Distribute Demo Points',
              'Transfer Points to your assigned Users',
              () => Navigator.push(context, MaterialPageRoute(
                builder: (_) => const PointsManagementPage(),
              )),
            );
          },
        ),
        if (appRole == 'agent') AnimatedBuilder(
          animation: AppStore.instance,
          builder: (context, _) {
            if (AppStore.instance.currentAgent == null) {
              return const SizedBox.shrink();
            }
            return _accountItem(
              Icons.groups_outlined,
              'My Users',
              'Manage users and their betting limits',
              () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const UserManagementPage(),
                  ),
                );
              },
            );
          },
        ),
        _accountItem(
          Icons.language,
          'Language',
          AppStore.instance.english ? 'English' : 'မြန်မာ',
          () => AppStore.instance.toggleLanguage(),
        ),
        if (appRole == 'owner') _accountItem(
          Icons.admin_panel_settings,
          'Owner Management',
          'Owner သီးသန့် စီမံခန့်ခွဲမှုများ',
          () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const AdminPage(),
              ),
            );
          },
        ),
        if (user != null)
          _accountItem(
            Icons.logout,
            'Logout',
            user.email ?? '',
            () async {
              await FirebaseAuth.instance.signOut();
            },
          ),
        const Padding(
          padding: EdgeInsets.all(20),
          child: Text(
            'Great SPORTSBOOK • Demo Version\nPoints have no cash value.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white38,
              fontSize: 11,
            ),
          ),
        ),
      ],
    );
  }

  Widget _accountItem(
    IconData icon,
    String title,
    String subtitle,
    VoidCallback tap,
  ) => ListTile(
    leading: Icon(icon, color: green),
    title: Text(title, style: const TextStyle(color: pale)),
    subtitle: Text(
      subtitle,
      style: const TextStyle(
        color: Colors.white54,
        fontSize: 12,
      ),
    ),
    trailing: const Icon(
      Icons.chevron_right,
      color: Colors.white38,
    ),
    onTap: tap,
  );
}

// USER MANAGEMENT / AGENT-ASSIGNED USER BET LIMITS
class UserManagementPage extends StatefulWidget {
  const UserManagementPage({super.key});

  @override
  State<UserManagementPage> createState() => _UserManagementPageState();
}

class _UserManagementPageState extends State<UserManagementPage> {
  bool saving = false;

  @override
  void initState() {
    super.initState();
    AppStore.instance.addListener(refreshFromStore);
  }

  void refreshFromStore() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    AppStore.instance.removeListener(refreshFromStore);
    super.dispose();
  }

  Future<void> createUser(Map<String, dynamic> agent) async {
    final agentUid = agent['uid']?.toString() ?? '';
    final agentCode = agent['agentCode']?.toString() ?? '';
    if (agentUid.isEmpty || agentCode.length != 6 || agent['active'] != true) {
      showMessage(context, 'Active Agent Code မရှိပါ။');
      return;
    }

    final name = TextEditingController();
    final phone = TextEditingController();
    final password = TextEditingController();
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: panel,
        title: const Text('CREATE USER', style: TextStyle(color: green)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                decoration: const InputDecoration(
                  labelText: 'User Name',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Phone Number',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: password,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Password (အနည်းဆုံး ၆ လုံး)',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Agent Code: $agentCode',
                style: const TextStyle(color: green, fontWeight: FontWeight.bold),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: green,
              foregroundColor: navy,
            ),
            child: const Text('CREATE USER'),
          ),
        ],
      ),
    );

    if (result != true) {
      name.dispose();
      phone.dispose();
      password.dispose();
      return;
    }

    final displayName = name.text.trim();
    final number = normalizePhone(phone.text);
    final pass = password.text;
    name.dispose();
    phone.dispose();
    password.dispose();

    if (displayName.isEmpty) {
      showMessage(context, 'User အမည် ထည့်ပါ။');
      return;
    }
    if (number.length < 7 || number.length > 15) {
      showMessage(context, 'မှန်ကန်တဲ့ ဖုန်းနံပါတ် ထည့်ပါ။');
      return;
    }
    if (pass.length < 6) {
      showMessage(context, 'Password အနည်းဆုံး ၆ လုံး ထည့်ပါ။');
      return;
    }

    FirebaseApp? secondaryApp;
    FirebaseAuth? secondaryAuth;
    UserCredential? credential;
    bool profileCreated = false;
    setState(() => saving = true);

    try {
      try {
        secondaryApp = Firebase.app('userCreator');
      } catch (_) {
        secondaryApp = await Firebase.initializeApp(
          name: 'userCreator',
          options: Firebase.app().options,
        );
      }
      secondaryAuth = FirebaseAuth.instanceFor(app: secondaryApp);
      credential = await secondaryAuth.createUserWithEmailAndPassword(
        email: phoneToEmail(number),
        password: pass,
      );

      final userUid = credential.user!.uid;
      final userDb = FirebaseFirestore.instanceFor(app: secondaryApp!);
      final codeSnapshot = await userDb
          .collection('agentCodes')
          .doc(agentCode)
          .get();
      final codeData = codeSnapshot.data();
      if (!codeSnapshot.exists ||
          codeData == null ||
          codeData['uid'] != agentUid ||
          codeData['active'] != true) {
        throw StateError('Agent Code သည် မမှန်ပါ သို့မဟုတ် Active မဟုတ်ပါ။');
      }

      final minLimit = (codeData['minLimit'] as num?)?.toDouble() ?? 0;
      final maxLimit = (codeData['maxLimit'] as num?)?.toDouble() ?? 0;
      if (maxLimit <= 0 || minLimit > maxLimit) {
        throw StateError('Owner သတ်မှတ်ထားသော Agent Limit မမှန်ပါ။');
      }

      final now = DateTime.now().toUtc().toIso8601String();
      await userDb.collection('userProfiles').doc(userUid).set({
        'uid': userUid,
        'displayName': displayName,
        'phone': number,
        'role': 'user',
        'agentId': agentUid,
        'agentName': codeData['name']?.toString() ?? '',
        'agentCode': agentCode,
        'minBetLimit': minLimit,
        'maxBetLimit': maxLimit,
        'isActive': true,
        'is3DEnabled': true,
        'createdAt': now,
        'updatedAt': now,
      });
      profileCreated = true;

      if (mounted) showMessage(context, 'User အကောင့် ဖန်တီးပြီးပါပြီ။');
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        final message = e.code == 'email-already-in-use'
            ? 'ဒီဖုန်းနံပါတ်ဖြင့် User အကောင့် ရှိပြီးသားပါ။'
            : 'User ဖန်တီးမရပါ: ${e.message ?? e.code}';
        showMessage(context, message);
      }
    } catch (e) {
      if (!profileCreated && credential?.user != null) {
        try {
          await credential!.user!.delete();
        } catch (_) {}
      }
      if (mounted) showMessage(context, 'User ဖန်တီးမရပါ: $e');
    } finally {
      try {
        await secondaryAuth?.signOut();
      } catch (_) {}
      try {
        await secondaryApp?.delete();
      } catch (_) {}
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> editUserLimits(
    Map<String, dynamic> user,
    Map<String, dynamic> agent,
  ) async {
    final minController = TextEditingController(
      text: (user['minBetLimit'] ?? agent['minLimit'] ?? 0).toString(),
    );
    final maxController = TextEditingController(
      text: (user['maxBetLimit'] ?? agent['maxLimit'] ?? 0).toString(),
    );
    final agentMin = (agent['minLimit'] as num?)?.toDouble() ?? 0;
    final agentMax = (agent['maxLimit'] as num?)?.toDouble() ?? 0;

    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: panel,
        title: const Text(
          'USER BET LIMIT',
          style: TextStyle(color: green),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                user['displayName']?.toString() ?? 'User',
                style: const TextStyle(
                  color: pale,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Agent ခွင့်ပြုထားသော Range: $agentMin - $agentMax',
                style: const TextStyle(color: Colors.white60, fontSize: 12),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: minController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'User Minimum Bet',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: maxController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'User Maximum Bet',
                  filled: true,
                  fillColor: navy,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: green,
              foregroundColor: navy,
            ),
            child: const Text('SAVE LIMIT'),
          ),
        ],
      ),
    );

    if (result == true) {
      final minimum = double.tryParse(minController.text.trim());
      final maximum = double.tryParse(maxController.text.trim());
      if (minimum == null ||
          maximum == null ||
          minimum < agentMin ||
          maximum > agentMax ||
          minimum > maximum ||
          maximum <= 0) {
        showMessage(
          context,
          'User Limit သည် Agent ခွင့်ပြုထားသော $agentMin မှ $agentMax အတွင်း ဖြစ်ရပါမည်။',
        );
      } else {
        setState(() => saving = true);
        try {
          await FirebaseFirestore.instance
              .collection('userProfiles')
              .doc(user['uid'].toString())
              .update({
            'minBetLimit': minimum,
            'maxBetLimit': maximum,
            'updatedAt': DateTime.now().toUtc().toIso8601String(),
          });
          if (mounted) {
            showMessage(context, 'User Bet Limit သိမ်းပြီးပါပြီ။');
          }
        } catch (e) {
          if (mounted) showMessage(context, 'Limit သိမ်းမရပါ: $e');
        } finally {
          if (mounted) setState(() => saving = false);
        }
      }
    }

    minController.dispose();
    maxController.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final store = AppStore.instance;
    final owner = store.isOwner;
    final agent = store.currentAgent;

    if (user == null || (!owner && agent == null)) {
      return Scaffold(
        appBar: AppBar(title: Text(owner ? 'User Management' : 'My Users')),
        body: const Center(
          child: Text(
            'Active Agent သာ User Management ကို အသုံးပြုနိုင်ပါသည်။',
            style: TextStyle(color: pale),
          ),
        ),
      );
    }

    final query = owner
        ? FirebaseFirestore.instance.collection('userProfiles')
        : FirebaseFirestore.instance
            .collection('userProfiles')
            .where('agentId', isEqualTo: user.uid);

    return Scaffold(
      appBar: AppBar(title: const Text('User Management')),
      floatingActionButton: !owner && agent != null
          ? FloatingActionButton.extended(
              onPressed: saving ? null : () => createUser(agent!),
              backgroundColor: green,
              foregroundColor: navy,
              icon: const Icon(Icons.person_add_alt_1),
              label: const Text('CREATE USER'),
            )
          : null,
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: query.snapshots(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  'User စာရင်း ဖတ်မရပါ။ Firestore Rules ကို စစ်ဆေးပါ။\n${snapshot.error}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.orangeAccent),
                ),
              ),
            );
          }
          if (!snapshot.hasData) {
            return const Center(
              child: CircularProgressIndicator(color: green),
            );
          }

          final docs = snapshot.data!.docs.where((doc) {
            final data = doc.data();
            return data['role'] == 'user' &&
                (owner || data['agentId'] == user.uid);
          }).toList();

          if (docs.isEmpty) {
            return const Center(
              child: Text(
                'သက်ဆိုင်ရာ User မရှိသေးပါ။ User များကို Agent Code ဖြင့် ချိတ်ဆက်နိုင်ပါသည်။',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white60),
              ),
            );
          }

          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              if (!owner && agent != null)
                Card(
                  color: panel,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      'သင့် Agent Limit: ${agent['minLimit'] ?? 0} - ${agent['maxLimit'] ?? 0}',
                      style: const TextStyle(
                        color: green,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              Card(
                color: panel,
                child: ListTile(
                  title: const Text(
                    'TOTAL USERS',
                    style: TextStyle(color: Colors.white60, fontSize: 11),
                  ),
                  subtitle: Text(
                    '${docs.length}',
                    style: const TextStyle(
                      color: green,
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
              ...docs.map((doc) {
                final data = doc.data();
                final minimum = data['minBetLimit'] ?? 0;
                final maximum = data['maxBetLimit'] ?? 0;
                final active = data['isActive'] != false;
                return Card(
                  color: panel,
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: navy,
                      child: const Icon(Icons.person, color: green),
                    ),
                    title: Text(
                      data['displayName']?.toString() ?? 'User',
                      style: const TextStyle(color: pale),
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: Text(
                        '${data['phone'] ?? ''}\nBet Limit: $minimum - $maximum\n${active ? 'ACTIVE' : 'INACTIVE'}\nBetting: ${data['bettingEnabled'] == false ? 'OFF' : 'ON'}',
                        style: const TextStyle(
                          color: Colors.white60,
                          height: 1.5,
                        ),
                      ),
                    ),
                    isThreeLine: true,
                    trailing: !owner ? Row(mainAxisSize: MainAxisSize.min, children: [Switch(value: data['bettingEnabled'] != false, activeColor: green, onChanged: saving ? null : (enabled) async { try { await FirebaseFirestore.instance.collection('userProfiles').doc(doc.id).update({'bettingEnabled': enabled, 'updatedAt': DateTime.now().toUtc().toIso8601String()}); } catch (e) { if (context.mounted) showMessage(context, 'Betting ခွင့်ပြင်မရပါ: $e'); } }), IconButton(onPressed: saving ? null : () => editUserLimits(data, agent!), icon: const Icon(Icons.tune, color: green), tooltip: 'Set User Limits')]) : const Icon(Icons.visibility_outlined, color: green),
                    onTap: !owner && !saving
                        ? () => editUserLimits(data, agent!)
                        : null,
                  ),
                );
              }),
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  'Agent သည် Owner သတ်မှတ်ထားသော Min/Max Range အတွင်း၌သာ User Limit သတ်မှတ်နိုင်ပါသည်။',
                  style: TextStyle(
                    color: Colors.white54,
                    fontSize: 11,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// DEMO POINTS MANAGEMENT — Owner mints to Agents; Agents distribute to assigned Users.
class PointsManagementPage extends StatefulWidget {
  const PointsManagementPage({super.key});
  @override
  State<PointsManagementPage> createState() => _PointsManagementPageState();
}

class _PointsManagementPageState extends State<PointsManagementPage> {
  final amountController = TextEditingController();
  String? selectedUid;
  bool saving = false;
  bool deduct = false;

  @override
  void dispose() {
    amountController.dispose();
    super.dispose();
  }

  Future<void> transfer(Map<String, dynamic> recipient, bool owner) async {
    if (saving) return;
    final user = FirebaseAuth.instance.currentUser;
    final amount = int.tryParse(amountController.text.trim());
    final targetUid = recipient['uid']?.toString() ?? '';
    if (user == null || targetUid.isEmpty || amount == null || amount <= 0) {
      showMessage(context, 'လက်ခံသူနဲ့ မှန်ကန်တဲ့ Points ပမာဏ ထည့်ပါ။');
      return;
    }
    if (owner && recipient['active'] == false) {
      showMessage(context, 'Inactive Agent ကို Points စီမံမပေးနိုင်ပါ။');
      return;
    }
    if (!owner && recipient['agentId']?.toString() != user.uid) {
      showMessage(context, 'ကိုယ့်အောက်က User ကိုသာ Points စီမံနိုင်ပါသည်။');
      return;
    }

    setState(() => saving = true);
    try {
      final db = FirebaseFirestore.instance;
      final targetRef = db.collection('pointsAccounts').doc(targetUid);
      final actorRef = db.collection('pointsAccounts').doc(user.uid);
      final txRef = db.collection('pointsTransactions').doc();
      await db.runTransaction((transaction) async {
        final targetSnapshot = await transaction.get(targetRef);
        final targetData = targetSnapshot.data() ?? <String, dynamic>{};
        final targetBefore = (targetData['balance'] as num?)?.toInt() ?? 0;

        if (owner) {
          if (!AppStore.instance.isOwner) {
            throw StateError('Owner သာ Agent Points ကို စီမံနိုင်ပါသည်။');
          }
          if (deduct && !targetSnapshot.exists) {
            throw StateError('Agent Points Account မရှိသေးပါ။');
          }
          if (targetSnapshot.exists && targetData['role'] != 'agent') {
            throw StateError('လက်ခံသူ Account သည် Agent မဟုတ်ပါ။');
          }
          if (deduct && targetBefore < amount) {
            throw StateError('Agent Points မလုံလောက်ပါ။');
          }
          final targetAfter = deduct ? targetBefore - amount : targetBefore + amount;
          if (targetSnapshot.exists) {
            transaction.update(targetRef, {
              'balance': targetAfter,
              'updatedAt': FieldValue.serverTimestamp(),
              'lastTransactionId': txRef.id,
            });
          } else {
            transaction.set(targetRef, {
              'uid': targetUid,
              'role': 'agent',
              'balance': targetAfter,
              'updatedAt': FieldValue.serverTimestamp(),
              'lastTransactionId': txRef.id,
            });
          }
          transaction.set(txRef, {
            'type': deduct ? 'ownerDebit' : 'ownerCredit',
            'actorUid': user.uid,
            'senderUid': user.uid,
            'senderName': 'Owner',
            'receiverUid': targetUid,
            'receiverName': recipient['name']?.toString() ?? 'Agent',
            'userId': targetUid,
            'agentId': targetUid,
            'amount': amount,
            'senderBefore': 0,
            'senderAfter': 0,
            'receiverBefore': targetBefore,
            'receiverAfter': targetAfter,
            'balanceBefore': targetBefore,
            'balanceAfter': targetAfter,
            'createdAt': FieldValue.serverTimestamp(),
          });
          return;
        }

        final actorSnapshot = await transaction.get(actorRef);
        final targetProfileSnapshot = targetSnapshot.exists
            ? null
            : await transaction.get(
                db.collection('userProfiles').doc(targetUid),
              );
        if (!actorSnapshot.exists || (deduct && !targetSnapshot.exists)) {
          throw StateError('Agent သို့မဟုတ် User Points Account မရှိသေးပါ။');
        }
        final actorData = actorSnapshot.data()!;
        final targetProfile = targetProfileSnapshot?.data();
        final validExistingUserAccount = targetSnapshot.exists &&
            targetData['role'] == 'user' &&
            targetData['agentId']?.toString() == user.uid;
        final validNewUserAccount = !targetSnapshot.exists &&
            targetProfileSnapshot?.exists == true &&
            targetProfile?['role'] == 'user' &&
            targetProfile?['isActive'] == true &&
            targetProfile?['agentId']?.toString() == user.uid;
        if (actorData['role'] != 'agent' ||
            (!validExistingUserAccount && !validNewUserAccount)) {
          throw StateError('ကိုယ့် Agent အောက်ရှိ User Account မဟုတ်ပါ။');
        }
        final agentBefore = (actorData['balance'] as num?)?.toInt() ?? 0;
        if (deduct) {
          if (targetBefore < amount) {
            throw StateError('User Points မလုံလောက်ပါ။');
          }
          final userAfter = targetBefore - amount;
          final agentAfter = agentBefore + amount;
          transaction.update(targetRef, {
            'balance': userAfter,
            'updatedAt': FieldValue.serverTimestamp(),
            'lastTransactionId': txRef.id,
          });
          transaction.update(actorRef, {
            'balance': agentAfter,
            'updatedAt': FieldValue.serverTimestamp(),
            'lastTransactionId': txRef.id,
          });
          transaction.set(txRef, {
            'type': 'agentDebit',
            'actorUid': user.uid,
            'senderUid': targetUid,
            'senderName': recipient['displayName']?.toString() ?? 'User',
            'receiverUid': user.uid,
            'receiverName': AppStore.instance.currentAgent?['name']?.toString() ?? 'Agent',
            'userId': targetUid,
            'agentId': user.uid,
            'amount': amount,
            'senderBefore': targetBefore,
            'senderAfter': userAfter,
            'receiverBefore': agentBefore,
            'receiverAfter': agentAfter,
            'balanceBefore': targetBefore,
            'balanceAfter': userAfter,
            'createdAt': FieldValue.serverTimestamp(),
          });
        } else {
          if (agentBefore < amount) {
            throw StateError('Agent Points မလုံလောက်ပါ။');
          }
          final agentAfter = agentBefore - amount;
          final userAfter = targetBefore + amount;
          transaction.update(actorRef, {
            'balance': agentAfter,
            'updatedAt': FieldValue.serverTimestamp(),
            'lastTransactionId': txRef.id,
          });
          if (targetSnapshot.exists) {
            transaction.update(targetRef, {'balance': userAfter, 'updatedAt': FieldValue.serverTimestamp(), 'lastTransactionId': txRef.id});
          } else {
            transaction.set(targetRef, {'uid': targetUid, 'role': 'user', 'agentId': user.uid, 'balance': userAfter, 'updatedAt': FieldValue.serverTimestamp(), 'lastTransactionId': txRef.id});
          }
          transaction.set(txRef, {
            'type': 'transfer',
            'actorUid': user.uid,
            'senderUid': user.uid,
            'senderName': AppStore.instance.currentAgent?['name']?.toString() ?? 'Agent',
            'receiverUid': targetUid,
            'receiverName': recipient['displayName']?.toString() ?? 'User',
            'userId': targetUid,
            'agentId': user.uid,
            'amount': amount,
            'senderBefore': agentBefore,
            'senderAfter': agentAfter,
            'receiverBefore': targetBefore,
            'receiverAfter': userAfter,
            'balanceBefore': targetBefore,
            'balanceAfter': userAfter,
            'createdAt': FieldValue.serverTimestamp(),
          });
        }
      });
      amountController.clear();
      if (!owner) {
        try {
          await AppStore.instance.loadPointsAccount();
        } catch (refreshError) {
          debugPrint('Points balance refresh: $refreshError');
        }
      }
      if (mounted) {
        showMessage(context, deduct
            ? 'Demo Points နုတ်ယူပြီးပါပြီ။'
            : 'Demo Points လွှဲပြောင်းပြီးပါပြီ။');
      }
    } catch (e) {
      if (mounted) showMessage(context, 'Points စီမံမရပါ: ' + e.toString());
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget actionSelector() => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    activeColor: green,
    title: const Text('Points နုတ်ယူမည်', style: TextStyle(color: pale)),
    subtitle: const Text('ပိတ်ထားလျှင် Points ဖြည့်/လွှဲမည်', style: TextStyle(color: Colors.white54, fontSize: 11)),
    value: deduct,
    onChanged: saving ? null : (value) => setState(() => deduct = value),
  );

  Widget amountField() => TextField(
    controller: amountController,
    keyboardType: TextInputType.number,
    decoration: const InputDecoration(labelText: 'Demo Points ပမာဏ', hintText: 'ဥပမာ - 10000', filled: true, fillColor: panel),
  );

  Widget ownerPicker() => AnimatedBuilder(
    animation: AppStore.instance,
    builder: (context, _) {
      final agents = AppStore.instance.agents.where((a) => a['active'] != false).toList();
      if (agents.isEmpty) return const Text('Active Agent မရှိသေးပါ။', style: TextStyle(color: pale));
      final value = agents.any((a) => a['uid']?.toString() == selectedUid) ? selectedUid : agents.first['uid']?.toString();
      final selected = agents.firstWhere((a) => a['uid']?.toString() == value);
      return Column(children: [
        DropdownButtonFormField<String>(
          value: value, decoration: const InputDecoration(labelText: 'Points ဖြည့်မည့် Agent'),
          items: agents.map((a) => DropdownMenuItem(value: a['uid']?.toString(), child: Text(a['name']?.toString() ?? 'Agent'))).toList(),
          onChanged: saving ? null : (v) => setState(() => selectedUid = v),
        ),
        const SizedBox(height: 14), actionSelector(),
        const SizedBox(height: 14), amountField(), const SizedBox(height: 14),
        SizedBox(width: double.infinity, child: ElevatedButton.icon(
          onPressed: saving ? null : () => transfer(selected, true),
          icon: Icon(deduct ? Icons.remove_circle_outline : Icons.add_circle_outline),
          label: Text(saving ? 'PLEASE WAIT...' : (deduct ? 'DEDUCT AGENT POINTS' : 'CREATE & CREDIT POINTS')),
        )),
      ]);
    },
  );

  Widget agentPicker() {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return const SizedBox.shrink();
    final query = FirebaseFirestore.instance.collection('userProfiles').where('agentId', isEqualTo: user.uid);
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: query.snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) return Text('User စာရင်းဖတ်မရပါ: ' + snapshot.error.toString(), style: const TextStyle(color: Colors.orangeAccent));
        if (!snapshot.hasData) return const Center(child: CircularProgressIndicator(color: green));
        final users = snapshot.data!.docs.map((d) => d.data()).where((u) => u['isActive'] != false).toList();
        if (users.isEmpty) return const Text('ကိုယ့်အောက်မှာ Active User မရှိသေးပါ။', style: TextStyle(color: pale));
        final value = users.any((u) => u['uid']?.toString() == selectedUid) ? selectedUid : users.first['uid']?.toString();
        final selected = users.firstWhere((u) => u['uid']?.toString() == value);
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: FirebaseFirestore.instance.collection('pointsAccounts').doc(user.uid).snapshots(),
            builder: (context, account) {
              final balance = (account.data?.data()?['balance'] as num?)?.toInt() ?? 0;
              return Card(color: panel, child: ListTile(
                title: const Text('YOUR AVAILABLE POINTS', style: TextStyle(color: Colors.white60, fontSize: 11)),
                subtitle: Text(balance.toString() + ' PTS', style: const TextStyle(color: green, fontSize: 22, fontWeight: FontWeight.bold)),
              ));
            },
          ),
          DropdownButtonFormField<String>(
            value: value, decoration: const InputDecoration(labelText: 'Points ဖြည့်မည့် User'),
            items: users.map((u) => DropdownMenuItem(value: u['uid']?.toString(), child: Text(u['displayName']?.toString() ?? 'User'))).toList(),
            onChanged: saving ? null : (v) => setState(() => selectedUid = v),
          ),
          const SizedBox(height: 14), actionSelector(),
          const SizedBox(height: 14), amountField(), const SizedBox(height: 14),
          SizedBox(width: double.infinity, child: ElevatedButton.icon(
            onPressed: saving ? null : () => transfer(selected, false),
            icon: Icon(deduct ? Icons.remove_circle_outline : Icons.send),
            label: Text(saving ? 'PLEASE WAIT...' : (deduct ? 'DEDUCT USER POINTS' : 'TRANSFER POINTS')),
          )),
        ]);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final owner = AppStore.instance.isOwner;
    if (!owner && AppStore.instance.currentAgent == null) {
      return const Scaffold(body: Center(child: Text('Active Agent သာ Points လွှဲနိုင်ပါသည်။')));
    }
    return Scaffold(
      appBar: AppBar(title: Text(owner ? 'DEMO POINTS MANAGEMENT' : 'DISTRIBUTE POINTS')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(owner
          ? 'Owner သည် Points ကို အကန့်အသတ်မရှိ ဖန်တီးပြီး Agent များကိုသာ ဖြည့်ပေးနိုင်သည်။'
          : 'ကိုယ့် Agent လက်ကျန်ထဲမှ ကိုယ့်အောက်ရှိ User များကိုသာ လွှဲပေးနိုင်သည်။',
          style: const TextStyle(color: pale, height: 1.5)),
        const SizedBox(height: 18),
        if (owner) ownerPicker() else agentPicker(),
        const SizedBox(height: 18),
        const Text('Demo Points သီးသန့်ဖြစ်ပြီး ငွေသားတန်ဖိုး မရှိပါ။', style: TextStyle(color: Colors.white54, fontSize: 11)),
      ]),
    );
  }
}

// POINTS HISTORY
class PointsHistoryPage extends StatefulWidget {
  const PointsHistoryPage({super.key});

  @override
  State<PointsHistoryPage> createState() => _PointsHistoryPageState();
}

class _PointsHistoryPageState extends State<PointsHistoryPage> {
  String period = 'Today';
  double? firestoreClosingBalance;
  bool viewingAgentHistory = false;
  late Future<List<Map<String, dynamic>>> transactionsFuture;

  @override
  void initState() {
    super.initState();
    transactionsFuture = loadTransactions();
  }

  Future<List<Map<String, dynamic>>> loadTransactions() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return [];

    final db = FirebaseFirestore.instance;
    if (!AppStore.instance.isOwner) {
      final accountSnapshot = await db.collection('pointsAccounts').doc(user.uid).get();
      final account = accountSnapshot.data() ?? <String, dynamic>{};
      viewingAgentHistory = AppStore.instance.currentAgent != null ||
          account['role'] == 'agent';
      firestoreClosingBalance = accountSnapshot.exists
          ? ((account['balance'] as num?)?.toDouble() ?? 0).roundToDouble()
          : null;
    } else {
      viewingAgentHistory = false;
      firestoreClosingBalance = null;
    }
    final collected = <String, Map<String, dynamic>>{};

    if (AppStore.instance.isOwner) {
      final snapshot = await db.collection('pointsTransactions').get();
      for (final doc in snapshot.docs) {
        collected[doc.id] = {...doc.data(), '_documentId': doc.id};
      }
    } else {
      final own = await db.collection('pointsTransactions')
          .where('userId', isEqualTo: user.uid).get();
      for (final doc in own.docs) {
        collected[doc.id] = {...doc.data(), '_documentId': doc.id};
      }

      if (viewingAgentHistory) {
        final forAgent = await db.collection('pointsTransactions')
            .where('agentId', isEqualTo: user.uid).get();
        for (final doc in forAgent.docs) {
          collected[doc.id] = {...doc.data(), '_documentId': doc.id};
        }
      }
    }

    final result = collected.values.toList();
    result.sort((a, b) => transactionDate(b).compareTo(transactionDate(a)));
    return result;
  }

  DateTime transactionDate(Map<String, dynamic> item) {
    final value = item['createdAt'];
    if (value is Timestamp) return value.toDate();
    return DateTime.tryParse(value?.toString() ?? '') ?? DateTime(2000);
  }

  bool matchesPeriod(Map<String, dynamic> item) {
    final date = transactionDate(item);
    final now = DateTime.now();
    if (period == 'Today') {
      return date.year == now.year &&
          date.month == now.month &&
          date.day == now.day;
    }
    if (period == 'Monthly') {
      return date.year == now.year && date.month == now.month;
    }
    return true;
  }

  int signedAmount(Map<String, dynamic> item) {
    final type = item['type']?.toString() ?? '';
    final amount = (item['amount'] as num?)?.toInt() ?? 0;
    final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    final outgoing = (type == 'transfer' || type == 'agentDebit')
        ? item['senderUid']?.toString() == uid
        : isOutgoing(type);
    return outgoing ? -amount : amount;
  }

  int totalFor(List<Map<String, dynamic>> items, bool Function(String) test) {
    return items.fold<int>(0, (sum, item) {
      final type = item['type']?.toString() ?? '';
      return test(type) ? sum + ((item['amount'] as num?)?.toInt() ?? 0) : sum;
    });
  }

  Widget _summaryTile(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(color: Colors.white60, fontSize: 11)),
          const SizedBox(height: 5),
          Text(value, style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 15)),
        ],
      ),
    );
  }

  String transactionLabel(String type) {
    switch (type) {
      case 'credit': return 'Points Credit';
      case 'debit': return 'Points Debit';
      case 'transferIn': return 'Transfer In';
      case 'transferOut': return 'Transfer Out';
      case 'transfer': return 'Points Transfer';
      case 'ownerCredit': return 'Owner Points Credit';
      case 'ownerDebit': return 'Owner Points Deduction';
      case 'agentDebit': return 'Agent User Points Deduction';
      case 'bet': return 'Bet Points';
      case '3dBet': return '3D Bet Points';
      case '3dPayout': return '3D Win Points';
      case 'win': return 'Win Points';
      case 'loss': return 'Loss Points';
      case 'refund': return 'Refund';
      default: return type.isEmpty ? 'Transaction' : type;
    }
  }

  bool isOutgoing(String type) =>
      type == 'debit' || type == 'transferOut' || type == 'ownerDebit' || type == 'agentDebit' || type == 'bet' || type == '3dBet' || type == 'loss';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Points History'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: () => setState(() {
              transactionsFuture = loadTransactions();
            }),
            icon: const Icon(Icons.refresh, color: green),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'Today', label: Text('Today')),
                ButtonSegment(value: 'Monthly', label: Text('Monthly')),
                ButtonSegment(value: 'All', label: Text('All')),
              ],
              selected: {period},
              onSelectionChanged: (value) =>
                  setState(() => period = value.first),
              style: SegmentedButton.styleFrom(
                selectedBackgroundColor: green,
                selectedForegroundColor: navy,
              ),
            ),
          ),
          Expanded(
            child: FutureBuilder<List<Map<String, dynamic>>>(
              future: transactionsFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(
                    child: CircularProgressIndicator(color: green),
                  );
                }
                if (snapshot.hasError) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        'Points History ဖတ်မရပါ။ Firestore Rules နှင့် အင်တာနက်ကို စစ်ဆေးပါ။\n${snapshot.error}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.orangeAccent),
                      ),
                    ),
                  );
                }

                final all = snapshot.data ?? [];
                final filtered = all.where(matchesPeriod).toList();
                final chronological = [...filtered]
                  ..sort((a, b) => transactionDate(a).compareTo(transactionDate(b)));
                final now = DateTime.now();
                final periodStart = period == 'Today'
                    ? DateTime(now.year, now.month, now.day)
                    : (period == 'Monthly'
                        ? DateTime(now.year, now.month, 1)
                        : null);
                int? openingBalance;
                int balanceAfterFor(Map<String, dynamic> item) {
                  final isSenderTransfer = (item['type'] == 'transfer' || item['type'] == 'agentDebit') &&
                      item['senderUid']?.toString() == FirebaseAuth.instance.currentUser?.uid;
                  final isAgentDebitReceiver = item['type'] == 'agentDebit' &&
                      item['receiverUid']?.toString() == FirebaseAuth.instance.currentUser?.uid;
                  return ((isSenderTransfer ? item['senderAfter'] :
                      (isAgentDebitReceiver ? item['receiverAfter'] : item['balanceAfter'])) as num?)?.toInt() ?? 0;
                }
                int balanceBeforeFor(Map<String, dynamic> item) {
                  final isSenderTransfer = (item['type'] == 'transfer' || item['type'] == 'agentDebit') &&
                      item['senderUid']?.toString() == FirebaseAuth.instance.currentUser?.uid;
                  final isAgentDebitReceiver = item['type'] == 'agentDebit' &&
                      item['receiverUid']?.toString() == FirebaseAuth.instance.currentUser?.uid;
                  return ((isSenderTransfer ? item['senderBefore'] :
                      (isAgentDebitReceiver ? item['receiverBefore'] : item['balanceBefore'])) as num?)?.toInt() ??
                      (balanceAfterFor(item) - signedAmount(item));
                }
                // Agent history also includes assigned Users' activity.
                // Calculate the opening balance from the Agent's own ledger only.
                final currentUid = FirebaseAuth.instance.currentUser?.uid ?? '';
                final accountLedger = viewingAgentHistory
                    ? all.where((item) =>
                        item['userId']?.toString() == currentUid ||
                        item['senderUid']?.toString() == currentUid ||
                        item['receiverUid']?.toString() == currentUid).toList()
                    : all;
                final periodAccountLedger = accountLedger
                    .where(matchesPeriod).toList()
                  ..sort((a, b) => transactionDate(a).compareTo(transactionDate(b)));
                if (!AppStore.instance.isOwner) {
                  if (periodStart != null) {
                    final prior = accountLedger.where((item) =>
                      transactionDate(item).isBefore(periodStart)).toList()
                      ..sort((a, b) => transactionDate(b).compareTo(transactionDate(a)));
                    if (prior.isNotEmpty) {
                      openingBalance = balanceAfterFor(prior.first);
                    } else if (periodAccountLedger.isNotEmpty) {
                      openingBalance = balanceBeforeFor(periodAccountLedger.first);
                    }
                  } else if (periodAccountLedger.isNotEmpty) {
                    openingBalance = balanceBeforeFor(periodAccountLedger.first);
                  }
                }
                // Agent summary tiles show only the Agent account's own ledger.
                // Assigned Users' bets/transfers remain visible in the activity list,
                // but must not inflate the Agent's personal totals.
                final summaryItems = viewingAgentHistory
                    ? periodAccountLedger
                    : filtered;
                final recharge = totalFor(summaryItems, (type) =>
                    type == 'credit' || type == 'transferIn' || type == 'refund' || type == 'win' || type == 'ownerCredit' || type == '3dPayout')
                    + summaryItems.where((item) =>
                        (item['type'] == 'transfer' && item['receiverUid']?.toString() == currentUid) ||
                        (item['type'] == 'agentDebit' && item['receiverUid']?.toString() == currentUid))
                        .fold<int>(0, (sum, item) => sum + ((item['amount'] as num?)?.toInt() ?? 0));
                final withdraw = totalFor(summaryItems, (type) =>
                    type == 'debit' || type == 'transferOut')
                    + summaryItems.where((item) =>
                        (item['type'] == 'transfer' && item['senderUid']?.toString() == currentUid) ||
                        (item['type'] == 'agentDebit' && item['senderUid']?.toString() == currentUid) ||
                        (item['type'] == 'ownerDebit' && item['receiverUid']?.toString() == currentUid))
                        .fold<int>(0, (sum, item) => sum + ((item['amount'] as num?)?.toInt() ?? 0));
                final betPoints = totalFor(summaryItems, (type) =>
                    type == 'bet' || type == '3dBet');
                final closingBalance = firestoreClosingBalance?.round();

                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(child: _summaryTile(
                                AppStore.instance.isOwner
                                    ? 'Owner ကိုယ်ပိုင်လက်ကျန်'
                                    : (period == 'Today' ? 'ယခင်လက်ကျန်*' :
                                        (period == 'Monthly' ? 'လအစ လက်ကျန်*' : 'အစလက်ကျန်*')),
                                openingBalance == null
                                    ? (AppStore.instance.isOwner ? 'မသက်ဆိုင်ပါ' : '—')
                                    : '$openingBalance Pts',
                                pale,
                              )),
                              const SizedBox(width: 8),
                              Expanded(child: _summaryTile(
                                'လက်ရှိလက်ကျန်',
                                closingBalance == null
                                    ? (AppStore.instance.isOwner ? 'Owner ကိုယ်ပိုင် Points Account မရှိပါ' : 'Points Account မရှိသေးပါ')
                                    : '$closingBalance Pts',
                                green,
                              )),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(child: _summaryTile('Recharge / ဝင်', '$recharge Pts', green)),
                              const SizedBox(width: 8),
                              Expanded(child: _summaryTile('Withdraw / ထုတ်', '$withdraw Pts', Colors.orangeAccent)),
                            ],
                          ),
                          const SizedBox(height: 8),
                          _summaryTile('Bet Points / လောင်းကြေး', '$betPoints Pts', pale),
                          if (openingBalance == null && !AppStore.instance.isOwner)
                            const Padding(
                              padding: EdgeInsets.only(top: 5),
                              child: Text('မှတ်တမ်းမရှိသေးသဖြင့် ကာလအစလက်ကျန်ကို မတွက်နိုင်ပါ။',
                                style: TextStyle(color: Colors.white54, fontSize: 10)),
                            )
                          else if (openingBalance != null)
                            const Padding(
                              padding: EdgeInsets.only(top: 5),
                              child: Text('* Transaction မှတ်တမ်းအပြည့်အစုံရှိမှသာ ကာလအစလက်ကျန် တိကျပါမည်။',
                                style: TextStyle(color: Colors.white54, fontSize: 10)),
                            ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: filtered.isEmpty
                          ? Center(
                              child: Text(
                                all.isEmpty
                                    ? 'Points Transaction မှတ်တမ်း မရှိသေးပါ။'
                                    : '$period အတွင်း မှတ်တမ်းမရှိပါ။',
                                style: const TextStyle(color: Colors.white60),
                              ),
                            )
                          : ListView.builder(
                        padding: const EdgeInsets.all(12),
                        itemCount: filtered.length,
                        itemBuilder: (context, index) {
                          final item = filtered[index];
                    final type = item['type']?.toString() ?? '';
                    final amount = (item['amount'] as num?)?.toInt() ?? 0;
                    final isSenderTransfer = (type == 'transfer' || type == 'agentDebit') &&
                        item['senderUid']?.toString() == currentUid;
                    final isAgentDebitReceiver = type == 'agentDebit' && item['receiverUid']?.toString() == currentUid;
                    final balanceAfter = ((isSenderTransfer ? item['senderAfter'] :
                        (isAgentDebitReceiver ? item['receiverAfter'] : item['balanceAfter'])) as num?)?.toInt() ?? 0;
                    final date = transactionDate(item);
                    final outgoing = (type == 'transfer' || type == 'agentDebit')
                        ? item['senderUid']?.toString() == currentUid
                        : isOutgoing(type);
                    final relatedName = item['relatedUserName']?.toString() ??
                        ((type == 'transfer' || type == 'agentDebit')
                            ? (isSenderTransfer
                                ? item['receiverName']?.toString()
                                : item['senderName']?.toString()) ?? ''
                            : ((type == 'ownerCredit' || type == 'ownerDebit')
                            ? (AppStore.instance.isOwner
                                ? (item['receiverName']?.toString() ?? '')
                                : 'Owner')
                            : ''));
                    final activityUserName = item['userName']?.toString().isNotEmpty == true
                        ? item['userName'].toString()
                        : (type == '3dPayout' ? '' : (item['senderName']?.toString() ?? ''));

                    return Card(
                      color: panel,
                      margin: const EdgeInsets.only(bottom: 9),
                      child: Padding(
                        padding: const EdgeInsets.all(13),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  outgoing
                                      ? Icons.south_west
                                      : Icons.north_east,
                                  color: outgoing
                                      ? Colors.orangeAccent
                                      : green,
                                  size: 19,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    transactionLabel(type),
                                    style: const TextStyle(
                                      color: pale,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                Text(
                                  '${outgoing ? '-' : '+'}$amount Pts',
                                  style: TextStyle(
                                    color: outgoing
                                        ? Colors.orangeAccent
                                        : green,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 7),
                            if ((item['description']?.toString() ?? '').isNotEmpty)
                              Text(
                                item['description'].toString(),
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                            if (relatedName.isNotEmpty)
                              Text(
                                'Related: $relatedName',
                                style: const TextStyle(
                                  color: Colors.white54,
                                  fontSize: 11,
                                ),
                              ),
                            if (viewingAgentHistory &&
                                item['userId']?.toString() != currentUid &&
                                type != 'transfer' &&
                                type != 'agentDebit' &&
                                activityUserName.isNotEmpty)
                              Text(
                                'User: $activityUserName',
                                style: const TextStyle(
                                  color: Colors.white54,
                                  fontSize: 11,
                                ),
                              ),
                            const SizedBox(height: 7),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  '${date.day}/${date.month}/${date.year}  '
                                  '${date.hour.toString().padLeft(2, '0')}:'
                                  '${date.minute.toString().padLeft(2, '0')}',
                                  style: const TextStyle(
                                    color: Colors.white54,
                                    fontSize: 10,
                                  ),
                                ),
                                Text(
                                  '${viewingAgentHistory && item['userId']?.toString() != currentUid && type != 'transfer' ? 'User Balance' : 'Balance'}: $balanceAfter Pts',
                                  style: const TextStyle(
                                    color: green,
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                          );
                        },
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// HISTORY
class BetHistoryPage extends StatefulWidget {
  const BetHistoryPage({super.key});

  @override
  State<BetHistoryPage> createState() => _BetHistoryPageState();
}

class _BetHistoryPageState extends State<BetHistoryPage> {
  late Future<List<Map<String, dynamic>>> historyFuture;

  @override
  void initState() {
    super.initState();
    historyFuture = loadHistory();
  }

  Future<List<Map<String, dynamic>>> loadHistory() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return [];
    final db = FirebaseFirestore.instance;
    Query<Map<String, dynamic>> query = db.collection('betRecords');
    final store = AppStore.instance;
    if (store.isOwner) {
      // Owner may review all users' records.
    } else if (store.currentAgent != null) {
      query = query.where('agentIdAtPlacement', isEqualTo: user.uid);
    } else {
      query = query.where('userId', isEqualTo: user.uid);
    }
    final snapshot = await query.get();
    final records = snapshot.docs.map((doc) {
      return <String, dynamic>{...doc.data(), 'id': doc.id};
    }).toList();
    DateTime dateOf(Map<String, dynamic> item) {
      final value = item['createdAt'];
      if (value is Timestamp) return value.toDate();
      if (value is DateTime) return value;
      return DateTime.tryParse(value?.toString() ?? '') ?? DateTime(2000);
    }
    records.sort((a, b) => dateOf(b).compareTo(dateOf(a)));
    return records;
  }

  DateTime dateOf(Map<String, dynamic> item) {
    final value = item['createdAt'];
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;
    return DateTime.tryParse(value?.toString() ?? '') ?? DateTime(2000);
  }

  @override
  Widget build(BuildContext context) {
    final store = AppStore.instance;
    return Scaffold(
      appBar: AppBar(
        title: const Text('My Bet History'),
        actions: [
          IconButton(
            onPressed: () => setState(() => historyFuture = loadHistory()),
            icon: const Icon(Icons.refresh, color: green),
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: historyFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator(color: green));
          }
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  'Bet History ဖတ်မရပါ။ Firestore Rules နှင့် Internet ကို စစ်ဆေးပါ။\n${snapshot.error}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.orangeAccent),
                ),
              ),
            );
          }
          final records = snapshot.data ?? [];
          if (records.isEmpty) {
            return const Center(
              child: Text('Bet History မရှိသေးပါ။',
                style: TextStyle(color: Colors.white60)),
            );
          }
          return ListView.builder(
            padding: const EdgeInsets.all(12),
            itemCount: records.length,
            itemBuilder: (context, index) {
              final r = records[index];
              final selections = (r['selections'] as List?) ?? [];
              final date = dateOf(r);
              return Card(
                color: panel,
                margin: const EdgeInsets.only(bottom: 12),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(r['betType']?.toString() ?? r['type']?.toString() ?? '',
                            style: const TextStyle(color: green,
                              fontWeight: FontWeight.bold, fontSize: 16)),
                          Text(r['status']?.toString() ?? 'pending',
                            style: const TextStyle(color: Colors.orangeAccent, fontSize: 10)),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        '${date.day}/${date.month}/${date.year} '
                        '${date.hour.toString().padLeft(2, '0')}:'
                        '${date.minute.toString().padLeft(2, '0')}',
                        style: const TextStyle(color: Colors.white54, fontSize: 11),
                      ),
                      if (store.isOwner || store.currentAgent != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            'User: ${r['userName']?.toString() ?? r['userId']?.toString() ?? '—'}',
                            style: const TextStyle(color: Colors.white54, fontSize: 11),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          'Agent: ${(r['agentNameAtPlacement']?.toString() ?? '').isNotEmpty ? r['agentNameAtPlacement'] : '—'}',
                          style: const TextStyle(color: Colors.white54, fontSize: 11),
                        ),
                      ),
                      const Divider(color: Colors.white24),
                      ...selections.map((selection) {
                        final item = Map<String, dynamic>.from(selection as Map);
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(item['match']?.toString() ?? '',
                                style: const TextStyle(color: Colors.white60, fontSize: 11)),
                              const SizedBox(height: 3),
                              Text(item['team']?.toString() ?? '',
                                style: const TextStyle(color: pale, fontWeight: FontWeight.bold)),
                              Text('ကြေး ${item['odds']} • ${item['type']}',
                                style: const TextStyle(color: green, fontSize: 11)),
                            ],
                          ),
                        );
                      }),
                      const Divider(color: Colors.white24),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('BET AMT', style: TextStyle(color: pale)),
                          Text('${((r['stake'] ?? 0) as num).toStringAsFixed(0)} PTS',
                            style: const TextStyle(color: green,
                              fontWeight: FontWeight.bold, fontSize: 16)),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

// ADMIN LOGIN
class AdminLoginPage extends StatefulWidget {
  const AdminLoginPage({super.key});

  @override
  State<AdminLoginPage> createState() => _AdminLoginPageState();
}

class _AdminLoginPageState extends State<AdminLoginPage> {
  final emailController = TextEditingController();
  final passwordController = TextEditingController();
  bool loading = false;

  @override
  void dispose() {
    emailController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  Future<void> login() async {
    setState(() => loading = true);
    try {
      final credential =
          await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: emailController.text.trim(),
        password: passwordController.text,
      );

      if (!mounted) return;

      if (credential.user?.uid != adminUid) {
        await FirebaseAuth.instance.signOut();
        throw Exception('Owner account မဟုတ်ပါ။');
      }

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const AdminPage()),
      );
    } catch (e) {
      if (mounted) showMessage(context, 'Login မအောင်မြင်ပါ: $e');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Owner Login')),
    body: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(
            Icons.admin_panel_settings,
            color: green,
            size: 65,
          ),
          const SizedBox(height: 20),
          TextField(
            controller: emailController,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(
              labelText: 'Email',
              filled: true,
              fillColor: panel,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: passwordController,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Password',
              filled: true,
              fillColor: panel,
            ),
          ),
          const SizedBox(height: 20),
          ElevatedButton(
            onPressed: loading ? null : login,
            style: ElevatedButton.styleFrom(
              backgroundColor: green,
              foregroundColor: navy,
              minimumSize: const Size(double.infinity, 48),
            ),
            child: Text(loading ? 'Please wait...' : 'LOGIN'),
          ),
        ],
      ),
    ),
  );
}

// ADMIN PAGE
class AdminPage extends StatefulWidget {
  const AdminPage({super.key});

  @override
  State<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> {
  final titleController = TextEditingController();
  final messageController = TextEditingController();
  final imageUrlController = TextEditingController();
  bool saving = false;

  @override
  void initState() {
    super.initState();
    loadAdminAgents();
  }

  Future<void> loadAdminAgents() async {
    final store = AppStore.instance;
    if (!store.isOwner) return;
    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('app_config')
          .doc('main')
          .get();
      final data = snapshot.data() ?? {};
      if (data['agents'] is List) {
        await store.migrateLegacyAgents(data['agents'] as List);
      }
      await store.loadPrivateAgents();
    } catch (e) {
      debugPrint('Admin Agent migration/load: $e');
      if (mounted) {
        showMessage(
          context,
          'Agent Data ဖတ်/ပြောင်းမရပါ။ Firestore Rules ကို အရင် Deploy လုပ်ထားကြောင်း စစ်ဆေးပါ။',
        );
      }
    }
  }

  Future<void> deleteAnnouncement() async {
    if (!AppStore.instance.isOwner) return;
    setState(() => saving = true);
    try {
      await FirebaseFirestore.instance.collection('app_config').doc('main').set(
        {'announcements': <Map<String, dynamic>>[]},
        SetOptions(merge: true),
      );
      if (mounted) showMessage(context, 'Announcement ဖျက်ပြီးပါပြီ။');
    } catch (e) {
      if (mounted) showMessage(context, 'ဖျက်မရပါ: $e');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  void loadAnnouncementForEdit() {
    final list = AppStore.instance.announcements;
    if (list.isEmpty) return;
    final item = list.first;
    titleController.text = item['title']?.toString() ?? '';
    messageController.text = item['message']?.toString() ?? '';
    imageUrlController.text = item['imageUrl']?.toString() ?? '';
  }

  // Announcement အသစ်သိမ်းတိုင်း အဟောင်းကို အစားထိုးမည်။
  Future<void> saveAnnouncement() async {
    final title = titleController.text.trim();
    final message = messageController.text.trim();
    final imageUrl = imageUrlController.text.trim();

    if (title.isEmpty || message.isEmpty) {
      showMessage(context, 'ခေါင်းစဉ်နဲ့ စာသား ဖြည့်ပါ။');
      return;
    }

    setState(() => saving = true);

    try {
      final ref = FirebaseFirestore.instance
          .collection('app_config')
          .doc('main');

      final announcement = {
        'title': title,
        'message': message,
        if (imageUrl.isNotEmpty) 'imageUrl': imageUrl,
        'createdAt': DateTime.now().toIso8601String(),
      };

      await ref.set(
        {
          'announcements': [announcement],
        },
        SetOptions(merge: true),
      );

      titleController.clear();
      messageController.clear();
      imageUrlController.clear();

      if (mounted) {
        showMessage(
          context,
          'Announcement အသစ် အစားထိုးသိမ်းပြီးပါပြီ။',
        );
      }
    } catch (e) {
      if (mounted) {
        showMessage(context, 'သိမ်းမရပါ: $e');
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  void dispose() {
    titleController.dispose();
    messageController.dispose();
    imageUrlController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Owner Dashboard'),
      actions: [
        IconButton(
          icon: const Icon(Icons.logout),
          onPressed: () async {
            await FirebaseAuth.instance.signOut();
            if (context.mounted) {
              Navigator.of(context).popUntil((route) => route.isFirst);
            }
          },
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Announcement Management',
          style: TextStyle(
            color: green,
            fontWeight: FontWeight.bold,
            fontSize: 18,
          ),
        ),
        const SizedBox(height: 15),
        TextField(
          controller: titleController,
          decoration: const InputDecoration(
            labelText: 'Announcement Title',
            filled: true,
            fillColor: panel,
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: messageController,
          maxLines: 4,
          decoration: const InputDecoration(
            labelText: 'Announcement Message',
            filled: true,
            fillColor: panel,
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: imageUrlController,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            labelText: 'Announcement Image URL (Optional)',
            hintText: 'https://...',
            filled: true,
            fillColor: panel,
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: saving ? null : loadAnnouncementForEdit,
                icon: const Icon(Icons.edit),
                label: const Text('LOAD CURRENT'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: saving ? null : deleteAnnouncement,
                icon: const Icon(Icons.delete_outline),
                label: const Text('DELETE'),
                style: OutlinedButton.styleFrom(foregroundColor: Colors.redAccent),
              ),
            ),
          ],
        ),
        const SizedBox(height: 25),
        const Divider(color: Colors.white24),
        const Text(
          'Owner Management',
          style: TextStyle(
            color: green,
            fontSize: 17,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 10),
        _adminTile(
          'Competition Management',
          Icons.emoji_events,
          () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const CompetitionManagementPage(),
              ),
            );
          },
        ),
        _adminTile(
          'Agent Management',
          Icons.support_agent,
          () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const AgentManagementPage(),
              ),
            );
          },
        ),
        _adminTile(
          'User Management',
          Icons.people_outline,
          () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const UserManagementPage(),
              ),
            );
          },
        ),
        _adminTile(
          '3D Draw Management',
          Icons.confirmation_number,
          () => Navigator.push(context, MaterialPageRoute(
            builder: (_) => const ThreeDDrawManagementPage(),
          )),
        ),
        _adminTile(
          'Activity History',
          Icons.history,
          () => Navigator.push(context, MaterialPageRoute(
            builder: (_) => const PointsHistoryPage(),
          )),
        ),
        _adminTile(
          'Demo Points Management',
          Icons.account_balance_wallet,
          () => Navigator.push(context, MaterialPageRoute(
            builder: (_) => const PointsManagementPage(),
          )),
        ),
      ],
    ),
  );

  Widget _adminTile(String title, IconData icon, VoidCallback tap) =>
      Card(
        color: panel,
        child: ListTile(
          leading: Icon(icon, color: green),
          title: Text(title, style: const TextStyle(color: pale)),
          trailing: const Icon(Icons.chevron_right, color: green),
          onTap: tap,
        ),
      );
}

// 3D DEMO — Firestore-backed demo stakes and Owner-published results.
class ThreeDDemoPage extends StatefulWidget {
  const ThreeDDemoPage({super.key});
  @override
  State<ThreeDDemoPage> createState() => _ThreeDDemoPageState();
}

class _ThreeDDemoPageState extends State<ThreeDDemoPage> {
  final numberController = TextEditingController();
  final amountController = TextEditingController();
  List<Map<String, dynamic>> bets = [];
  bool loading = true;
  bool saving = false;
  bool settling = false;
  bool checkingPendingDraws = false;
  bool viewingAllBets = false;
  bool viewingAgentBets = false;

  CollectionReference<Map<String, dynamic>> get betsRef =>
      FirebaseFirestore.instance.collection('threeDBets');

  @override
  void initState() {
    super.initState();
    loadBets();
  }

  Future<void> loadBets() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      if (mounted) setState(() => loading = false);
      return;
    }
    try {
      Query<Map<String, dynamic>> query = betsRef;
      viewingAllBets = AppStore.instance.isOwner;
      viewingAgentBets = false;
      if (viewingAllBets) {
        // Owner can review every 3D bet record.
      } else {
        // Read the account role as well as AppStore state because the Agent
        // list may still be loading when this page first opens.
        final accountSnapshot = await FirebaseFirestore.instance
            .collection('pointsAccounts').doc(user.uid).get();
        final isAgentAccount = AppStore.instance.currentAgent != null ||
            accountSnapshot.data()?['role'] == 'agent';
        if (isAgentAccount) {
          viewingAgentBets = true;
          query = query.where('agentIdAtPlacement', isEqualTo: user.uid);
        } else {
          query = query.where('userId', isEqualTo: user.uid);
        }
      }
      final snapshot = await query.get();
      bets = snapshot.docs.map((doc) => {
        ...doc.data(),
        'id': doc.id,
        'settled': doc.data()['settled'] == true,
      }).toList();
      bets.sort((a, b) {
        final left = a['createdAt'];
        final right = b['createdAt'];
        if (left is Timestamp && right is Timestamp) {
          return right.compareTo(left);
        }
        return 0;
      });
    } catch (e) {
      debugPrint('3D bets load: $e');
      if (mounted) showMessage(context, '3D မှတ်တမ်း ဖတ်မရပါ။ Firestore Rules / Index စစ်ဆေးပါ။');
    } finally {
      if (mounted) setState(() => loading = false);
    }
    await settlePublishedPendingDraws();
  }

  // Recheck archived draws when a user returns after being offline.
  Future<void> settlePublishedPendingDraws() async {
    if (checkingPendingDraws || settling || !mounted) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    // Only the signed-in account's own bets may be settled from this screen.
    final pendingDrawIds = bets
        .where((bet) => bet['userId']?.toString() == user.uid &&
            bet['settled'] != true)
        .map((bet) => bet['drawId']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toSet();
    if (pendingDrawIds.isEmpty) return;

    checkingPendingDraws = true;
    try {
      for (final drawId in pendingDrawIds) {
        final snapshot = await FirebaseFirestore.instance
            .collection('threeDDraws').doc(drawId).get();
        final archivedDraw = snapshot.data();
        if (archivedDraw == null) continue;
        final winner = archivedDraw['winningNumber']?.toString() ?? '';
        if (archivedDraw['isOpen'] == false &&
            RegExp(r'^\d{3}$').hasMatch(winner)) {
          await settle({...archivedDraw, 'id': drawId});
        }
      }
    } catch (e) {
      debugPrint('3D pending draw settlement check: $e');
    } finally {
      checkingPendingDraws = false;
    }
  }

  Future<void> placeBet(Map<String, dynamic> draw) async {
    if (saving) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || AppStore.instance.isOwner) {
      showMessage(context, 'User သို့မဟုတ် Agent အကောင့်ဖြင့် Login ဝင်ပါ။');
      return;
    }
    final number = numberController.text.trim();
    final amount = int.tryParse(amountController.text.trim());
    if (!RegExp(r'^\d{3}$').hasMatch(number)) {
      showMessage(context, 'နံပါတ်ကို 000 မှ 999 အတွင်း သုံးလုံးတိတိ ထည့်ပါ။');
      return;
    }
    if (amount == null || amount < 1 || amount > 5000) {
      showMessage(context, 'တစ်နံပါတ်လျှင် အများဆုံး 5,000 Demo Points အထိသာ ထိုးနိုင်ပါတယ်။');
      return;
    }
    final drawId = draw['id']?.toString() ?? '';
    if (drawId.isEmpty || draw['isOpen'] != true ||
        (draw['winningNumber']?.toString() ?? '').isNotEmpty) {
      showMessage(context, 'လက်ရှိ 3D ထိုးကြေး လက်ခံနေခြင်း မရှိပါ။');
      return;
    }

    setState(() => saving = true);
    final db = FirebaseFirestore.instance;
    final accountRef = db.collection('pointsAccounts').doc(user.uid);
    final drawRef = db.collection('threeDDraws').doc(drawId);
    final profileRef = db.collection('userProfiles').doc(user.uid);
    try {
      final profileSnapshot = await profileRef.get();
      final profile = profileSnapshot.data() ?? {};
      if (AppStore.instance.currentAgent != null) {
        final agentSnapshot = await db.collection('agents').doc(user.uid).get();
        final agentData = agentSnapshot.data();
        if (!agentSnapshot.exists || agentData == null || agentData['active'] != true || agentData['bettingEnabled'] == false) {
          throw StateError('Owner က Agent Betting ခွင့်ကို ပိတ်ထားပါသည်။');
        }
      } else {
        if (!profileSnapshot.exists || profile['role'] != 'user' || profile['isActive'] == false || profile['bettingEnabled'] == false) {
          throw StateError('သင့် Agent က Betting ခွင့်ကို ပိတ်ထားပါသည်။');
        }
      }
      final assignedAgentId = profile['agentId']?.toString() ?? '';
      if (assignedAgentId.isNotEmpty) {
        final agentCode = profile['agentCode']?.toString() ?? '';
        final linkedAgentSnapshot = agentCode.isEmpty
            ? null
            : await db.collection('agentCodes').doc(agentCode).get();
        final linkedAgent = linkedAgentSnapshot?.data();
        if (linkedAgentSnapshot == null || !linkedAgentSnapshot.exists ||
            linkedAgent == null || linkedAgent['uid'] != assignedAgentId ||
            linkedAgent['active'] != true || linkedAgent['bettingEnabled'] == false) {
          throw StateError('သင့် Agent က Betting ခွင့်ကို ပိတ်ထားပါသည်။');
        }
      }
      final agentIdAtPlacement = assignedAgentId.isNotEmpty
          ? assignedAgentId
          : (AppStore.instance.currentAgent != null ? user.uid : '');
      final agentNameAtPlacement = assignedAgentId.isNotEmpty
          ? (profile['agentName']?.toString() ?? '')
          : (AppStore.instance.currentAgent?['name']?.toString() ?? '');
      final counterId = user.uid + '_' + drawId + '_' + number;
      final counterRef = db.collection('threeDUserCounters').doc(counterId);
      final betRef = betsRef.doc();
      final txRef = db.collection('pointsTransactions').doc();

      await db.runTransaction((transaction) async {
        final accountSnapshot = await transaction.get(accountRef);
        final counterSnapshot = await transaction.get(counterRef);
        final drawSnapshot = await transaction.get(drawRef);
        if (!accountSnapshot.exists) {
          throw StateError('Demo Points Account မရှိသေးပါ။ Agent ထံမှ Points လက်ခံပါ။');
        }
        final account = accountSnapshot.data()!;
        final liveDraw = drawSnapshot.data() ?? <String, dynamic>{};
        if (liveDraw['id']?.toString() != drawId ||
            liveDraw['isOpen'] != true ||
            (liveDraw['winningNumber']?.toString() ?? '').isNotEmpty) {
          throw StateError('Draw ပိတ်သွားပါပြီ။ ပြန်စစ်ဆေးပါ။');
        }
        final before = (account['balance'] as num?)?.toDouble() ?? 0;
        if (before < amount) throw StateError('Demo Points မလုံလောက်ပါ။');
        final previousStake = counterSnapshot.exists
            ? ((counterSnapshot.data()?['totalStake'] as num?)?.toInt() ?? 0)
            : 0;
        if (previousStake + amount > 5000) {
          throw StateError('ရွေးထားသောနံပါတ်အတွက် တစ်ဦးလျှင် စုစုပေါင်း 5,000 ထက် မကျော်ရပါ။');
        }
        final after = before - amount;
        transaction.update(accountRef, {
          'balance': after,
          'updatedAt': FieldValue.serverTimestamp(),
          'lastTransactionId': txRef.id,
        });
        transaction.set(counterRef, {
          'uid': user.uid,
          'userId': user.uid,
          'drawId': drawId,
          'number': number,
          'totalStake': previousStake + amount,
          'lastBetId': betRef.id,
          'updatedAt': FieldValue.serverTimestamp(),
        });
        transaction.set(betRef, {
          'userId': user.uid,
          'userName': profile['displayName']?.toString()
              ?? profile['name']?.toString()
              ?? AppStore.instance.currentAgent?['name']?.toString()
              ?? '',
          'agentIdAtPlacement': agentIdAtPlacement,
          'agentNameAtPlacement': agentNameAtPlacement,
          'drawId': drawId,
          'drawDate': liveDraw['drawDate']?.toString() ?? '',
          'number': number,
          'amount': amount,
          'settled': false,
          'won': false,
          'payout': 0,
          'counterId': counterId,
          'pointsTransactionId': txRef.id,
          'createdAt': FieldValue.serverTimestamp(),
        });
        transaction.set(txRef, {
          'type': '3dBet',
          'actorUid': user.uid,
          'senderUid': user.uid,
          'receiverUid': '',
          'senderName': profile['displayName']?.toString()
              ?? AppStore.instance.currentAgent?['name']?.toString()
              ?? 'Account',
          'receiverName': '',
          'userId': user.uid,
          'agentId': agentIdAtPlacement,
          'amount': amount,
          'senderBefore': before,
          'senderAfter': after,
          'receiverBefore': 0,
          'receiverAfter': 0,
          'balanceBefore': before,
          'balanceAfter': after,
          'drawId': drawId,
          'threeDBetId': betRef.id,
          'counterId': counterId,
          'number': number,
          'createdAt': FieldValue.serverTimestamp(),
        });
      });
      numberController.clear();
      amountController.clear();
      try {
        await AppStore.instance.loadPointsAccount();
      } catch (refreshError) {
        debugPrint('3D bet balance refresh: $refreshError');
      }
      await loadBets();
      if (mounted) showMessage(context, '3D Demo ထိုးကြေး လက်ခံပြီးပါပြီ။');
    } catch (e) {
      debugPrint('3D bet transaction: $e');
      if (mounted) showMessage(context, e is StateError
          ? e.message.toString()
          : 'ထိုးကြေးသိမ်းမရပါ။ Internet / Firestore Rules စစ်ဆေးပါ။');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> settle(Map<String, dynamic> draw) async {
    final user = FirebaseAuth.instance.currentUser;
    final drawId = draw['id']?.toString() ?? '';
    final winner = draw['winningNumber']?.toString() ?? '';
    if (user == null || drawId.isEmpty ||
        !RegExp(r'^\d{3}$').hasMatch(winner) || settling) return;

    settling = true;
    var totalPayout = 0;
    try {
      final userBets = await betsRef
          .where('userId', isEqualTo: user.uid)
          .get();
      final pending = userBets.docs.where((doc) =>
          doc.data()['drawId']?.toString() == drawId &&
          doc.data()['settled'] != true);
      for (final betDoc in pending) {
        final db = FirebaseFirestore.instance;
        final betRef = betDoc.reference;
        final accountRef = db.collection('pointsAccounts').doc(user.uid);
        final drawRef = db.collection('threeDDraws').doc(drawId);
        final txRef = db.collection('pointsTransactions').doc();
        var credited = 0;
        await db.runTransaction((transaction) async {
          final betSnapshot = await transaction.get(betRef);
          final accountSnapshot = await transaction.get(accountRef);
          final drawSnapshot = await transaction.get(drawRef);
          if (!betSnapshot.exists || !accountSnapshot.exists) return;
          final bet = betSnapshot.data()!;
          if (bet['settled'] == true) return;
          final liveDraw = drawSnapshot.data() ?? <String, dynamic>{};
          if (liveDraw['id']?.toString() != drawId ||
              liveDraw['isOpen'] == true ||
              liveDraw['winningNumber']?.toString() != winner) {
            throw StateError('Owner ထုတ်ပြန်ထားသော Draw Result နှင့် မကိုက်ညီပါ။');
          }
          final stake = (bet['amount'] as num?)?.toInt() ?? 0;
          final multiplier = threeDPayoutMultiplier(bet['number']?.toString() ?? '', winner);
          final won = multiplier > 0;
          final payout = stake * multiplier;
          final account = accountSnapshot.data()!;
          final before = (account['balance'] as num?)?.toDouble() ?? 0;
          final after = before + payout;
          transaction.update(betRef, {
            'settled': true,
            'won': won,
            'winningNumber': winner,
            'payout': payout,
            'payoutMultiplier': multiplier,
            'settledAt': FieldValue.serverTimestamp(),
            if (payout > 0) 'settlementTransactionId': txRef.id,
          });
          if (payout > 0) {
            transaction.update(accountRef, {
              'balance': after,
              'updatedAt': FieldValue.serverTimestamp(),
              'lastTransactionId': txRef.id,
            });
            transaction.set(txRef, {
              'type': '3dPayout',
              'actorUid': user.uid,
              'senderUid': '',
              'receiverUid': user.uid,
              'senderName': '3D Demo',
              'receiverName': 'Account',
              'userName': bet['userName']?.toString() ?? '',
              'userId': user.uid,
              'agentId': bet['agentIdAtPlacement']?.toString() ?? '',
              'amount': payout,
              'senderBefore': 0,
              'senderAfter': 0,
              'receiverBefore': before,
              'receiverAfter': after,
              'balanceBefore': before,
              'balanceAfter': after,
              'drawId': drawId,
              'threeDBetId': betRef.id,
              'number': bet['number']?.toString() ?? '',
              'payoutMultiplier': multiplier,
              'createdAt': FieldValue.serverTimestamp(),
            });
          }
          credited = payout;
        });
        totalPayout += credited;
      }
      try {
        await AppStore.instance.loadPointsAccount();
      } catch (refreshError) {
        debugPrint('3D payout balance refresh: $refreshError');
      }
      await loadBets();
      if (mounted && totalPayout > 0) {
        showMessage(context, 'အနိုင်ရ Demo Points ' + totalPayout.toString() + ' ပြန်ပေးပြီးပါပြီ။');
      }
    } catch (e) {
      debugPrint('3D settlement: $e');
      if (mounted) showMessage(context, '3D ဆုကြေးရှင်းတမ်း မပြီးသေးပါ။ နောက်တစ်ကြိမ် ပြန်စမ်းပါ။');
    } finally {
      settling = false;
    }
  }

  @override
  void dispose() {
    numberController.dispose();
    amountController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return const Scaffold(body: Center(child: Text('အရင် Login ဝင်ပါ။')));
    }
    return Scaffold(
      appBar: AppBar(title: const Text('3D DEMO')),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance.collection('app_config').doc('main').snapshots(),
        builder: (context, snapshot) {
          final config = snapshot.data?.data() ?? {};
          final draw = config['threeDDraw'] is Map
            ? Map<String, dynamic>.from(config['threeDDraw'] as Map)
            : <String, dynamic>{};
          if (draw.isNotEmpty &&
              (draw['winningNumber']?.toString() ?? '').isNotEmpty &&
              !settling &&
              bets.any((bet) =>
                bet['userId']?.toString() == user.uid &&
                bet['drawId']?.toString() == draw['id']?.toString() &&
                bet['settled'] != true)) {
            WidgetsBinding.instance.addPostFrameCallback((_) => settle(draw));
          }
          final isOpen = draw['isOpen'] == true &&
            (draw['winningNumber']?.toString() ?? '').isEmpty;
          final drawId = draw['id']?.toString() ?? '';
          final chosen = numberController.text.trim();
          final used = bets.where((b) =>
            b['userId']?.toString() == user.uid &&
            b['drawId']?.toString() == drawId &&
            b['number']?.toString() == chosen
          ).fold<int>(0, (sum, b) => sum + ((b['amount'] as num?)?.toInt() ?? 0));
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                color: panel,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('လက်ကျန် Demo Points', style: TextStyle(color: pale)),
                      const SizedBox(height: 5),
                      AnimatedBuilder(
                        animation: AppStore.instance,
                        builder: (context, _) => Text(
                          AppStore.instance.balance.toStringAsFixed(0),
                          style: const TextStyle(color: green, fontSize: 26, fontWeight: FontWeight.bold),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text('Draw ရက်စွဲ: ' + (draw['drawDate']?.toString() ?? 'မရှိသေးပါ'),
                        style: const TextStyle(color: pale)),
                      Text(isOpen ? 'ထိုးကြေး လက်ခံနေသည်' :
                        (draw.isEmpty ? 'Draw မရှိသေးပါ' : 'ထိုးကြေး ပိတ်ထားသည်'),
                        style: TextStyle(color: isOpen ? green : Colors.orangeAccent)),
                    ],
                  ),
                ),
              ),
              if (isOpen && !AppStore.instance.isOwner) ...[
                Text('ရွေးထားသောနံပါတ်: ' + (numberController.text.isEmpty ? 'မရွေးရသေးပါ' : numberController.text.padLeft(3, '0')), style: const TextStyle(color: green, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                SizedBox(height: 300, child: GridView.builder(
                  itemCount: 1000,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 5, mainAxisSpacing: 6, crossAxisSpacing: 6, childAspectRatio: 1.35),
                  itemBuilder: (context, index) {
                    final number = index.toString().padLeft(3, '0');
                    final selected = numberController.text == number;
                    return InkWell(onTap: () => setState(() => numberController.text = number), child: Container(
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: selected ? green.withOpacity(.25) : panel, borderRadius: BorderRadius.circular(7), border: Border.all(color: selected ? green : Colors.white12)),
                      child: Text(number, style: TextStyle(color: selected ? green : pale, fontWeight: selected ? FontWeight.bold : FontWeight.normal)),
                    ));
                  },
                )),
                TextField(controller: amountController, keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'ထိုးမည့် Demo Points (အများဆုံး 5,000)')),
                const SizedBox(height: 6),
                Text('ရွေးထားသောနံပါတ် ထိုးပြီး: ' + used.toString() + ' / 5,000',
                  style: const TextStyle(color: pale)),
                const SizedBox(height: 10),
                SizedBox(width: double.infinity, child: ElevatedButton(
                  onPressed: saving ? null : () => placeBet(draw),
                  child: Text(saving ? 'သိမ်းဆည်းနေသည်...' : 'ထိုးမည်'),
                )),
              ] else if (isOpen && AppStore.instance.isOwner) ...[
                const Card(
                  color: panel,
                  child: Padding(
                    padding: EdgeInsets.all(14),
                    child: Text(
                      'Owner App မှ ပွဲစဉ်နှင့် 3D ရလဒ်များကို ကြည့်ရှုနိုင်သော်လည်း Betting လုပ်ခွင့်မရှိပါ။',
                      style: TextStyle(color: pale),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ] else if ((draw['winningNumber']?.toString() ?? '').isNotEmpty) ...[
                Card(color: panel, child: ListTile(
                  title: const Text('ထွက်ဂဏန်း', style: TextStyle(color: pale)),
                  trailing: Text(draw['winningNumber'].toString(),
                    style: const TextStyle(color: green, fontSize: 28, fontWeight: FontWeight.bold)),
                )),
                const Text('အတိအကျ = 550 ဆ • နောက်ဆုံးဂဏန်း ရှေ့နောက်လွဲ / ဂဏန်းတူ အစီအစဉ်လွဲ = 10 ဆ', style: TextStyle(color: pale)),
              ],
              const SizedBox(height: 18),
              Text(
                viewingAllBets
                    ? 'အသုံးပြုသူအားလုံး၏ 3D မှတ်တမ်း'
                    : (viewingAgentBets
                        ? 'မိမိ Agent အောက်ရှိ User များ၏ 3D မှတ်တမ်း'
                        : 'ကျွန်ုပ်၏ 3D မှတ်တမ်း'),
                style: const TextStyle(color: green, fontSize: 17, fontWeight: FontWeight.bold),
              ),
              if (loading) const Center(child: CircularProgressIndicator())
              else if (bets.isEmpty) const Text('မှတ်တမ်း မရှိသေးပါ။', style: TextStyle(color: pale))
              else ...bets.take(30).map((bet) {
                final won = bet['won'] == true;
                return Card(color: panel, child: ListTile(
                  title: Text(bet['number'].toString() + ' • ' + bet['amount'].toString() + ' pts',
                    style: const TextStyle(color: pale, fontWeight: FontWeight.bold)),
                  subtitle: Text(
                    ((viewingAllBets || viewingAgentBets)
                        ? ((bet['userName']?.toString().isNotEmpty == true)
                            ? bet['userName'].toString()
                            : (bet['userId']?.toString() ?? 'User'))
                        : (bet['drawDate'] ?? '').toString()) +
                    ((viewingAllBets || viewingAgentBets)
                        ? ' • ' + (bet['drawDate'] ?? '').toString()
                        : '') +
                    ' • ' +
                    (bet['settled'] == true ? (won ? 'အနိုင်' : 'ရှုံး') : 'စောင့်ဆိုင်းဆဲ'),
                    style: const TextStyle(color: pale),
                  ),
                  trailing: Text(won ? '+' + (bet['payout'] ?? 0).toString() + ' (' + (bet['payoutMultiplier'] ?? (bet['number']?.toString() == bet['winningNumber']?.toString() ? 550 : 10)).toString() + 'x)' : '—',
                    style: TextStyle(color: won ? green : pale)),
                ));
              }),
              const SizedBox(height: 12),
              const Text('Demo Points သီးသန့်ဖြစ်ပြီး ထိုးကြေး၊ ဆုကြေးနှင့် မှတ်တမ်းများကို Firestore တွင် သိမ်းဆည်းထားပါသည်။',
                style: TextStyle(color: Colors.orangeAccent, fontSize: 12)),
            ],
          );
        },
      ),
    );
  }
}
class ThreeDDrawManagementPage extends StatefulWidget {
  const ThreeDDrawManagementPage({super.key});
  @override
  State<ThreeDDrawManagementPage> createState() => _ThreeDDrawManagementPageState();
}

class _ThreeDDrawManagementPageState extends State<ThreeDDrawManagementPage> {
  @override
  void initState() {
    super.initState();
    syncCurrentDrawArchive();
  }

  Future<void> syncCurrentDrawArchive() async {
    if (!AppStore.instance.isOwner) return;
    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('app_config').doc('main').get();
      final raw = snapshot.data()?['threeDDraw'];
      if (raw is! Map) return;
      final draw = Map<String, dynamic>.from(raw);
      final id = draw['id']?.toString() ?? '';
      if (id.isEmpty) return;
      final archiveRef = FirebaseFirestore.instance
          .collection('threeDDraws').doc(id);
      final archive = await archiveRef.get();
      if (!archive.exists) await archiveRef.set(draw);
    } catch (e) {
      debugPrint('3D draw archive migration: $e');
    }
  }

  final dateController = TextEditingController(
    text: DateTime.now().toIso8601String().substring(0, 10),
  );
  final winnerController = TextEditingController();
  bool saving = false;

  DocumentReference<Map<String, dynamic>> get drawRef =>
    FirebaseFirestore.instance.collection('app_config').doc('main');

  Future<void> updateDraw(Map<String, dynamic> current, Map<String, dynamic> changes) async {
    if (!AppStore.instance.isOwner) {
      showMessage(context, 'Owner သာ 3D Draw ကို စီမံနိုင်ပါသည်။');
      return;
    }
    setState(() => saving = true);
    try {
      final updated = Map<String, dynamic>.from(current)..addAll(changes);
      updated['updatedAt'] = DateTime.now().toIso8601String();
      final batch = FirebaseFirestore.instance.batch();
      batch.set(drawRef, {'threeDDraw': updated}, SetOptions(merge: true));
      final drawId = updated['id']?.toString() ?? '';
      if (drawId.isNotEmpty) {
        batch.set(
          FirebaseFirestore.instance.collection('threeDDraws').doc(drawId),
          updated,
          SetOptions(merge: true),
        );
      }
      await batch.commit();
      if (mounted) showMessage(context, '3D Draw ပြင်ဆင်ပြီးပါပြီ။');
    } catch (e) {
      if (mounted) showMessage(context, 'သိမ်းမရပါ: ' + e.toString());
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> createDraw() async {
    if (!AppStore.instance.isOwner) return;
    final date = dateController.text.trim();
    if (date.isEmpty) {
      showMessage(context, 'Draw ရက်စွဲ ထည့်ပါ။');
      return;
    }
    try {
      final snapshot = await drawRef.get();
      final previous = snapshot.data()?['threeDDraw'];
      if (previous is Map && (previous['winningNumber']?.toString() ?? '').isEmpty) {
        showMessage(context, 'လက်ရှိ Draw Result မထုတ်ရသေးပါ။ Result ထုတ်ပြီးမှ Draw အသစ်ဖွင့်ပါ။');
        return;
      }
    } catch (e) {
      showMessage(context, 'Draw စစ်ဆေးမရပါ: ' + e.toString());
      return;
    }
    winnerController.clear();
    await updateDraw({}, {
      'id': DateTime.now().microsecondsSinceEpoch.toString(),
      'drawDate': date,
      'winningNumber': '',
      'isOpen': true,
      'createdAt': DateTime.now().toIso8601String(),
    });
  }

  Future<void> publishResult(Map<String, dynamic> current) async {
    final winner = winnerController.text.trim();
    if (!RegExp(r'^\d{3}$').hasMatch(winner)) {
      showMessage(context, 'အနိုင်ရနံပါတ်ကို 000–999 အတွင်း သုံးလုံးတိတိ ထည့်ပါ။');
      return;
    }
    if (current['isOpen'] == true) {
      showMessage(context, 'အရင်ဆုံး ထိုးကြေးပိတ်ပြီးမှ Result ထုတ်ပါ။');
      return;
    }
    final digits = winner.split('');
    final permutations = <String>{};
    for (var i = 0; i < 3; i++) {
      for (var j = 0; j < 3; j++) {
        if (j == i) continue;
        for (var k = 0; k < 3; k++) {
          if (k == i || k == j) continue;
          permutations.add(digits[i] + digits[j] + digits[k]);
        }
      }
    }
    permutations.remove(winner);
    final lastDigit = int.parse(winner[2]);
    final adjacent = <String>{};
    if (lastDigit > 0) adjacent.add(winner.substring(0, 2) + (lastDigit - 1).toString());
    if (lastDigit < 9) adjacent.add(winner.substring(0, 2) + (lastDigit + 1).toString());
    await updateDraw(current, {'winningNumber': winner, 'permutationNumbers': permutations.toList(), 'adjacentNumbers': adjacent.toList(), 'isOpen': false, 'resultConfirmedAt': DateTime.now().toIso8601String()});
    winnerController.clear();
  }

  @override
  void dispose() {
    dateController.dispose();
    winnerController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!AppStore.instance.isOwner) {
      return const Scaffold(body: Center(child: Text('Owner သာ အသုံးပြုနိုင်ပါသည်။')));
    }
    return Scaffold(
      appBar: AppBar(title: const Text('3D DRAW MANAGEMENT')),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: drawRef.snapshots(),
        builder: (context, snapshot) {
          final config = snapshot.data?.data() ?? {};
          final draw = config['threeDDraw'] is Map
            ? Map<String, dynamic>.from(config['threeDDraw'] as Map)
            : <String, dynamic>{};
          final exists = draw.isNotEmpty;
          final isOpen = draw['isOpen'] == true;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text('Draw အသစ်ဖန်တီးရန်',
                style: TextStyle(color: green, fontSize: 17, fontWeight: FontWeight.bold)),
              TextField(controller: dateController,
                decoration: const InputDecoration(labelText: 'Draw Date (YYYY-MM-DD)')),
              const SizedBox(height: 10),
              SizedBox(width: double.infinity, child: ElevatedButton(
                onPressed: saving ? null : createDraw,
                child: const Text('DRAW အသစ်ဖွင့်မည်'),
              )),
              const Divider(color: Colors.white24),
              const Text('လက်ရှိ Draw',
                style: TextStyle(color: green, fontSize: 17, fontWeight: FontWeight.bold)),
              if (!exists)
                const Text('Draw မရှိသေးပါ။', style: TextStyle(color: pale))
              else ...[
                Card(color: panel, child: ListTile(
                  title: Text(draw['drawDate']?.toString() ?? '', style: const TextStyle(color: pale)),
                  subtitle: Text(isOpen ? 'ထိုးကြေးဖွင့်ထားသည်' : 'ထိုးကြေးပိတ်ထားသည်',
                    style: TextStyle(color: isOpen ? green : Colors.orangeAccent)),
                  trailing: Text((draw['winningNumber']?.toString() ?? '').isNotEmpty
                    ? draw['winningNumber'].toString() : '---',
                    style: const TextStyle(color: green, fontSize: 24, fontWeight: FontWeight.bold)),
                )),
                if (isOpen) SizedBox(width: double.infinity, child: OutlinedButton(
                  onPressed: saving ? null : () => updateDraw(draw, {'isOpen': false}),
                  child: const Text('ထိုးကြေးပိတ်မည်'),
                )),
                if (!isOpen && (draw['winningNumber']?.toString() ?? '').isEmpty) ...[
                  TextField(controller: winnerController, keyboardType: TextInputType.number,
                    maxLength: 3, decoration: const InputDecoration(labelText: 'အနိုင်ရနံပါတ် (000–999)', counterText: '')),
                  SizedBox(width: double.infinity, child: ElevatedButton(
                    onPressed: saving ? null : () => publishResult(draw),
                    child: const Text('RESULT ထုတ်ပြန်မည်'),
                  )),
                ],
              ],
              const SizedBox(height: 12),
              const Text('နံပါတ်မှန်လျှင် ထိုးကြေး × 550 ဆ ပြန်ပေးမည်။',
                style: TextStyle(color: pale)),
            ],
          );
        },
      ),
    );
  }
}

// AGENT MANAGEMENT
class AgentManagementPage extends StatefulWidget {
  const AgentManagementPage({super.key});

  @override
  State<AgentManagementPage> createState() =>
      _AgentManagementPageState();
}

class _AgentManagementPageState extends State<AgentManagementPage> {
  bool saving = false;

  Future<void> createAgent() async {
    if (!AppStore.instance.isOwner) {
      showMessage(context, 'Owner သာ Agent ဖန်တီးနိုင်ပါသည်။');
      return;
    }

    final name = TextEditingController();
    final phone = TextEditingController();
    final password = TextEditingController();
    final minLimit = TextEditingController(text: '0');
    final maxLimit = TextEditingController(text: '100000');

    final result = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: panel,
        title: const Text(
          'CREATE AGENT',
          style: TextStyle(color: green),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                decoration: const InputDecoration(
                  labelText: 'Agent Name',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Phone Number',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: password,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Password (အနည်းဆုံး ၆ လုံး)',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: minLimit,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Agent Minimum Limit',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: maxLimit,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Agent Maximum Limit',
                  filled: true,
                  fillColor: navy,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: green,
              foregroundColor: navy,
            ),
            onPressed: () => Navigator.pop(d, true),
            child: const Text('CREATE'),
          ),
        ],
      ),
    );

    if (result != true) {
      name.dispose();
      phone.dispose();
      password.dispose();
      minLimit.dispose();
      maxLimit.dispose();
      return;
    }

    final agentName = name.text.trim();
    final number = normalizePhone(phone.text);
    final pass = password.text;
    final minimum = double.tryParse(minLimit.text.trim()) ?? -1;
    final limit = double.tryParse(maxLimit.text.trim()) ?? 0;

    name.dispose();
    phone.dispose();
    password.dispose();
    minLimit.dispose();
    maxLimit.dispose();

    if (agentName.isEmpty) {
      showMessage(context, 'Agent Name ထည့်ပါ။');
      return;
    }
    if (number.length < 7 || number.length > 15) {
      showMessage(context, 'မှန်ကန်တဲ့ ဖုန်းနံပါတ် ထည့်ပါ။');
      return;
    }
    if (pass.length < 6) {
      showMessage(context, 'Password အနည်းဆုံး ၆ လုံး ထည့်ပါ။');
      return;
    }
    if (minimum < 0 || limit <= 0 || minimum > limit) {
      showMessage(context, 'Minimum / Maximum Limit တန်ဖိုး မှန်ကန်စွာ ထည့်ပါ။');
      return;
    }

    final email = phoneToEmail(number);
    FirebaseApp? secondaryApp;
    FirebaseAuth? secondaryAuth;
    UserCredential? credential;
    bool metadataSaved = false;
    bool createdAuthAccount = false;

    setState(() => saving = true);

    try {
      try {
        secondaryApp = Firebase.app('agentCreator');
      } catch (_) {
        secondaryApp = await Firebase.initializeApp(
          name: 'agentCreator',
          options: Firebase.app().options,
        );
      }

      secondaryAuth = FirebaseAuth.instanceFor(app: secondaryApp);

      // Reuse an existing Firebase Auth account when its phone number was
      // created by an earlier app version. This restores the missing Agent
      // profile without creating a second account or changing its password.
      try {
        credential = await secondaryAuth.createUserWithEmailAndPassword(
          email: email,
          password: pass,
        );
        createdAuthAccount = true;
      } on FirebaseAuthException catch (authError) {
        if (authError.code != 'email-already-in-use') rethrow;
        try {
          credential = await secondaryAuth.signInWithEmailAndPassword(
            email: email,
            password: pass,
          );
        } on FirebaseAuthException catch (signInError) {
          if (mounted) {
            final message = signInError.code == 'wrong-password' ||
                    signInError.code == 'invalid-credential'
                ? 'ဒီဖုန်းနံပါတ်အကောင့် ရှိပြီးသားပါ။ အရင် Agent Password အဟောင်းကို မှန်ကန်စွာ ထည့်ပါ။'
                : 'ရှိပြီးသားအကောင့်သို့ ဝင်မရပါ: ${signInError.message ?? signInError.code}';
            showMessage(context, message);
          }
          return;
        }
      }

      final agentUid = credential?.user?.uid;
      if (agentUid == null || agentUid.isEmpty) {
        throw StateError('Agent အကောင့် UID မရရှိပါ။');
      }

      final usedCodes = AppStore.instance.agents
          .map((a) => a['agentCode']?.toString())
          .whereType<String>()
          .toSet();
      final random = Random.secure();
      String agentCode;
      do {
        agentCode = (100000 + random.nextInt(900000)).toString();
      } while (usedCodes.contains(agentCode));

      final agent = <String, dynamic>{
        'uid': agentUid,
        'agentCode': agentCode,
        'name': agentName,
        'phone': number,
        'email': email,
        'minLimit': minimum,
        'maxLimit': limit,
        'active': true,
        'bettingEnabled': true,
        'createdAt': DateTime.now().toIso8601String(),
      };

      AppStore.instance.agents.removeWhere(
        (a) => a['uid']?.toString() == agentUid ||
            normalizePhone(a['phone']?.toString() ?? '') == number,
      );
      AppStore.instance.agents.add(agent);
      await AppStore.instance.saveAgents();
      metadataSaved = true;

      if (mounted) {
        showMessage(
          context,
          'Agent အကောင့်ကို ${createdAuthAccount ? 'ဖန်တီး' : 'ပြန်လည်ချိတ်ဆက်'}ပြီး စာရင်းသိမ်းပြီးပါပြီ။',
        );
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        showMessage(context, 'Agent ဖန်တီးမရပါ: ${e.message ?? e.code}');
      }
    } catch (e) {
      if (!metadataSaved && createdAuthAccount && credential?.user != null) {
        try {
          await credential!.user!.delete();
        } catch (_) {}
      }
      if (mounted) showMessage(context, 'Agent သိမ်းမရပါ: $e');
    } finally {
      try {
        await secondaryAuth?.signOut();
      } catch (_) {}
      try {
        await secondaryApp?.delete();
      } catch (_) {}
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> editAgent(Map<String, dynamic> agent) async {
    if (!AppStore.instance.isOwner) {
      showMessage(context, 'Owner သာ ပြင်ဆင်နိုင်ပါသည်။');
      return;
    }

    final min = TextEditingController(
      text: (agent['minLimit'] ?? 0).toString(),
    );
    final max = TextEditingController(
      text: (agent['maxLimit'] ?? 0).toString(),
    );
    bool active = agent['active'] != false;
    bool bettingEnabled = agent['bettingEnabled'] != false;

    final result = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setDialog) => AlertDialog(
          backgroundColor: panel,
          title: const Text(
            'EDIT AGENT SETTINGS',
            style: TextStyle(color: green),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                agent['name']?.toString() ?? '',
                style: const TextStyle(
                  color: pale,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: min,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Minimum Limit',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: max,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Maximum Limit (Owner Ceiling)',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              SwitchListTile(value: bettingEnabled, activeColor: green, title: const Text('Agent Betting ခွင့်ပြု', style: TextStyle(color: pale)), subtitle: const Text('ပိတ်ပါက Agent ကိုယ်တိုင် Betting မလုပ်နိုင်ပါ', style: TextStyle(color: Colors.white54, fontSize: 11)), onChanged: (v) => setDialog(() => bettingEnabled = v)),
              SwitchListTile(
                value: active,
                activeColor: green,
                title: const Text(
                  'Active',
                  style: TextStyle(color: pale),
                ),
                onChanged: (v) => setDialog(() => active = v),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d, false),
              child: const Text('CANCEL'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: green,
                foregroundColor: navy,
              ),
              onPressed: () => Navigator.pop(d, true),
              child: const Text('SAVE'),
            ),
          ],
        ),
      ),
    );

    if (result == true) {
      final minValue = double.tryParse(min.text.trim());
      final maxValue = double.tryParse(max.text.trim());

      if (minValue == null ||
          maxValue == null ||
          minValue < 0 ||
          maxValue <= 0 ||
          minValue > maxValue) {
        showMessage(context, 'Limit တန်ဖိုးများ မှန်ကန်စွာ ထည့်ပါ။');
      } else {
        setState(() => saving = true);
        try {
          final index = AppStore.instance.agents.indexWhere(
            (a) => a['uid'] == agent['uid'],
          );

          if (index >= 0) {
            AppStore.instance.agents[index]['minLimit'] = minValue;
            AppStore.instance.agents[index]['maxLimit'] = maxValue;
            AppStore.instance.agents[index]['active'] = active;
            AppStore.instance.agents[index]['bettingEnabled'] = bettingEnabled;
            await AppStore.instance.saveAgents();
          }

          if (mounted) {
            showMessage(context, 'Agent Limit ပြင်ဆင်ပြီးပါပြီ။');
          }
        } catch (e) {
          if (mounted) showMessage(context, 'ပြင်ဆင်မရပါ: $e');
        } finally {
          if (mounted) setState(() => saving = false);
        }
      }
    }

    min.dispose();
    max.dispose();
  }

  Future<void> removeAgent(Map<String, dynamic> agent) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: panel,
        title: const Text('REMOVE AGENT?'),
        content: Text(
          '${agent['name']} ကို Agent စာရင်းမှ ဖယ်ရှားမှာ သေချာပါသလား?',
          style: const TextStyle(color: pale),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
            ),
            onPressed: () => Navigator.pop(d, true),
            child: const Text('REMOVE'),
          ),
        ],
      ),
    );

    if (yes != true) return;

    setState(() => saving = true);
    try {
      final uid = agent['uid']?.toString() ?? '';
      final code = agent['agentCode']?.toString() ?? '';
      final db = FirebaseFirestore.instance;
      final batch = db.batch();
      if (uid.isNotEmpty) batch.delete(db.collection('agents').doc(uid));
      if (code.isNotEmpty) batch.delete(db.collection('agentCodes').doc(code));
      AppStore.instance.agents.removeWhere((a) => a['uid'] == uid);
      batch.set(
        db.collection('app_config').doc('main'),
        {'agents': FieldValue.delete()},
        SetOptions(merge: true),
      );
      await batch.commit();
      AppStore.instance.notifyListeners();

      if (mounted) {
        showMessage(
          context,
          'Agent ကို စာရင်းမှ ဖယ်ရှားပြီးပါပြီ။',
        );
      }
    } catch (e) {
      if (mounted) showMessage(context, 'ဖယ်ရှားမရပါ: $e');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = AppStore.instance;

    if (!store.isOwner) {
      return Scaffold(
        appBar: AppBar(title: const Text('Agent Management')),
        body: const Center(
          child: Text(
            'Owner သာ Agent Management ကို အသုံးပြုနိုင်ပါသည်။',
            style: TextStyle(color: Colors.redAccent),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Agent Management'),
        actions: [
          IconButton(
            onPressed: saving ? null : createAgent,
            icon: const Icon(Icons.person_add, color: green),
            tooltip: 'Create Agent',
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: green,
        foregroundColor: navy,
        onPressed: saving ? null : createAgent,
        icon: const Icon(Icons.add),
        label: const Text('CREATE AGENT'),
      ),
      body: AnimatedBuilder(
        animation: store,
        builder: (context, _) {
          if (store.agents.isEmpty) {
            return const Center(
              child: Text(
                'Agent မရှိသေးပါ။ + ကိုနှိပ်ပြီး Agent အသစ်ဖန်တီးပါ။',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white60),
              ),
            );
          }

          return ListView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 90),
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: panel,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'Total Agents: ${store.agents.length}',
                  style: const TextStyle(
                    color: green,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              ...store.agents.map((agent) {
                final active = agent['active'] != false;
                return Card(
                  color: panel,
                  margin: const EdgeInsets.only(bottom: 10),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const CircleAvatar(
                              backgroundColor: navy,
                              child: Icon(
                                Icons.support_agent,
                                color: green,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    agent['name']?.toString() ?? '',
                                    style: const TextStyle(
                                      color: pale,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16,
                                    ),
                                  ),
                                  Text(
                                    agent['phone']?.toString() ?? '',
                                    style: const TextStyle(
                                      color: Colors.white60,
                                      fontSize: 12,
                                    ),
                                  ),
                                  Text(
                                    agent['bettingEnabled'] == false ? 'BETTING DISABLED' : 'BETTING ENABLED',
                                    style: TextStyle(
                                      color: agent['bettingEnabled'] == false ? Colors.redAccent : Colors.lightGreenAccent,
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  if ((agent['agentCode']?.toString() ?? '').isNotEmpty)
                                    SelectableText(
                                      'Agent Code: ${agent['agentCode']}',
                                      style: const TextStyle(
                                        color: green,
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: active
                                    ? green.withOpacity(.15)
                                    : Colors.red.withOpacity(.15),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                active ? 'ACTIVE' : 'INACTIVE',
                                style: TextStyle(
                                  color: active
                                      ? green
                                      : Colors.redAccent,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const Divider(color: Colors.white24),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Minimum Limit',
                              style: TextStyle(color: Colors.white60),
                            ),
                            Text(
                              '${agent['minLimit'] ?? 0}',
                              style: const TextStyle(color: pale),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Owner Maximum Limit',
                              style: TextStyle(color: Colors.white60),
                            ),
                            Text(
                              '${agent['maxLimit'] ?? 0}',
                              style: const TextStyle(
                                color: green,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: saving
                                    ? null
                                    : () => editAgent(agent),
                                icon: const Icon(Icons.edit, size: 17),
                                label: const Text('EDIT SETTINGS'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: green,
                                  side: const BorderSide(color: green),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            IconButton(
                              onPressed: saving
                                  ? null
                                  : () => removeAgent(agent),
                              icon: const Icon(
                                Icons.delete_outline,
                                color: Colors.redAccent,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }),
              const SizedBox(height: 12),
              const Text(
                'မှတ်ချက် - Agent ကို ဖယ်ရှားခြင်းသည် Agent စာရင်းထဲမှ Metadata ကိုသာ ဖယ်ရှားခြင်းဖြစ်ပြီး Firebase Authentication အကောင့်ကို မဖျက်ပါ။ Active/Inactive သည် လက်ရှိတွင် စာရင်းအခြေအနေကိုသာ ပြသပါသည်။',
                style: TextStyle(
                  color: Colors.orangeAccent,
                  fontSize: 11,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// COMPETITION MANAGEMENT
class CompetitionManagementPage extends StatefulWidget {
  const CompetitionManagementPage({super.key});

  @override
  State<CompetitionManagementPage> createState() =>
      _CompetitionManagementPageState();
}

class _CompetitionManagementPageState
    extends State<CompetitionManagementPage> {
  bool saving = false;

  Future<void> editCompetition({Map<String, dynamic>? old}) async {
    final name = TextEditingController(
      text: old?['name']?.toString() ?? '',
    );
    final country = TextEditingController(
      text: old?['country']?.toString() ?? '',
    );
    final category = TextEditingController(
      text: old?['category']?.toString() ?? 'League',
    );
    final rank = TextEditingController(
      text: old?['rank']?.toString() ?? '99',
    );

    bool topFive = old?['topFive'] == true;
    bool active = old?['active'] != false;

    final result = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setDialog) => AlertDialog(
          backgroundColor: panel,
          title: Text(
            old == null ? 'ADD COMPETITION' : 'EDIT COMPETITION',
            style: const TextStyle(color: green),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: name,
                  decoration: const InputDecoration(
                    labelText: 'League / Competition Name',
                    filled: true,
                    fillColor: navy,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: country,
                  decoration: const InputDecoration(
                    labelText: 'Country / Region',
                    filled: true,
                    fillColor: navy,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: category,
                  decoration: const InputDecoration(
                    labelText: 'Category (League / Cup / International)',
                    filled: true,
                    fillColor: navy,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: rank,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'League Rank (1 = highest)',
                    filled: true,
                    fillColor: navy,
                  ),
                ),
                CheckboxListTile(
                  value: topFive,
                  activeColor: green,
                  title: const Text(
                    'Top 5 League',
                    style: TextStyle(color: pale),
                  ),
                  onChanged: (v) => setDialog(
                    () => topFive = v ?? false,
                  ),
                ),
                CheckboxListTile(
                  value: active,
                  activeColor: green,
                  title: const Text(
                    'Active / Show in App',
                    style: TextStyle(color: pale),
                  ),
                  onChanged: (v) => setDialog(
                    () => active = v ?? true,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d, false),
              child: const Text('CANCEL'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: green,
                foregroundColor: navy,
              ),
              onPressed: () => Navigator.pop(d, true),
              child: const Text('SAVE'),
            ),
          ],
        ),
      ),
    );

    if (result != true) {
      name.dispose();
      country.dispose();
      category.dispose();
      rank.dispose();
      return;
    }

    if (name.text.trim().isEmpty) {
      showMessage(context, 'Competition Name ထည့်ပါ။');
      name.dispose();
      country.dispose();
      category.dispose();
      rank.dispose();
      return;
    }

    final store = AppStore.instance;
    final item = <String, dynamic>{
      'id': old?['id'] ?? DateTime.now().microsecondsSinceEpoch.toString(),
      'name': name.text.trim(),
      'country': country.text.trim(),
      'category': category.text.trim().isEmpty
          ? 'League'
          : category.text.trim(),
      'rank': int.tryParse(rank.text.trim()) ?? 99,
      'topFive': topFive,
      'active': active,
    };

    name.dispose();
    country.dispose();
    category.dispose();
    rank.dispose();

    setState(() => saving = true);
    try {
      if (old == null) {
        store.competitions.add(item);
      } else {
        final index = store.competitions.indexWhere(
          (e) => e['id'] == old['id'],
        );
        if (index >= 0) store.competitions[index] = item;
      }

      await store.saveCompetitions();
      if (mounted) showMessage(context, 'Competition သိမ်းပြီးပါပြီ။');
    } catch (e) {
      if (mounted) showMessage(context, 'သိမ်းမရပါ: $e');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> deleteCompetition(Map<String, dynamic> item) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: panel,
        title: const Text('DELETE COMPETITION?'),
        content: Text(
          '${item['name']} ကို ဖျက်မှာ သေချာပါသလား?',
          style: const TextStyle(color: pale),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(d, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
            ),
            child: const Text('DELETE'),
          ),
        ],
      ),
    );

    if (yes != true) return;

    final store = AppStore.instance;
    setState(() => saving = true);
    try {
      store.competitions.removeWhere((e) => e['id'] == item['id']);
      await store.saveCompetitions();
      if (mounted) showMessage(context, 'ဖျက်ပြီးပါပြီ။');
    } catch (e) {
      if (mounted) showMessage(context, 'ဖျက်မရပါ: $e');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = AppStore.instance;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Competition Management'),
        actions: [
          IconButton(
            onPressed: saving ? null : () => editCompetition(),
            icon: const Icon(Icons.add_circle, color: green),
            tooltip: 'Add Competition',
          ),
        ],
      ),
      body: AnimatedBuilder(
        animation: store,
        builder: (context, _) {
          final list = [...store.competitions];
          list.sort((a, b) {
            final ar = (a['rank'] as num?)?.toInt() ?? 999;
            final br = (b['rank'] as num?)?.toInt() ?? 999;
            return ar.compareTo(br);
          });

          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              const Text(
                'League / Cup / International ပြိုင်ပွဲများကို စီမံပါ။',
                style: TextStyle(color: Colors.white60),
              ),
              const SizedBox(height: 12),
              if (list.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(25),
                  child: Text(
                    'Competition မရှိသေးပါ။ + ကိုနှိပ်ပြီး ထည့်ပါ။',
                    textAlign: TextAlign.center,
                  ),
                ),
              ...list.map((item) => Card(
                color: panel,
                child: ListTile(
                  title: Text(
                    item['name']?.toString() ?? '',
                    style: const TextStyle(
                      color: pale,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  subtitle: Text(
                    '${item['country'] ?? ''} • '
                    '${item['category'] ?? 'League'} • '
                    'Rank ${item['rank'] ?? 99}\n'
                    '${item['active'] == false ? 'Hidden' : 'Active'}'
                    '${item['topFive'] == true ? ' • Top 5' : ''}',
                    style: const TextStyle(
                      color: Colors.white60,
                      fontSize: 11,
                    ),
                  ),
                  isThreeLine: true,
                  trailing: PopupMenuButton<String>(
                    onSelected: (v) {
                      if (v == 'edit') {
                        editCompetition(old: item);
                      } else if (v == 'delete') {
                        deleteCompetition(item);
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'edit',
                        child: Text('Edit'),
                      ),
                      PopupMenuItem(
                        value: 'delete',
                        child: Text('Delete'),
                      ),
                    ],
                  ),
                ),
              )),
              const SizedBox(height: 12),
              const Text(
                'မှတ်ချက် - ဒီစာရင်းက Competition အမည်နှင့် စီစဉ်ပုံအတွက်ဖြစ်ပြီး ပွဲစဉ်အသစ်များကို API သို့မဟုတ် Top Match Management မှ နောက်အဆင့်တွင် ချိတ်ဆက်ပါမည်။',
                style: TextStyle(
                  color: Colors.orangeAccent,
                  fontSize: 11,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
).hasMatch(bet) || !RegExp(r'^\d{3}
    final parts = value.trim().split(' ');
    final hm = parts[0].split(':');
    var hour = int.parse(hm[0]);
    final minute = int.parse(hm[1]);
    final period = parts.length > 1 ? parts[1].toUpperCase() : '';
    if (period == 'PM' && hour != 12) hour += 12;
    if (period == 'AM' && hour == 12) hour = 0;
    return hour * 60 + minute;
  } catch (_) {
    return 99999;
  }
}

class AppStore extends ChangeNotifier {
  AppStore._();
  static final instance = AppStore._();

  double balance = 1000;
  bool english = false;
  String slipType = 'Single';
  bool sortByTime = false;

  final List<Map<String, dynamic>> slip = [];
  final List<Map<String, dynamic>> betHistory = [];
  List<Map<String, dynamic>> announcements = [];
  List<Map<String, dynamic>> competitions = [];
  List<Map<String, dynamic>> agents = [];
  String? lastBetError;

  Map<String, dynamic>? get currentAgent {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return null;
    for (final agent in agents) {
      if (agent['uid']?.toString() == uid) return agent;
    }
    return null;
  }

  final List<Map<String, dynamic>> matches = [
    {
      'id': 'm1',
      'league': 'England - Premier League',
      'time': '7:30 PM',
      'home': 'Chelsea',
      'away': 'Aston Villa',
      'handicapTeam': 'Aston Villa',
      'handicap': 'L-80',
      'overUnder': '2-100'
    },
    {
      'id': 'm2',
      'league': 'Spain - La Liga',
      'time': '8:00 PM',
      'home': 'Real Madrid',
      'away': 'Barcelona',
      'handicapTeam': 'Real Madrid',
      'handicap': '1+80',
      'overUnder': '3+50'
    },
    {
      'id': 'm3',
      'league': 'Italy - Serie A',
      'time': '9:00 PM',
      'home': 'Inter Milan',
      'away': 'AC Milan',
      'handicapTeam': 'Inter Milan',
      'handicap': 'L-50',
      'overUnder': '2-50'
    },
    {
      'id': 'm4',
      'league': 'Germany - Bundesliga',
      'time': '10:00 PM',
      'home': 'Bayern Munich',
      'away': 'Dortmund',
      'handicapTeam': 'Bayern Munich',
      'handicap': '1-80',
      'overUnder': '3-50'
    },
    {
      'id': 'm5',
      'league': 'France - Ligue 1',
      'time': '10:30 PM',
      'home': 'PSG',
      'away': 'Marseille',
      'handicapTeam': 'PSG',
      'handicap': '1+50',
      'overUnder': '3+80'
    },
  ];

  bool get isOwner =>
      FirebaseAuth.instance.currentUser?.uid == adminUid;

  List<String> get leagueNames {
    final names = <String>{};
    for (final m in matches) {
      names.add(m['league'].toString());
    }
    for (final c in competitions) {
      if (c['active'] != false) {
        names.add(c['name'].toString());
      }
    }
    return names.toList();
  }

  int rankOf(String name) {
    for (final c in competitions) {
      if (c['name'] == name) {
        return (c['rank'] as num?)?.toInt() ?? 999;
      }
    }
    final defaults = [
      'England - Premier League',
      'Spain - La Liga',
      'Italy - Serie A',
      'Germany - Bundesliga',
      'France - Ligue 1',
    ];
    final index = defaults.indexOf(name);
    return index < 0 ? 999 : index + 1;
  }

  bool isTopFive(String name) => rankOf(name) <= 5;

  bool pointsAccountLoaded = false;
  String? pointsAccountListeningUid;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
      pointsAccountSubscription;
  String? agentsListeningUid;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>?
      agentsCollectionSubscription;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
      ownAgentSubscription;
  String? pointsAccountError;

  Future<void> loadPointsAccount() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    try {
      if (pointsAccountListeningUid != user.uid) {
        await pointsAccountSubscription?.cancel();
        pointsAccountSubscription = null;
        pointsAccountListeningUid = user.uid;
        pointsAccountLoaded = false;
        balance = 0;
        pointsAccountError = null;
        notifyListeners();
      }

      if (isOwner) {
        await pointsAccountSubscription?.cancel();
        pointsAccountSubscription = null;
        balance = 0;
        pointsAccountLoaded = true;
        pointsAccountError = null;
        notifyListeners();
        return;
      }

      final accountRef = FirebaseFirestore.instance
          .collection('pointsAccounts').doc(user.uid);
      final snapshot = await accountRef.get();
      if (FirebaseAuth.instance.currentUser?.uid != user.uid ||
          pointsAccountListeningUid != user.uid) return;

      balance = snapshot.exists
          ? ((snapshot.data()?['balance'] as num?)?.toDouble() ?? 0)
          : 0;
      pointsAccountLoaded = true;
      pointsAccountError = snapshot.exists
          ? null
          : 'Demo Points Account မရှိသေးပါ။ Agent ထံမှ Points လက်ခံပြီးမှ အသုံးပြုနိုင်ပါသည်။';

      if (pointsAccountSubscription == null) {
        pointsAccountSubscription = accountRef.snapshots().listen((liveSnapshot) {
          if (FirebaseAuth.instance.currentUser?.uid != user.uid ||
              pointsAccountListeningUid != user.uid) return;
          balance = liveSnapshot.exists
              ? ((liveSnapshot.data()?['balance'] as num?)?.toDouble() ?? 0)
              : 0;
          pointsAccountError = liveSnapshot.exists
              ? null
              : 'Demo Points Account မရှိသေးပါ။ Agent ထံမှ Points လက်ခံပြီးမှ အသုံးပြုနိုင်ပါသည်။';
          pointsAccountLoaded = true;
          notifyListeners();
        }, onError: (Object error) {
          if (FirebaseAuth.instance.currentUser?.uid != user.uid ||
              pointsAccountListeningUid != user.uid) return;
          pointsAccountError = 'Demo Points လက်ကျန် Update မရပါ။';
          debugPrint('Points account listener: $error');
          notifyListeners();
        });
      }
      notifyListeners();
    } catch (e) {
      if (FirebaseAuth.instance.currentUser?.uid == user.uid) {
        pointsAccountLoaded = false;
        pointsAccountError = 'Demo Points လက်ကျန် ဖတ်မရပါ။ Internet / Firestore Rules စစ်ဆေးပါ။';
        debugPrint('Points account load: $e');
        notifyListeners();
      }
      rethrow;
    }
  }

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    balance = 0;
    pointsAccountLoaded = false;
    english = p.getBool('english') ?? false;

    final saved = p.getString('betHistory');
    if (saved != null) {
      try {
        final data = jsonDecode(saved);
        if (data is List) {
          betHistory.addAll(
            data.map((e) => Map<String, dynamic>.from(e)),
          );
        }
      } catch (e) {
        debugPrint('History load: $e');
      }
    }

    try {
      final ref = FirebaseFirestore.instance
          .collection('app_config')
          .doc('main');

      final snapshot = await ref.get();
      final data = snapshot.data() ?? {};

      if (data['announcements'] is List) {
        announcements = List<Map<String, dynamic>>.from(
          (data['announcements'] as List)
              .map((e) => Map<String, dynamic>.from(e)),
        );
      }

      if (data['competitions'] is List) {
        competitions = List<Map<String, dynamic>>.from(
          (data['competitions'] as List)
              .map((e) => Map<String, dynamic>.from(e)),
        );
      }

      if (isOwner && data['agents'] is List) {
        await migrateLegacyAgents(data['agents'] as List);
      }
      await loadPrivateAgents();
      ref.snapshots().listen((s) {
        if (!s.exists) return;
        final d = s.data() ?? {};

        if (d['announcements'] is List) {
          announcements = List<Map<String, dynamic>>.from(
            (d['announcements'] as List)
                .map((e) => Map<String, dynamic>.from(e)),
          );
        }

        if (d['competitions'] is List) {
          competitions = List<Map<String, dynamic>>.from(
            (d['competitions'] as List)
                .map((e) => Map<String, dynamic>.from(e)),
          );
        }

        notifyListeners();
      });
    } catch (e) {
      debugPrint('Firestore load: $e');
    }

    notifyListeners();
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    // Demo Points are Firestore-authoritative; only preferences/history stay local.
    await p.setBool('english', english);
    await p.setString('betHistory', jsonEncode(betHistory));
  }

  Future<void> saveCompetitions() async {
    await FirebaseFirestore.instance
        .collection('app_config')
        .doc('main')
        .set({'competitions': competitions}, SetOptions(merge: true));
    notifyListeners();
  }

  Future<void> migrateLegacyAgents(List legacyAgents) async {
    final db = FirebaseFirestore.instance;
    final batch = db.batch();
    final usedCodes = <String>{};

    for (final item in legacyAgents) {
      if (item is! Map) continue;
      final agent = Map<String, dynamic>.from(item);
      final uid = agent['uid']?.toString() ?? '';
      if (uid.isEmpty) continue;

      var code = agent['agentCode']?.toString() ?? '';
      if (code.length != 6 || int.tryParse(code) == null || usedCodes.contains(code)) {
        do {
          code = (100000 + Random.secure().nextInt(900000)).toString();
        } while (usedCodes.contains(code));
      }
      usedCodes.add(code);
      agent['agentCode'] = code;

      batch.set(db.collection('agents').doc(uid), agent);
      batch.set(db.collection('agentCodes').doc(code), {
        'uid': uid,
        'name': agent['name']?.toString() ?? '',
        'phone': agent['phone']?.toString() ?? '',
        'minLimit': agent['minLimit'] ?? 0,
        'maxLimit': agent['maxLimit'] ?? 0,
        'active': agent['active'] != false,
        'bettingEnabled': agent['bettingEnabled'] != false,
      });
    }

    batch.set(
      db.collection('app_config').doc('main'),
      {'agents': FieldValue.delete()},
      SetOptions(merge: true),
    );
    await batch.commit();
  }

  Future<void> loadPrivateAgents() async {
    final db = FirebaseFirestore.instance;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    final owner = isOwner;

    if (agentsListeningUid != user.uid) {
      await agentsCollectionSubscription?.cancel();
      await ownAgentSubscription?.cancel();
      agentsCollectionSubscription = null;
      ownAgentSubscription = null;
      agentsListeningUid = user.uid;
      agents = [];
      notifyListeners();
    }

    bool isCurrentLoad() =>
        FirebaseAuth.instance.currentUser?.uid == user.uid &&
        agentsListeningUid == user.uid;

    try {
      QuerySnapshot<Map<String, dynamic>>? result;
      if (owner) {
        final configSnapshot =
            await db.collection('app_config').doc('main').get();
        if (!isCurrentLoad()) return;
        final legacyAgents = configSnapshot.data()?['agents'];
        if (legacyAgents is List && legacyAgents.isNotEmpty) {
          await migrateLegacyAgents(legacyAgents);
          if (!isCurrentLoad()) return;
        }
        result = await db.collection('agents').get();
      } else {
        final own = await db.collection('agents').doc(user.uid).get();
        if (!isCurrentLoad()) return;
        agents = own.exists ? [own.data()!] : [];
        notifyListeners();
      }

      if (!isCurrentLoad()) return;
      if (result != null) {
        agents = result.docs.map((doc) => doc.data()).toList();
        agents.sort((a, b) =>
            (a['name'] ?? '').toString().compareTo((b['name'] ?? '').toString()));

        // Upgrade existing lookup documents with current Owner-set limit ceilings.
        final codeBatch = db.batch();
        var codeUpdates = 0;
        for (final agent in agents) {
          final code = agent['agentCode']?.toString() ?? '';
          final uid = agent['uid']?.toString() ?? '';
          if (code.length != 6 || uid.isEmpty) continue;
          codeBatch.set(db.collection('agentCodes').doc(code), {
            'uid': uid,
            'name': agent['name']?.toString() ?? '',
            'minLimit': agent['minLimit'] ?? 0,
            'maxLimit': agent['maxLimit'] ?? 0,
            'active': agent['active'] != false,
            'bettingEnabled': agent['bettingEnabled'] != false,
          });
          codeUpdates++;
        }
        if (codeUpdates > 0) await codeBatch.commit();
        if (!isCurrentLoad()) return;
        notifyListeners();
      }

      if (!isCurrentLoad()) return;
      if (owner) {
        if (agentsCollectionSubscription == null) {
          agentsCollectionSubscription =
              db.collection('agents').snapshots().listen((snapshot) {
            if (!isCurrentLoad() || !isOwner) return;
            agents = snapshot.docs.map((doc) => doc.data()).toList();
            agents.sort((a, b) =>
                (a['name'] ?? '').toString().compareTo((b['name'] ?? '').toString()));
            notifyListeners();
          });
        }
      } else if (ownAgentSubscription == null) {
        ownAgentSubscription =
            db.collection('agents').doc(user.uid).snapshots().listen((snapshot) {
          if (!isCurrentLoad() || isOwner) return;
          agents = snapshot.exists ? [snapshot.data()!] : [];
          notifyListeners();
        });
      }
    } catch (e) {
      if (isCurrentLoad()) {
        debugPrint('Private Agent load: $e');
      }
    }
  }

  Future<void> saveAgents() async {
    final db = FirebaseFirestore.instance;
    final batch = db.batch();

    for (final agent in agents) {
      final uid = agent['uid']?.toString() ?? '';
      final code = agent['agentCode']?.toString() ?? '';
      if (uid.isEmpty || code.length != 6) {
        throw StateError('Agent UID သို့မဟုတ် Agent Code မမှန်ပါ။');
      }

      batch.set(db.collection('agents').doc(uid), agent);
      batch.set(db.collection('agentCodes').doc(code), {
        'uid': uid,
        'name': agent['name']?.toString() ?? '',
        'phone': agent['phone']?.toString() ?? '',
        'minLimit': agent['minLimit'] ?? 0,
        'maxLimit': agent['maxLimit'] ?? 0,
        'active': agent['active'] != false,
        'bettingEnabled': agent['bettingEnabled'] != false,
      });
    }

    batch.set(
      db.collection('app_config').doc('main'),
      {'agents': FieldValue.delete()},
      SetOptions(merge: true),
    );
    await batch.commit();
    notifyListeners();
  }

  Map<String, dynamic>? pickFor(String id) {
    for (final p in slip) {
      if (p['matchId'] == id) return p;
    }
    return null;
  }

  void addPick({
    required String matchId,
    required String match,
    required String team,
    required String odds,
    required String type,
  }) {
    final existing = pickFor(matchId);

    if (existing != null &&
        existing['team'] == team &&
        existing['odds'] == odds &&
        existing['type'] == type) {
      slip.removeWhere((p) => p['matchId'] == matchId);
    } else {
      if (slipType == 'Parley' &&
          existing == null &&
          slip.length >= 6) return;

      slip.removeWhere((p) => p['matchId'] == matchId);
      slip.add({
        'matchId': matchId,
        'match': match,
        'team': team,
        'odds': odds,
        'type': type,
        'amount': 0.0,
      });
    }
    notifyListeners();
  }

  void removePick(String id) {
    slip.removeWhere((p) => p['matchId'] == id);
    notifyListeners();
  }

  void clearSlip() {
    slip.clear();
    notifyListeners();
  }

  void setSlipType(String type) {
    slipType = type;
    notifyListeners();
  }

  void changeAmount(String id, double amount) {
    final p = pickFor(id);
    if (p == null) return;
    p['amount'] = amount;
    notifyListeners();
  }

  double get totalAmount => slip.fold<double>(
    0,
    (sum, p) => sum + ((p['amount'] ?? 0) as num).toDouble(),
  );

  Future<bool> confirmBet(double stake, {String? singleMatchId}) async {
    lastBetError = null;
    final signedInUser = FirebaseAuth.instance.currentUser;
    if (signedInUser == null || isOwner || appRole == 'owner') {
      lastBetError = 'Owner အကောင့်တွင် Betting လုပ်ခွင့်မရှိပါ။';
      return false;
    }
    if (!pointsAccountLoaded) {
      try {
        await loadPointsAccount();
      } catch (_) {
        lastBetError = pointsAccountError ?? 'Demo Points လက်ကျန် ဖတ်မရပါ။';
        return false;
      }
    }
    final betPicks = slipType == 'Single' && singleMatchId != null
        ? slip.where((p) => p['matchId'] == singleMatchId).toList()
        : slip;
    if (slip.isEmpty || betPicks.isEmpty ||
        (slipType == 'Single' && singleMatchId == null) ||
        stake <= 0 || stake > balance) {
      lastBetError = 'Bet ပမာဏ သို့မဟုတ် ရွေးချယ်ထားသောပွဲကို စစ်ဆေးပါ။';
      return false;
    }

    Map<String, dynamic>? agent = currentAgent;
    if (agent != null) {
      final freshAgent = await FirebaseFirestore.instance.collection('agents').doc(signedInUser.uid).get();
      final agentData = freshAgent.data();
      if (!freshAgent.exists || agentData == null || agentData['active'] != true) {
        lastBetError = 'Agent အကောင့်သည် Active မဖြစ်ပါ။';
        return false;
      }
      agent = agentData;
      if (agentData['bettingEnabled'] == false) { lastBetError = 'Owner က Agent Betting ခွင့်ကို ပိတ်ထားပါသည်။'; return false; }
      final minLimit = (agentData['minLimit'] as num?)?.toDouble() ?? 0;
      final maxLimit = (agentData['maxLimit'] as num?)?.toDouble() ?? 0;
      if (stake < minLimit || stake > maxLimit) {
        lastBetError = 'Agent Bet Limit သည် $minLimit မှ $maxLimit အတွင်း ဖြစ်ရပါမည်။';
        return false;
      }
    }

    String agentIdAtPlacement = '';
    String agentNameAtPlacement = '';
    String accountDisplayName = 'Account';
    try {
      final profileSnapshot = await FirebaseFirestore.instance
          .collection('userProfiles').doc(signedInUser.uid).get();
      final profile = profileSnapshot.data();
      accountDisplayName = profile?['displayName']?.toString()
          ?? agent?['name']?.toString() ?? 'Account';
      if (agent == null && (profile == null || profile['role'] != 'user' || profile['isActive'] == false || profile['bettingEnabled'] == false)) {
        lastBetError = 'User အကောင့်တွင် Betting လုပ်ခွင့်မရှိပါ။'; return false;
      }
      final assignedAgentId = profile?['agentId']?.toString() ?? '';
      if (assignedAgentId.isNotEmpty) {
        final code = profile?['agentCode']?.toString() ?? '';
        final codeSnapshot = code.isEmpty ? null : await FirebaseFirestore.instance
            .collection('agentCodes').doc(code).get();
        final linked = codeSnapshot?.data();
        if (codeSnapshot == null || !codeSnapshot.exists ||
            linked?['uid'] != assignedAgentId || linked?['active'] != true || linked?['bettingEnabled'] == false) {
          lastBetError = 'ချိတ်ဆက်ထားသော Agent သည် Active မဖြစ်တော့ပါ။';
          return false;
        }
        final minLimit = (profile?['minBetLimit'] as num?)?.toDouble() ?? 0;
        final maxLimit = (profile?['maxBetLimit'] as num?)?.toDouble() ?? 0;
        final agentMin = (linked?['minLimit'] as num?)?.toDouble() ?? 0;
        final agentMax = (linked?['maxLimit'] as num?)?.toDouble() ?? 0;
        if (maxLimit <= 0 || stake < minLimit || stake > maxLimit ||
            stake < agentMin || stake > agentMax) {
          lastBetError = maxLimit <= 0
              ? 'Agent မှ User Bet Limit မသတ်မှတ်ရသေးပါ။'
              : 'User Bet Limit သည် $minLimit မှ $maxLimit အတွင်း ဖြစ်ရပါမည်။';
          return false;
        }
        agentIdAtPlacement = assignedAgentId;
        agentNameAtPlacement = profile?['agentName']?.toString() ?? '';
      } else if (agent != null) {
        agentIdAtPlacement = signedInUser.uid;
        agentNameAtPlacement = agent['name']?.toString() ?? '';
      }
    } catch (e) {
      debugPrint('Bet Agent attribution read: $e');
      lastBetError = 'User / Agent Limit စစ်ဆေးမရပါ။ Internet / Firestore Rules စစ်ဆေးပါ။';
      return false;
    }

    final selections = betPicks.map((p) => <String, dynamic>{
      'matchId': p['matchId'], 'match': p['match'], 'team': p['team'],
      'odds': p['odds'], 'type': p['type'],
      'amount': slipType == 'Single' ? p['amount'] : stake,
    }).toList();
    final record = <String, dynamic>{
      'userId': signedInUser.uid,
      'userName': accountDisplayName,
      'betType': slipType, 'type': slipType, 'stake': stake,
      'agentIdAtPlacement': agentIdAtPlacement,
      'agentNameAtPlacement': agentNameAtPlacement,
      'selections': selections, 'status': 'pending',
      'createdAt': DateTime.now().toIso8601String(),
    };

    try {
      final db = FirebaseFirestore.instance;
      final accountRef = db.collection('pointsAccounts').doc(signedInUser.uid);
      final betRef = db.collection('betRecords').doc();
      final txRef = db.collection('pointsTransactions').doc();
      var updatedBalance = 0.0;
      await db.runTransaction((transaction) async {
        final accountSnapshot = await transaction.get(accountRef);
        if (!accountSnapshot.exists) {
          throw StateError('Demo Points Account မရှိသေးပါ။ Agent ထံမှ Points လက်ခံပါ။');
        }
        final account = accountSnapshot.data()!;
        final before = (account['balance'] as num?)?.toDouble() ?? 0;
        if (before < stake) throw StateError('Demo Points မလုံလောက်ပါ။');
        if (account['role'] != 'user' && account['role'] != 'agent') {
          throw StateError('Demo Points Account အမျိုးအစား မမှန်ပါ။');
        }
        updatedBalance = before - stake;
        transaction.update(accountRef, {
          'balance': updatedBalance,
          'updatedAt': FieldValue.serverTimestamp(),
          'lastTransactionId': txRef.id,
        });
        transaction.set(betRef, {
          ...record,
          'createdAt': FieldValue.serverTimestamp(),
          'pointsTransactionId': txRef.id,
        });
        transaction.set(txRef, {
          'type': 'bet', 'actorUid': signedInUser.uid,
          'senderUid': signedInUser.uid, 'receiverUid': '',
          'senderName': accountDisplayName,
          'receiverName': '', 'userId': signedInUser.uid,
          'agentId': agentIdAtPlacement, 'amount': stake,
          'senderBefore': before, 'senderAfter': updatedBalance,
          'receiverBefore': 0, 'receiverAfter': 0,
          'balanceBefore': before, 'balanceAfter': updatedBalance,
          'betType': slipType,
          'selections': selections,
          'betRecordId': betRef.id,
          'createdAt': FieldValue.serverTimestamp(),
        });
      });

      balance = updatedBalance;
      pointsAccountLoaded = true;
      betHistory.insert(0, record);
      try {
        await save();
      } catch (e) {
        debugPrint('Local bet history cache save: $e');
      }
      slip.clear();
      notifyListeners();
      return true;
    } catch (e) {
      lastBetError = e is StateError
          ? e.message
          : 'Bet သိမ်းမရပါ။ Internet / Firestore Rules ကို စစ်ဆေးပါ။';
      debugPrint('Firestore bet transaction: $e');
      return false;
    }
  }


  void toggleLanguage() {
    english = !english;
    save();
    notifyListeners();
  }
}

// APP
class GreatApp extends StatelessWidget {
  const GreatApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: appRole == 'owner' ? 'Great Owner' : appRole == 'agent' ? 'Great Agent' : 'Great User',
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: navy,
        primaryColor: green,
        colorScheme: const ColorScheme.dark(
          primary: green,
          secondary: green,
          surface: panel,
        ),
        useMaterial3: true,
      ),
      home: const AuthGate(),
    );
  }
}

// LOGIN GATE
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  String? _checkingUid;
  Future<bool>? _roleCheck;

  Future<bool> _checkRole(User user) {
    if (_checkingUid != user.uid || _roleCheck == null) {
      _checkingUid = user.uid;
      _roleCheck = _accountMatchesAppRole(user).timeout(
        const Duration(seconds: 15),
        onTimeout: () => throw TimeoutException(
          'အကောင့်အခန်းကဏ္ဍ စစ်ဆေးချိန်ကြာမြင့်နေပါသည်။ Internet နှင့် Firestore ချိတ်ဆက်မှုကို စစ်ဆေးပါ။',
        ),
      );
    }
    return _roleCheck!;
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator(color: green)),
          );
        }

        final user = snapshot.data;
        if (user == null) {
          _checkingUid = null;
          _roleCheck = null;
          return const UserLoginPage();
        }

        return FutureBuilder<bool>(
          future: _checkRole(user),
          builder: (context, roleSnapshot) {
            if (roleSnapshot.connectionState == ConnectionState.waiting) {
              return const Scaffold(
                body: Center(child: CircularProgressIndicator(color: green)),
              );
            }
            if (roleSnapshot.hasError) {
              final error = roleSnapshot.error;
              var message = 'အကောင့်အချက်အလက် စစ်ဆေးမရပါ။';
              if (error is FirebaseException) {
                if (error.code == 'permission-denied') {
                  message = 'Firestore ခွင့်ပြုချက် မရှိပါ။ Firebase Console မှ Firestore Rules ကို Publish လုပ်ထားခြင်း ရှိ၊ မရှိ စစ်ဆေးပါ။';
                } else if (error.code == 'unavailable' ||
                    error.code == 'deadline-exceeded') {
                  message = 'Firebase ချိတ်ဆက်မှု မရပါ။ Internet ပြန်စစ်ပြီး ထပ်ကြိုးစားပါ။';
                } else {
                  message = 'Firebase အမှား (' + error.code + '): ' + (error.message ?? '');
                }
              } else if (error is TimeoutException) {
                message = error.message ?? message;
              }
              return RoleCheckErrorPage(
                message: message,
                onRetry: () => setState(() => _roleCheck = _accountMatchesAppRole(user).timeout(
                  const Duration(seconds: 15),
                )),
                onLogout: () => FirebaseAuth.instance.signOut(),
              );
            }
            if (roleSnapshot.data != true) {
              final retryRoleCheck = () {
                setState(() {
                  _checkingUid = null;
                  _roleCheck = null;
                });
              };
              if (appRole == 'user') {
                return UserProfileRecoveryPage(
                  user: user,
                  onCompleted: retryRoleCheck,
                  onLogout: () => FirebaseAuth.instance.signOut(),
                );
              }
              return RoleMismatchPage(user: user, onRetry: retryRoleCheck);
            }
            return const MainShell();
          },
        );
      },
    );
  }
}

Future<bool> _accountMatchesAppRole(User user) async {
  if (appRole == 'owner') return user.uid == adminUid;
  if (user.uid == adminUid) return false;
  if (appRole == 'agent') {
    final d = await FirebaseFirestore.instance
        .collection('agents')
        .doc(user.uid)
        .get()
        .timeout(const Duration(seconds: 12));
    return d.exists && d.data()?['active'] == true;
  }
  final d = await FirebaseFirestore.instance
      .collection('userProfiles')
      .doc(user.uid)
      .get()
      .timeout(const Duration(seconds: 12));
  return d.exists && d.data()?['role'] == 'user';
}

class RoleCheckErrorPage extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  final VoidCallback onLogout;

  const RoleCheckErrorPage({
    super.key,
    required this.message,
    required this.onRetry,
    required this.onLogout,
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, color: Colors.orangeAccent, size: 42),
              const SizedBox(height: 16),
              const Text('အကောင့်ဝင်ပြီးပါပြီ။ Agent ခွင့်ပြုချက်စစ်ဆေးရာတွင် ပြဿနာရှိနေပါသည်။',
                textAlign: TextAlign.center,
                style: TextStyle(color: pale, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              Text(message, textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70)),
              const SizedBox(height: 20),
              ElevatedButton(onPressed: onRetry, child: const Text('ပြန်စစ်မည်')),
              TextButton(onPressed: onLogout, child: const Text('LOG OUT')),
            ],
          ),
        ),
      ),
    ),
  );
}

// Self-service repair for an authenticated User whose Firestore profile is missing.
class UserProfileRecoveryPage extends StatefulWidget {
  final User user;
  final VoidCallback onCompleted;
  final VoidCallback onLogout;

  const UserProfileRecoveryPage({
    super.key,
    required this.user,
    required this.onCompleted,
    required this.onLogout,
  });

  @override
  State<UserProfileRecoveryPage> createState() => _UserProfileRecoveryPageState();
}

class _UserProfileRecoveryPageState extends State<UserProfileRecoveryPage> {
  final agentCode = TextEditingController();
  bool loading = false;
  String? errorText;

  @override
  void dispose() {
    agentCode.dispose();
    super.dispose();
  }

  Future<void> linkProfile() async {
    final code = agentCode.text.trim();
    if (code.length != 6 || int.tryParse(code) == null) {
      setState(() => errorText = 'Agent Code ဂဏန်း ၆ လုံး ထည့်ပါ။');
      return;
    }
    if (FirebaseAuth.instance.currentUser?.uid != widget.user.uid) {
      setState(() => errorText = 'Login အကောင့် ပြောင်းလဲသွားပါသည်။ ပြန်ဝင်ပါ။');
      return;
    }

    setState(() {
      loading = true;
      errorText = null;
    });

    try {
      final db = FirebaseFirestore.instance;
      final profileRef = db.collection('userProfiles').doc(widget.user.uid);
      final existingProfile = await profileRef.get();
      if (existingProfile.exists) {
        throw StateError('ဒီအကောင့်အတွက် Profile ရှိပြီးသားဖြစ်နေပါသည်။ Agent သို့ Owner ထံ ဆက်သွယ်ပါ။');
      }

      final codeSnapshot = await db.collection('agentCodes').doc(code).get();
      final codeData = codeSnapshot.data();
      if (!codeSnapshot.exists ||
          codeData == null ||
          codeData['active'] != true ||
          (codeData['uid']?.toString() ?? '').isEmpty) {
        throw StateError('Agent Code မမှန်ပါ သို့မဟုတ် Agent အသုံးပြုခွင့် ပိတ်ထားပါသည်။');
      }

      final agentUid = codeData['uid'].toString();
      final minLimit = (codeData['minLimit'] as num?)?.toDouble() ?? -1;
      final maxLimit = (codeData['maxLimit'] as num?)?.toDouble() ?? -1;
      if (minLimit < 0 || maxLimit <= 0 || minLimit > maxLimit) {
        throw StateError('Agent Bet Limit အချက်အလက် မမှန်ပါ။ Agent ထံ ဆက်သွယ်ပါ။');
      }

      final email = widget.user.email ?? '';
      final emailLocal = email.contains('@') ? email.split('@').first : '';
      final phoneNumber = normalizePhone(emailLocal);
      final now = DateTime.now().toUtc().toIso8601String();
      final profile = <String, dynamic>{
        'uid': widget.user.uid,
        'displayName': (widget.user.displayName ?? '').trim().isEmpty
            ? 'User'
            : widget.user.displayName!.trim(),
        'role': 'user',
        'agentId': agentUid,
        'agentName': codeData['name']?.toString() ?? '',
        'agentCode': code,
        'minBetLimit': minLimit,
        'maxBetLimit': maxLimit,
        'isActive': true,
        'bettingEnabled': true,
        'is3DEnabled': true,
        'createdAt': now,
        'updatedAt': now,
      };
      if (phoneNumber.isNotEmpty) profile['phone'] = phoneNumber;

      await profileRef.set(profile);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Agent နှင့် ချိတ်ဆက်ပြီးပါပြီ။ Home Page ဝင်နေပါသည်။')),
      );
      widget.onCompleted();
    } on FirebaseException catch (e) {
      if (mounted) {
        setState(() => errorText = e.code == 'permission-denied'
            ? 'Profile ဖန်တီးခွင့် မရှိပါ။ လက်ရှိ Firestore Rules ကို Publish လုပ်ထားခြင်း ရှိ၊ မရှိ စစ်ဆေးပါ။'
            : 'Firebase အမှား: ${e.message ?? e.code}');
      }
    } catch (e) {
      if (mounted) {
        final message = e is StateError ? e.message.toString() : e.toString();
        setState(() => errorText = message);
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(Icons.link, color: green, size: 48),
                  const SizedBox(height: 16),
                  const Text(
                    'USER ACCOUNT ချိတ်ဆက်ရန်',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: green, fontSize: 21, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'ဒီ Login အကောင့်အတွက် User Profile မတွေ့သေးပါ။ မိမိကို ဖန်တီးပေးထားသော Agent ရဲ့ ၆ လုံးပါ Agent Code ကို ထည့်ပါ။',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white70),
                  ),
                  const SizedBox(height: 18),
                  TextField(
                    controller: agentCode,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    textAlign: TextAlign.center,
                    decoration: const InputDecoration(
                      labelText: 'Agent Code',
                      hintText: 'ဥပမာ 606924',
                      filled: true,
                      fillColor: panel,
                      counterText: '',
                    ),
                  ),
                  if (errorText != null) ...[
                    const SizedBox(height: 12),
                    Text(errorText!, textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.orangeAccent)),
                  ],
                  const SizedBox(height: 18),
                  ElevatedButton(
                    onPressed: loading ? null : linkProfile,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: green,
                      foregroundColor: navy,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    child: loading
                        ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('AGENT နှင့် ချိတ်ဆက်မည်'),
                  ),
                  TextButton(
                    onPressed: loading ? null : widget.onLogout,
                    child: const Text('LOG OUT'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class RoleMismatchPage extends StatelessWidget {
  final User user;
  final VoidCallback onRetry;

  const RoleMismatchPage({
    super.key,
    required this.user,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final agentDoc = FirebaseFirestore.instance
        .collection('agents')
        .doc(user.uid)
        .get();

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.no_accounts_outlined,
                    color: Colors.orangeAccent, size: 42),
                const SizedBox(height: 16),
                const Text(
                  'ဒီ App အတွက် ခွင့်ပြုထားသော Account မဟုတ်ပါ။',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: pale, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 18),
                Text('App Role: $appRole',
                    style: const TextStyle(color: Colors.white70)),
                const SizedBox(height: 8),
                SelectableText('Login UID: ${user.uid}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70)),
                const SizedBox(height: 16),
                if (appRole == 'agent')
                  FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                    future: agentDoc,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return const CircularProgressIndicator();
                      }
                      if (snapshot.hasError) {
                        return Text(
                          'Agent Document ဖတ်မရပါ: ${snapshot.error}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.orangeAccent),
                        );
                      }
                      final exists = snapshot.data?.exists ?? false;
                      final data = snapshot.data?.data();
                      final active = data?['active'];
                      return Column(
                        children: [
                          Text('agents/${user.uid} ရှိ/မရှိ: ${exists ? "ရှိသည်" : "မရှိပါ"}',
                              style: const TextStyle(color: Colors.white70)),
                          const SizedBox(height: 6),
                          Text('active: ${active ?? "မတွေ့ပါ"} (${active.runtimeType})',
                              style: const TextStyle(color: Colors.white70)),
                          const SizedBox(height: 6),
                          Text('Document UID Field: ${data?['uid'] ?? "မတွေ့ပါ"}',
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white70)),
                        ],
                      );
                    },
                  ),
                const SizedBox(height: 22),
                ElevatedButton(
                  onPressed: onRetry,
                  child: const Text('ပြန်စစ်မည်'),
                ),
                TextButton(
                  onPressed: () => FirebaseAuth.instance.signOut(),
                  child: const Text('LOG OUT'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// USER LOGIN / REGISTER
class UserLoginPage extends StatefulWidget {
  const UserLoginPage({super.key});

  @override
  State<UserLoginPage> createState() => _UserLoginPageState();
}

class _UserLoginPageState extends State<UserLoginPage> {
  final phone = TextEditingController();
  final password = TextEditingController();
  final displayName = TextEditingController();
  final agentCode = TextEditingController();

  bool registerMode = false;
  bool loading = false;
  bool hidePassword = true;

  @override
  void dispose() {
    phone.dispose();
    password.dispose();
    displayName.dispose();
    agentCode.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    final entered = phone.text.trim();
    final pass = password.text;

    if (entered.isEmpty) {
      showMessage(
        context,
        registerMode
            ? 'ဖုန်းနံပါတ် ထည့်ပါ။'
            : 'ဖုန်းနံပါတ် သို့မဟုတ် Owner Email ထည့်ပါ။',
      );
      return;
    }

    if (pass.length < 6) {
      showMessage(context, 'Password အနည်းဆုံး ၆ လုံး ထည့်ပါ။');
      return;
    }

    final name = displayName.text.trim();
    final code = agentCode.text.trim();
    if (registerMode && name.isEmpty) {
      showMessage(context, 'အမည် ထည့်ပါ။');
      return;
    }
    if (registerMode && code.isNotEmpty &&
        (code.length != 6 || int.tryParse(code) == null)) {
      showMessage(context, 'Agent Code သည် ဂဏန်း ၆ လုံး ဖြစ်ရပါမည်။');
      return;
    }

    String loginEmail;

    if (registerMode) {
      final number = normalizePhone(entered);
      if (number.length < 7 || number.length > 15) {
        showMessage(context, 'မှန်ကန်တဲ့ ဖုန်းနံပါတ် ထည့်ပါ။');
        return;
      }
      loginEmail = phoneToEmail(number);
    } else {
      if (entered.contains('@')) {
        loginEmail = entered.toLowerCase();
      } else {
        final number = normalizePhone(entered);
        if (number.length < 7 || number.length > 15) {
          showMessage(
            context,
            'ဖုန်းနံပါတ် သို့မဟုတ် မှန်ကန်တဲ့ Email ထည့်ပါ။',
          );
          return;
        }
        loginEmail = phoneToEmail(number);
      }
    }

    setState(() => loading = true);

    try {
      if (registerMode) {
        final credential =
            await FirebaseAuth.instance.createUserWithEmailAndPassword(
          email: loginEmail,
          password: pass,
        );
        final uid = credential.user!.uid;
        String? assignedAgentId;
        String? assignedAgentName;
        String? assignedAgentCode;
        double assignedMinLimit = 0;
        double assignedMaxLimit = 0;

        if (code.isNotEmpty) {
          final codeSnapshot = await FirebaseFirestore.instance
              .collection('agentCodes')
              .doc(code)
              .get();
          final codeData = codeSnapshot.data();
          if (!codeSnapshot.exists ||
              codeData == null ||
              codeData['active'] != true ||
              (codeData['uid']?.toString() ?? '').isEmpty) {
            await credential.user!.delete();
            throw StateError('Agent Code မမှန်ပါ သို့မဟုတ် အသုံးပြုခွင့်မရှိပါ။');
          }
          assignedAgentId = codeData['uid'].toString();
          assignedAgentName = codeData['name']?.toString() ?? '';
          assignedMinLimit = (codeData['minLimit'] as num?)?.toDouble() ?? 0;
          assignedMaxLimit = (codeData['maxLimit'] as num?)?.toDouble() ?? 0;
          assignedAgentCode = code;
        }

        try {
          final now = DateTime.now().toUtc().toIso8601String();
          await FirebaseFirestore.instance
              .collection('userProfiles')
              .doc(uid)
              .set({
            'uid': uid,
            'displayName': name,
            'phone': normalizePhone(entered),
            'role': 'user',
            'agentId': assignedAgentId,
            'agentName': assignedAgentName,
            'agentCode': assignedAgentCode,
            'minBetLimit': assignedMinLimit,
            'maxBetLimit': assignedMaxLimit,
            'isActive': true,
            'bettingEnabled': true,
            'is3DEnabled': true,
            'createdAt': now,
            'updatedAt': now,
          });
        } catch (_) {
          try {
            await credential.user!.delete();
          } catch (_) {}
          rethrow;
        }

        if (mounted) {
          showMessage(context, 'အကောင့်ဖွင့်ခြင်း အောင်မြင်ပါသည်။');
        }
      } else {
        await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: loginEmail,
          password: pass,
        );
      }
    } on FirebaseAuthException catch (e) {
      var message = e.message ?? e.code;

      if (e.code == 'email-already-in-use') {
        message = 'ဒီဖုန်းနံပါတ်ဖြင့် အကောင့်ရှိပြီးသားပါ။';
      } else if (e.code == 'user-not-found' ||
          e.code == 'wrong-password' ||
          e.code == 'invalid-credential') {
        message = 'Email / ဖုန်းနံပါတ် သို့မဟုတ် Password မှားနေပါတယ်။';
      } else if (e.code == 'weak-password') {
        message = 'Password ပိုမိုခိုင်မာအောင် ထည့်ပါ။';
      } else if (e.code == 'invalid-email') {
        message = 'Email ပုံစံ မှန်ကန်မှုမရှိပါ။';
      } else if (e.code == 'network-request-failed') {
        message = 'Internet Connection စစ်ဆေးပါ။';
      } else if (e.code == 'too-many-requests') {
        message = 'Login ကြိုးစားမှုများလွန်းနေပါသည်။ ခဏစောင့်ပါ။';
      }

      if (mounted) showMessage(context, message);
    } catch (e) {
      if (mounted) showMessage(context, 'လုပ်ဆောင်မရပါ: $e');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: Column(
              children: [
                const SizedBox(height: 25),
                const Text(
                  'Great✅',
                  style: TextStyle(
                    color: green,
                    fontSize: 42,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 5),
                const Text(
                  appRole == 'owner' ? 'GREAT OWNER' : appRole == 'agent' ? 'GREAT AGENT' : 'GREAT USER',
                  style: TextStyle(
                    color: pale,
                    fontSize: 21,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.5,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  appRole == 'owner' ? 'OWNER MANAGEMENT APP' : appRole == 'agent' ? 'AGENT MANAGEMENT APP' : 'USER SPORTSBOOK APP',
                  style: TextStyle(color: Colors.white54, fontSize: 11),
                ),
                const SizedBox(height: 35),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: panel,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: Colors.white10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        registerMode ? 'CREATE ACCOUNT' : (appRole == 'owner' ? 'OWNER LOGIN' : appRole == 'agent' ? 'AGENT LOGIN' : 'USER LOGIN'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: green,
                          fontWeight: FontWeight.bold,
                          fontSize: 20,
                        ),
                      ),
                      const SizedBox(height: 22),
                      if (registerMode) ...[
                        TextField(
                          controller: displayName,
                          decoration: const InputDecoration(
                            labelText: 'အမည်',
                            prefixIcon: Icon(Icons.badge_outlined),
                            filled: true,
                            fillColor: navy,
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],
                      TextField(
                        controller: phone,
                        keyboardType: appRole == 'owner' ? TextInputType.emailAddress : TextInputType.phone,
                        decoration: InputDecoration(
                          labelText: appRole == 'owner' ? 'Owner Email' : 'Phone Number',
                          prefixIcon: Icon(
                            registerMode ? Icons.phone : Icons.person,
                          ),
                          filled: true,
                          fillColor: navy,
                        ),
                      ),
                      if (registerMode) ...[
                        const SizedBox(height: 14),
                        TextField(
                          controller: agentCode,
                          keyboardType: TextInputType.number,
                          maxLength: 6,
                          decoration: const InputDecoration(
                            labelText: 'Agent Code (ရှိပါက ထည့်ပါ)',
                            prefixIcon: Icon(Icons.support_agent),
                            filled: true,
                            fillColor: navy,
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      TextField(
                        controller: password,
                        obscureText: hidePassword,
                        decoration: InputDecoration(
                          labelText: 'Password',
                          prefixIcon: const Icon(Icons.lock),
                          filled: true,
                          fillColor: navy,
                          suffixIcon: IconButton(
                            onPressed: () => setState(
                              () => hidePassword = !hidePassword,
                            ),
                            icon: Icon(
                              hidePassword
                                  ? Icons.visibility
                                  : Icons.visibility_off,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      ElevatedButton(
                        onPressed: loading ? null : submit,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: green,
                          foregroundColor: navy,
                          minimumSize: const Size(double.infinity, 50),
                        ),
                        child: Text(
                          loading
                              ? 'PLEASE WAIT...'
                              : registerMode ? 'REGISTER' : 'LOGIN',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (appRole == 'user') OutlinedButton(
                        onPressed: loading
                            ? null
                            : () {
                                setState(() {
                                  registerMode = !registerMode;
                                  phone.clear();
                                  password.clear();
                                  displayName.clear();
                                  agentCode.clear();
                                });
                              },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: green,
                          side: const BorderSide(color: green),
                          minimumSize: const Size(double.infinity, 48),
                        ),
                        child: Text(
                          registerMode
                              ? 'BACK TO LOGIN'
                              : 'CREATE NEW ACCOUNT / REGISTER',
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Demo points only • No cash value',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white38,
                          fontSize: 10,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// MAIN SHELL
class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int current = 0;
  bool initializing = true;

  @override
  void initState() {
    super.initState();
    _initializeAccount();
  }

  Future<void> _initializeAccount() async {
    try {
      await AppStore.instance.loadPrivateAgents();
      await AppStore.instance.loadPointsAccount();
    } catch (e) {
      debugPrint('Account initialization: $e');
    } finally {
      if (mounted) setState(() => initializing = false);
    }
  }

  final pages = const [
    HomePage(),
    FootballPage(),
    BetSlipPage(),
    AccountPage(),
  ];

  @override
  Widget build(BuildContext context) {
    if (initializing) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator(color: green)),
      );
    }
    return Scaffold(
      body: SafeArea(child: pages[current]),
      bottomNavigationBar: NavigationBar(
        backgroundColor: panel,
        indicatorColor: green.withOpacity(.2),
        selectedIndex: current,
        onDestinationSelected: (i) => setState(() => current = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Icon(Icons.sports_soccer_outlined),
            selectedIcon: Icon(Icons.sports_soccer),
            label: 'Football',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long),
            label: 'Bet Slip',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
            label: 'Account',
          ),
        ],
      ),
    );
  }
}

Widget pageTitle(String title, {Widget? trailing}) => Padding(
  padding: const EdgeInsets.fromLTRB(16, 18, 16, 14),
  child: Row(
    children: [
      Expanded(
        child: Text(
          title,
          style: const TextStyle(
            fontSize: 21,
            fontWeight: FontWeight.bold,
            color: pale,
          ),
        ),
      ),
      if (trailing != null) trailing,
    ],
  ),
);

Widget balanceCard() => Container(
  width: double.infinity,
  padding: const EdgeInsets.all(18),
  decoration: BoxDecoration(
    gradient: const LinearGradient(
      colors: [Color(0xFF123C61), appAccent],
    ),
    borderRadius: BorderRadius.circular(16),
  ),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text(
        'YOUR DEMO POINTS',
        style: TextStyle(color: Colors.white70, fontSize: 12),
      ),
      const SizedBox(height: 8),
      AnimatedBuilder(
        animation: AppStore.instance,
        builder: (context, _) => Text(
          '${AppStore.instance.balance.toStringAsFixed(0)} PTS',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 28,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      const SizedBox(height: 5),
      const Text(
        'Demo points only • No cash value',
        style: TextStyle(color: Colors.white70, fontSize: 11),
      ),
    ],
  ),
);

Widget sectionTitle(String title) => Padding(
  padding: const EdgeInsets.fromLTRB(16, 22, 16, 12),
  child: Text(
    title,
    style: const TextStyle(
      color: pale,
      fontSize: 17,
      fontWeight: FontWeight.bold,
    ),
  ),
);

void showMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message)),
  );
}

// HOME
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.only(bottom: 20),
      children: [
        pageTitle('Great✅ SPORTSBOOK'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: balanceCard(),
        ),
        sectionTitle('Announcement'),
        AnimatedBuilder(
          animation: AppStore.instance,
          builder: (context, _) {
            final items = AppStore.instance.announcements;
            if (items.isEmpty) {
              return Container(
                margin: const EdgeInsets.symmetric(horizontal: 16),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: panel,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text(
                  'Welcome to Great SPORTSBOOK Demo.',
                  style: TextStyle(color: pale),
                ),
              );
            }

            return Column(
              children: items.map((item) => Container(
                width: double.infinity,
                margin: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: panel,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if ((item['imageUrl']?.toString() ?? '').startsWith('https://') ||
                        (item['imageUrl']?.toString() ?? '').startsWith('http://')) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.network(
                          item['imageUrl'].toString(),
                          width: double.infinity,
                          height: 150,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    Text(
                      item['title']?.toString() ?? '',
                      style: const TextStyle(
                        color: green,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      item['message']?.toString() ?? '',
                      style: const TextStyle(color: pale),
                    ),
                  ],
                ),
              )).toList(),
            );
          },
        ),
        sectionTitle('Quick Access'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: GridView.count(
            crossAxisCount: 3,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.1,
            children: [
              _shortcut(context, 'Parley', Icons.link, 'Parley'),
              _shortcut(context, 'Single', Icons.sports_soccer, 'Single'),
              _shortcut(context, '3D Demo', Icons.confirmation_number, '3D Demo'),
              _shortcut(context, 'Result', Icons.emoji_events, 'Result'),
              _shortcut(context, 'Myanmar Style', Icons.chat, 'Myanmar Style'),
              _shortcut(context, 'My Bet Slip', Icons.receipt_long, 'Bet Slip'),
              _shortcut(context, 'Recharge', Icons.add_circle, 'Recharge'),
              _shortcut(context, 'Withdraw', Icons.remove_circle, 'Withdraw'),
              _shortcut(context, 'My Agent', Icons.support_agent, 'My Agent'),
            ],
          ),
        ),
      ],
    );
  }

  Widget _shortcut(
    BuildContext context,
    String title,
    IconData icon,
    String action,
  ) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () {
        if (action == 'Single' || action == 'Parley') {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => FixturePage(mode: action),
            ),
          );
        } else if (action == 'Bet Slip') {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => const BetHistoryPage(),
            ),
          );
        } else if (action == 'My Agent') {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => const MyAgentPage(),
            ),
          );
        } else if (action == '3D Demo') {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const ThreeDDemoPage()),
          );
        } else {
          showMessage(
            context,
            action == 'Recharge' || action == 'Withdraw'
                ? '$action သည် Demo Points အတွက်သာ ဖြစ်ပါတယ်။'
                : '$action ကို နောက်အဆင့်တွင် ထည့်သွင်းပါမည်။',
          );
        }
      },
      child: Container(
        decoration: BoxDecoration(
          color: panel,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: green, size: 27),
            const SizedBox(height: 9),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: pale,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class MyAgentPage extends StatefulWidget {
  const MyAgentPage({super.key});

  @override
  State<MyAgentPage> createState() => _MyAgentPageState();
}

class _MyAgentPageState extends State<MyAgentPage> {
  final codeController = TextEditingController();
  bool loading = true;
  bool saving = false;
  Map<String, dynamic>? profile;

  @override
  void initState() {
    super.initState();
    loadProfile();
  }

  @override
  void dispose() {
    codeController.dispose();
    super.dispose();
  }

  Future<void> loadProfile() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      if (mounted) setState(() => loading = false);
      return;
    }
    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('userProfiles')
          .doc(user.uid)
          .get();
      profile = snapshot.data();
      codeController.text = profile?['agentCode']?.toString() ?? '';
    } catch (e) {
      if (mounted) showMessage(context, 'Agent အချက်အလက် ဖတ်မရပါ: $e');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> saveAgentCode() async {
    final user = FirebaseAuth.instance.currentUser;
    final code = codeController.text.trim();
    if (user == null) return;
    if (code.isNotEmpty && (code.length != 6 || int.tryParse(code) == null)) {
      showMessage(context, 'Agent Code သည် ဂဏန်း ၆ လုံး ဖြစ်ရပါမည်။');
      return;
    }

    setState(() => saving = true);
    try {
      String? agentId;
      String? agentName;
      String? agentCode;
      double minBetLimit = 0;
      double maxBetLimit = 0;
      if (code.isNotEmpty) {
        final snapshot = await FirebaseFirestore.instance
            .collection('agentCodes')
            .doc(code)
            .get();
        final data = snapshot.data();
        if (!snapshot.exists ||
            data == null ||
            data['active'] != true ||
            (data['uid']?.toString() ?? '').isEmpty) {
          throw StateError('Agent Code မမှန်ပါ သို့မဟုတ် အသုံးပြုခွင့်မရှိပါ။');
        }
        agentId = data['uid'].toString();
        agentName = data['name']?.toString() ?? '';
        minBetLimit = (data['minLimit'] as num?)?.toDouble() ?? 0;
        maxBetLimit = (data['maxLimit'] as num?)?.toDouble() ?? 0;
        agentCode = code;
      }

      await FirebaseFirestore.instance
          .collection('userProfiles')
          .doc(user.uid)
          .update({
        'agentId': agentId,
        'agentName': agentName,
        'agentCode': agentCode,
        'minBetLimit': minBetLimit,
        'maxBetLimit': maxBetLimit,
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
      });
      await loadProfile();
      if (mounted) {
        showMessage(
          context,
          code.isEmpty
              ? 'Agent ချိတ်ဆက်မှု ဖြုတ်ပြီးပါပြီ။'
              : 'Agent Code ချိတ်ဆက်ပြီးပါပြီ။',
        );
      }
    } catch (e) {
      if (mounted) showMessage(context, 'သိမ်းမရပါ: $e');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final linked = (profile?['agentId']?.toString() ?? '').isNotEmpty;
    return Scaffold(
      appBar: AppBar(title: const Text('My Agent')),
      body: loading
          ? const Center(child: CircularProgressIndicator(color: green))
          : profile == null
              ? const Center(
                  child: Text(
                    'User Profile မရှိသေးပါ။ အကောင့်အသစ်ဖွင့်ပြီး ပြန်ဝင်ပါ။',
                    style: TextStyle(color: pale),
                    textAlign: TextAlign.center,
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Card(
                      color: panel,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'CURRENT AGENT',
                              style: TextStyle(
                                color: green,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              linked
                                  ? 'Agent Code: ' + (profile?['agentCode']?.toString() ?? '')
                                  : 'Agent မချိတ်ဆက်ရသေးပါ။',
                              style: const TextStyle(color: pale),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: codeController,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      decoration: const InputDecoration(
                        labelText: 'Agent Code (၆ လုံး)',
                        prefixIcon: Icon(Icons.support_agent),
                        filled: true,
                        fillColor: panel,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ElevatedButton(
                      onPressed: saving ? null : saveAgentCode,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: green,
                        foregroundColor: navy,
                        minimumSize: const Size(double.infinity, 48),
                      ),
                      child: Text(
                        saving ? 'PLEASE WAIT...' : 'SAVE AGENT CODE',
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Agent ပြောင်းလဲပါက ယခင် Bet History မှတ်တမ်းများကို မပြောင်းလဲပါ။ နောက်ထပ် Bet များတွင် Agent အသစ်ကို အသုံးပြုမည်ဖြစ်သည်။',
                      style: TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                  ],
                ),
    );
  }
}

// FOOTBALL PAGE
class FootballPage extends StatelessWidget {
  const FootballPage({super.key});

  @override
  Widget build(BuildContext context) =>
      const FixturePage(mode: 'Football');
}

// FIXTURE PAGE
class FixturePage extends StatefulWidget {
  final String mode;
  const FixturePage({super.key, required this.mode});

  @override
  State<FixturePage> createState() => _FixturePageState();
}

class _FixturePageState extends State<FixturePage> {
  String selectedLeague = 'All';

  @override
  void initState() {
    super.initState();
    if (widget.mode == 'Single' || widget.mode == 'Parley') {
      AppStore.instance.setSlipType(widget.mode);
    }
  }

  Future<void> showLeagueFilter() async {
    final store = AppStore.instance;
    final result = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: panel,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'FILTER LEAGUE',
                style: TextStyle(
                  color: green,
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                ),
              ),
            ),
            ListTile(
              title: const Text('All Leagues'),
              onTap: () => Navigator.pop(context, 'All'),
            ),
            ...store.leagueNames.map((name) => ListTile(
              title: Text(name),
              onTap: () => Navigator.pop(context, name),
            )),
          ],
        ),
      ),
    );

    if (result != null && mounted) {
      setState(() => selectedLeague = result);
    }
  }

  Future<void> singleBet(Map<String, dynamic> pick) async {
    final amount = TextEditingController();
    final store = AppStore.instance;

    final stake = await showDialog<double>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: panel,
        title: const Text('SINGLE BET', style: TextStyle(color: green)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              pick['team'].toString(),
              style: const TextStyle(
                color: pale,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              'ကြေး: ${pick['odds']} • ${pick['type']}',
              style: const TextStyle(color: green),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'ENTER BET AMT',
                filled: true,
                fillColor: navy,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: green,
              foregroundColor: navy,
            ),
            onPressed: () => Navigator.pop(
              d,
              double.tryParse(amount.text.trim()),
            ),
            child: const Text('CONFIRM'),
          ),
        ],
      ),
    );

    amount.dispose();
    if (stake == null || !mounted) return;

    if (stake <= 0) {
      showMessage(context, 'မှန်ကန်တဲ့ BET AMT ထည့်ပါ။');
      return;
    }
    if (stake > store.balance) {
      showMessage(context, 'Demo Points မလုံလောက်ပါ။');
      return;
    }

    store.changeAmount(pick['matchId'].toString(), stake);
    final ok = await store.confirmBet(
      stake,
      singleMatchId: pick['matchId'].toString(),
    );

    if (mounted) {
      showMessage(
        context,
        ok ? 'Single Bet အတည်ပြုပြီးပါပြီ။' : (store.lastBetError ?? 'Bet သိမ်းမရပါ။'),
      );
    }
  }

  Future<void> parleyConfirm() async {
    final store = AppStore.instance;

    if (store.slip.length < 3 || store.slip.length > 6) {
      showMessage(context, 'Parley အတွက် ပွဲ ၃ ပွဲမှ ၆ ပွဲအထိ ရွေးပါ။');
      return;
    }

    final amount = TextEditingController();
    final stake = await showDialog<double>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: panel,
        title: const Text(
          'PARLEY BET CONFIRM',
          style: TextStyle(color: green),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ...store.slip.map((p) => ListTile(
              dense: true,
              title: Text(
                p['team'].toString(),
                style: const TextStyle(color: pale),
              ),
              subtitle: Text(
                '${p['match']} • ${p['odds']}',
                style: const TextStyle(color: green, fontSize: 11),
              ),
            )),
            TextField(
              controller: amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'BET AMT',
                filled: true,
                fillColor: navy,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: green,
              foregroundColor: navy,
            ),
            onPressed: () => Navigator.pop(
              d,
              double.tryParse(amount.text.trim()),
            ),
            child: const Text('CONFIRM'),
          ),
        ],
      ),
    );

    amount.dispose();
    if (stake == null || !mounted) return;

    if (stake <= 0) {
      showMessage(context, 'BET AMT ထည့်ပေးပါ။');
      return;
    }
    if (stake > store.balance) {
      showMessage(context, 'Demo Points မလုံလောက်ပါ။');
      return;
    }

    final ok = await store.confirmBet(stake);
    if (mounted) {
      showMessage(
        context,
        ok ? 'Parley Bet အတည်ပြုပြီးပါပြီ။' : (store.lastBetError ?? 'Bet သိမ်းမရပါ။'),
      );
    }
  }

  void onPick(Map<String, String> p) {
    final store = AppStore.instance;
    if (store.isOwner) {
      showMessage(context, 'Owner အကောင့်တွင် Betting လုပ်ခွင့်မရှိပါ။');
      return;
    }
    final matchId = p['matchId'] ?? '';
    final old = store.pickFor(matchId);

    if (widget.mode == 'Parley' &&
        old == null &&
        store.slip.length >= 6) {
      showMessage(context, 'Parley မှာ ၆ ပွဲအထိသာ ရွေးနိုင်ပါတယ်။');
      return;
    }

    store.setSlipType(
      widget.mode == 'Football' ? store.slipType : widget.mode,
    );

    store.addPick(
      matchId: matchId,
      match: p['match'] ?? '',
      team: p['team'] ?? '',
      odds: p['odds'] ?? '',
      type: p['type'] ?? '',
    );

    if (widget.mode == 'Single' &&
        store.pickFor(matchId) != null) {
      singleBet(store.pickFor(matchId)!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = AppStore.instance;

    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        final visible = store.matches.where((m) {
          return selectedLeague == 'All' ||
              m['league'] == selectedLeague;
        }).toList();

        final leagues = <String, List<Map<String, dynamic>>>{};
        for (final m in visible) {
          final name = m['league'].toString();
          leagues.putIfAbsent(name, () => []);
          leagues[name]!.add(m);
        }

        for (final list in leagues.values) {
          list.sort((a, b) =>
              timeValue(a['time'].toString())
                  .compareTo(timeValue(b['time'].toString())));
        }

        final names = leagues.keys.toList();
        names.sort((a, b) {
          final atop = store.isTopFive(a);
          final btop = store.isTopFive(b);
          if (atop != btop) return atop ? -1 : 1;
          if (atop && btop) {
            return store.rankOf(a).compareTo(store.rankOf(b));
          }
          if (store.sortByTime) {
            final at = timeValue(leagues[a]!.first['time'].toString());
            final bt = timeValue(leagues[b]!.first['time'].toString());
            return at.compareTo(bt);
          }
          return store.rankOf(a).compareTo(store.rankOf(b));
        });

        return Scaffold(
          body: ListView(
            padding: const EdgeInsets.only(bottom: 100),
            children: [
              pageTitle(
                widget.mode == 'Football' ? 'Football' : widget.mode,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Filter League',
                      onPressed: showLeagueFilter,
                      icon: Icon(
                        Icons.filter_list,
                        color: selectedLeague == 'All'
                            ? green
                            : Colors.orangeAccent,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Fixture Sorting',
                      onPressed: () {
                        store.sortByTime = !store.sortByTime;
                        store.notifyListeners();
                      },
                      icon: Icon(
                        Icons.swap_vert,
                        color: store.sortByTime
                            ? Colors.orangeAccent
                            : green,
                      ),
                    ),
                  ],
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  "Today's Fixtures",
                  style: TextStyle(
                    color: green,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              if (visible.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(30),
                  child: Text(
                    'ဒီ League မှာ ပွဲစဉ်မရှိသေးပါ။',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white60),
                  ),
                ),
              ...names.map((name) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.fromLTRB(12, 12, 12, 5),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: panel,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      name,
                      style: const TextStyle(
                        color: green,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  ...leagues[name]!.map((m) => MatchCard(
                    match: m,
                    onPick: onPick,
                  )),
                ],
              )),
            ],
          ),
          bottomNavigationBar: widget.mode == 'Parley'
              ? Container(
                  color: panel,
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Total Matches: ${store.slip.length}',
                          style: const TextStyle(
                            color: pale,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: green,
                          foregroundColor: navy,
                        ),
                        onPressed: parleyConfirm,
                        child: const Text('CONFIRM'),
                      ),
                    ],
                  ),
                )
              : null,
        );
      },
    );
  }
}

// MATCH CARD
class MatchCard extends StatelessWidget {
  final Map<String, dynamic> match;
  final void Function(Map<String, String>) onPick;

  const MatchCard({
    super.key,
    required this.match,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final store = AppStore.instance;
    final id = match['id'].toString();
    final home = match['home'].toString();
    final away = match['away'].toString();
    final giving = match['handicapTeam'].toString();
    final handicap = match['handicap'].toString();
    final total = match['overUnder'].toString();
    final selected = store.pickFor(id);

    void choose(String team, String odds, String type) {
      onPick({
        'matchId': id,
        'match': '$home vs $away',
        'team': team,
        'odds': odds,
        'type': type,
      });
    }

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12),
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: const BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Colors.white30, width: .7),
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  match['time'].toString(),
                  style: const TextStyle(
                    color: Colors.white60,
                    fontSize: 11,
                  ),
                ),
              ),
              Text(
                match['league'].toString(),
                style: const TextStyle(
                  color: Colors.white60,
                  fontSize: 11,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _teamButton(
                  home,
                  giving == home,
                  selected?['team'] == home,
                  () => choose(
                    home,
                    handicap,
                    giving == home ? 'အပေါ်ကြေး' : 'အောက်ကြေး',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                handicap,
                style: const TextStyle(
                  color: green,
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _teamButton(
                  away,
                  giving == away,
                  selected?['team'] == away,
                  () => choose(
                    away,
                    handicap,
                    giving == away ? 'အပေါ်ကြေး' : 'အောက်ကြေး',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _marketButton(
                  'Over',
                  total,
                  selected?['team'] == 'Over',
                  () => choose('Over', total, 'Over'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _marketButton(
                  'Under',
                  total,
                  selected?['team'] == 'Under',
                  () => choose('Under', total, 'Under'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _teamButton(
    String name,
    bool giving,
    bool active,
    VoidCallback tap,
  ) => InkWell(
    onTap: tap,
    child: Container(
      height: 46,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: active ? green : navy,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: active ? green : Colors.white10,
        ),
        boxShadow: active
            ? [
                BoxShadow(
                  color: green.withOpacity(.55),
                  blurRadius: 12,
                  spreadRadius: 1,
                ),
              ]
            : [],
      ),
      child: Text(
        name,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: active
              ? navy
              : (giving ? Colors.redAccent : pale),
          fontWeight: FontWeight.bold,
          fontSize: 13,
        ),
      ),
    ),
  );

  Widget _marketButton(
    String name,
    String odds,
    bool active,
    VoidCallback tap,
  ) => InkWell(
    onTap: tap,
    child: Container(
      height: 46,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: active ? green : navy,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: active ? green : Colors.white12,
        ),
        boxShadow: active
            ? [
                BoxShadow(
                  color: green.withOpacity(.55),
                  blurRadius: 12,
                  spreadRadius: 1,
                ),
              ]
            : [],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            name,
            style: TextStyle(
              color: active ? navy : pale,
              fontSize: 12,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            odds,
            style: TextStyle(
              color: active ? navy : green,
              fontSize: 12,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    ),
  );
}

// BET SLIP
class BetSlipPage extends StatelessWidget {
  const BetSlipPage({super.key});

  @override
  Widget build(BuildContext context) => const BetHistoryPage();
}

// MY PROFILE
class MyProfilePage extends StatelessWidget {
  const MyProfilePage({super.key});

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return Scaffold(
        backgroundColor: panel,
        appBar: AppBar(title: const Text('My Profile')),
        body: const Center(child: Text('အကောင့်ဝင်ထားခြင်း မရှိပါ။')),
      );
    }

    return Scaffold(
      backgroundColor: panel,
      appBar: AppBar(
        title: const Text('My Profile'),
        backgroundColor: panel,
      ),
      body: FutureBuilder<List<DocumentSnapshot<Map<String, dynamic>>>>(
        future: Future.wait([
          FirebaseFirestore.instance.collection('userProfiles').doc(user.uid).get(),
          FirebaseFirestore.instance.collection('pointsAccounts').doc(user.uid).get(),
        ]),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('Profile အချက်အလက် ဖတ်မရပါ။ Internet / Firestore Rules ကို စစ်ဆေးပါ။',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: pale)),
              ),
            );
          }
          final profile = snapshot.data?[0].data() ?? <String, dynamic>{};
          final points = snapshot.data?[1].data() ?? <String, dynamic>{};
          final role = (profile['role'] ?? points['role'] ??
              (AppStore.instance.isOwner ? 'owner' : 'user'))
              .toString().toLowerCase();
          final roleLabel = role == 'owner' ? 'Owner'
              : role == 'agent' ? 'Agent' : 'User';
          final name = profile['displayName']?.toString() ??
              profile['name']?.toString() ?? user.displayName ?? 'မသတ်မှတ်ရသေးပါ';
          final rows = <MapEntry<String, String>>[
            MapEntry('အမည်', name),
            MapEntry('Account အမျိုးအစား', roleLabel),
            MapEntry('Email', user.email ?? 'မရှိပါ'),
            MapEntry('ဖုန်းနံပါတ်', profile['phone']?.toString() ?? 'မရှိပါ'),
            if ((profile['agentCode']?.toString() ?? '').isNotEmpty)
              MapEntry('Agent Code', profile['agentCode'].toString()),
            if ((profile['agentName']?.toString() ?? '').isNotEmpty)
              MapEntry('ချိတ်ဆက်ထားသော Agent', profile['agentName'].toString()),
            MapEntry('Account UID', user.uid),
          ];
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: panel,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: green.withOpacity(.35)),
                ),
                child: Column(
                  children: [
                    CircleAvatar(
                      radius: 30,
                      backgroundColor: green.withOpacity(.15),
                      child: const Icon(Icons.person, color: green, size: 32),
                    ),
                    const SizedBox(height: 10),
                    Text(name, style: const TextStyle(
                      color: pale, fontSize: 18, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 5),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                      decoration: BoxDecoration(
                        color: green.withOpacity(.14),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(roleLabel, style: const TextStyle(
                        color: green, fontWeight: FontWeight.bold)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              ...rows.map((entry) => Card(
                color: panel,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(entry.key, style: const TextStyle(
                        color: Colors.white54, fontSize: 12)),
                      const SizedBox(height: 5),
                      SelectableText(entry.value, style: const TextStyle(color: pale)),
                    ],
                  ),
                ),
              )),
            ],
          );
        },
      ),
    );
  }
}

// ACCOUNT
class AccountPage extends StatelessWidget {
  const AccountPage({super.key});

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;

    return ListView(
      children: [
        pageTitle('Account'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: balanceCard(),
        ),
        const SizedBox(height: 15),
        _accountItem(
          Icons.person,
          'My Profile',
          user?.email ?? 'User',
          () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const MyProfilePage(),
              ),
            );
          },
        ),
        _accountItem(
          Icons.history,
          'My Bet History',
          'View prediction history',
          () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const BetHistoryPage(),
              ),
            );
          },
        ),
        _accountItem(
          Icons.account_balance_wallet,
          'Points History',
          'Demo points transactions',
          () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const PointsHistoryPage(),
              ),
            );
          },
        ),
        if (appRole == 'user') _accountItem(
          Icons.support_agent,
          'My Agent',
          'View assigned Agent',
          () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const MyAgentPage(),
              ),
            );
          },
        ),
        if (appRole == 'agent') AnimatedBuilder(
          animation: AppStore.instance,
          builder: (context, _) {
            if (AppStore.instance.currentAgent == null) return const SizedBox.shrink();
            return _accountItem(
              Icons.account_balance_wallet,
              'Distribute Demo Points',
              'Transfer Points to your assigned Users',
              () => Navigator.push(context, MaterialPageRoute(
                builder: (_) => const PointsManagementPage(),
              )),
            );
          },
        ),
        if (appRole == 'agent') AnimatedBuilder(
          animation: AppStore.instance,
          builder: (context, _) {
            if (AppStore.instance.currentAgent == null) {
              return const SizedBox.shrink();
            }
            return _accountItem(
              Icons.groups_outlined,
              'My Users',
              'Manage users and their betting limits',
              () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const UserManagementPage(),
                  ),
                );
              },
            );
          },
        ),
        _accountItem(
          Icons.language,
          'Language',
          AppStore.instance.english ? 'English' : 'မြန်မာ',
          () => AppStore.instance.toggleLanguage(),
        ),
        if (appRole == 'owner') _accountItem(
          Icons.admin_panel_settings,
          'Owner Management',
          'Owner သီးသန့် စီမံခန့်ခွဲမှုများ',
          () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const AdminPage(),
              ),
            );
          },
        ),
        if (user != null)
          _accountItem(
            Icons.logout,
            'Logout',
            user.email ?? '',
            () async {
              await FirebaseAuth.instance.signOut();
            },
          ),
        const Padding(
          padding: EdgeInsets.all(20),
          child: Text(
            'Great SPORTSBOOK • Demo Version\nPoints have no cash value.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white38,
              fontSize: 11,
            ),
          ),
        ),
      ],
    );
  }

  Widget _accountItem(
    IconData icon,
    String title,
    String subtitle,
    VoidCallback tap,
  ) => ListTile(
    leading: Icon(icon, color: green),
    title: Text(title, style: const TextStyle(color: pale)),
    subtitle: Text(
      subtitle,
      style: const TextStyle(
        color: Colors.white54,
        fontSize: 12,
      ),
    ),
    trailing: const Icon(
      Icons.chevron_right,
      color: Colors.white38,
    ),
    onTap: tap,
  );
}

// USER MANAGEMENT / AGENT-ASSIGNED USER BET LIMITS
class UserManagementPage extends StatefulWidget {
  const UserManagementPage({super.key});

  @override
  State<UserManagementPage> createState() => _UserManagementPageState();
}

class _UserManagementPageState extends State<UserManagementPage> {
  bool saving = false;

  @override
  void initState() {
    super.initState();
    AppStore.instance.addListener(refreshFromStore);
  }

  void refreshFromStore() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    AppStore.instance.removeListener(refreshFromStore);
    super.dispose();
  }

  Future<void> createUser(Map<String, dynamic> agent) async {
    final agentUid = agent['uid']?.toString() ?? '';
    final agentCode = agent['agentCode']?.toString() ?? '';
    if (agentUid.isEmpty || agentCode.length != 6 || agent['active'] != true) {
      showMessage(context, 'Active Agent Code မရှိပါ။');
      return;
    }

    final name = TextEditingController();
    final phone = TextEditingController();
    final password = TextEditingController();
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: panel,
        title: const Text('CREATE USER', style: TextStyle(color: green)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                decoration: const InputDecoration(
                  labelText: 'User Name',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Phone Number',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: password,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Password (အနည်းဆုံး ၆ လုံး)',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Agent Code: $agentCode',
                style: const TextStyle(color: green, fontWeight: FontWeight.bold),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: green,
              foregroundColor: navy,
            ),
            child: const Text('CREATE USER'),
          ),
        ],
      ),
    );

    if (result != true) {
      name.dispose();
      phone.dispose();
      password.dispose();
      return;
    }

    final displayName = name.text.trim();
    final number = normalizePhone(phone.text);
    final pass = password.text;
    name.dispose();
    phone.dispose();
    password.dispose();

    if (displayName.isEmpty) {
      showMessage(context, 'User အမည် ထည့်ပါ။');
      return;
    }
    if (number.length < 7 || number.length > 15) {
      showMessage(context, 'မှန်ကန်တဲ့ ဖုန်းနံပါတ် ထည့်ပါ။');
      return;
    }
    if (pass.length < 6) {
      showMessage(context, 'Password အနည်းဆုံး ၆ လုံး ထည့်ပါ။');
      return;
    }

    FirebaseApp? secondaryApp;
    FirebaseAuth? secondaryAuth;
    UserCredential? credential;
    bool profileCreated = false;
    setState(() => saving = true);

    try {
      try {
        secondaryApp = Firebase.app('userCreator');
      } catch (_) {
        secondaryApp = await Firebase.initializeApp(
          name: 'userCreator',
          options: Firebase.app().options,
        );
      }
      secondaryAuth = FirebaseAuth.instanceFor(app: secondaryApp);
      credential = await secondaryAuth.createUserWithEmailAndPassword(
        email: phoneToEmail(number),
        password: pass,
      );

      final userUid = credential.user!.uid;
      final userDb = FirebaseFirestore.instanceFor(app: secondaryApp!);
      final codeSnapshot = await userDb
          .collection('agentCodes')
          .doc(agentCode)
          .get();
      final codeData = codeSnapshot.data();
      if (!codeSnapshot.exists ||
          codeData == null ||
          codeData['uid'] != agentUid ||
          codeData['active'] != true) {
        throw StateError('Agent Code သည် မမှန်ပါ သို့မဟုတ် Active မဟုတ်ပါ။');
      }

      final minLimit = (codeData['minLimit'] as num?)?.toDouble() ?? 0;
      final maxLimit = (codeData['maxLimit'] as num?)?.toDouble() ?? 0;
      if (maxLimit <= 0 || minLimit > maxLimit) {
        throw StateError('Owner သတ်မှတ်ထားသော Agent Limit မမှန်ပါ။');
      }

      final now = DateTime.now().toUtc().toIso8601String();
      await userDb.collection('userProfiles').doc(userUid).set({
        'uid': userUid,
        'displayName': displayName,
        'phone': number,
        'role': 'user',
        'agentId': agentUid,
        'agentName': codeData['name']?.toString() ?? '',
        'agentCode': agentCode,
        'minBetLimit': minLimit,
        'maxBetLimit': maxLimit,
        'isActive': true,
        'is3DEnabled': true,
        'createdAt': now,
        'updatedAt': now,
      });
      profileCreated = true;

      if (mounted) showMessage(context, 'User အကောင့် ဖန်တီးပြီးပါပြီ။');
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        final message = e.code == 'email-already-in-use'
            ? 'ဒီဖုန်းနံပါတ်ဖြင့် User အကောင့် ရှိပြီးသားပါ။'
            : 'User ဖန်တီးမရပါ: ${e.message ?? e.code}';
        showMessage(context, message);
      }
    } catch (e) {
      if (!profileCreated && credential?.user != null) {
        try {
          await credential!.user!.delete();
        } catch (_) {}
      }
      if (mounted) showMessage(context, 'User ဖန်တီးမရပါ: $e');
    } finally {
      try {
        await secondaryAuth?.signOut();
      } catch (_) {}
      try {
        await secondaryApp?.delete();
      } catch (_) {}
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> editUserLimits(
    Map<String, dynamic> user,
    Map<String, dynamic> agent,
  ) async {
    final minController = TextEditingController(
      text: (user['minBetLimit'] ?? agent['minLimit'] ?? 0).toString(),
    );
    final maxController = TextEditingController(
      text: (user['maxBetLimit'] ?? agent['maxLimit'] ?? 0).toString(),
    );
    final agentMin = (agent['minLimit'] as num?)?.toDouble() ?? 0;
    final agentMax = (agent['maxLimit'] as num?)?.toDouble() ?? 0;

    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: panel,
        title: const Text(
          'USER BET LIMIT',
          style: TextStyle(color: green),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                user['displayName']?.toString() ?? 'User',
                style: const TextStyle(
                  color: pale,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Agent ခွင့်ပြုထားသော Range: $agentMin - $agentMax',
                style: const TextStyle(color: Colors.white60, fontSize: 12),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: minController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'User Minimum Bet',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: maxController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'User Maximum Bet',
                  filled: true,
                  fillColor: navy,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: green,
              foregroundColor: navy,
            ),
            child: const Text('SAVE LIMIT'),
          ),
        ],
      ),
    );

    if (result == true) {
      final minimum = double.tryParse(minController.text.trim());
      final maximum = double.tryParse(maxController.text.trim());
      if (minimum == null ||
          maximum == null ||
          minimum < agentMin ||
          maximum > agentMax ||
          minimum > maximum ||
          maximum <= 0) {
        showMessage(
          context,
          'User Limit သည် Agent ခွင့်ပြုထားသော $agentMin မှ $agentMax အတွင်း ဖြစ်ရပါမည်။',
        );
      } else {
        setState(() => saving = true);
        try {
          await FirebaseFirestore.instance
              .collection('userProfiles')
              .doc(user['uid'].toString())
              .update({
            'minBetLimit': minimum,
            'maxBetLimit': maximum,
            'updatedAt': DateTime.now().toUtc().toIso8601String(),
          });
          if (mounted) {
            showMessage(context, 'User Bet Limit သိမ်းပြီးပါပြီ။');
          }
        } catch (e) {
          if (mounted) showMessage(context, 'Limit သိမ်းမရပါ: $e');
        } finally {
          if (mounted) setState(() => saving = false);
        }
      }
    }

    minController.dispose();
    maxController.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final store = AppStore.instance;
    final owner = store.isOwner;
    final agent = store.currentAgent;

    if (user == null || (!owner && agent == null)) {
      return Scaffold(
        appBar: AppBar(title: const Text('User Management')),
        body: const Center(
          child: Text(
            'Active Agent သာ User Management ကို အသုံးပြုနိုင်ပါသည်။',
            style: TextStyle(color: pale),
          ),
        ),
      );
    }

    final query = owner
        ? FirebaseFirestore.instance.collection('userProfiles')
        : FirebaseFirestore.instance
            .collection('userProfiles')
            .where('agentId', isEqualTo: user.uid);

    return Scaffold(
      appBar: AppBar(title: const Text('User Management')),
      floatingActionButton: !owner && agent != null
          ? FloatingActionButton.extended(
              onPressed: saving ? null : () => createUser(agent!),
              backgroundColor: green,
              foregroundColor: navy,
              icon: const Icon(Icons.person_add_alt_1),
              label: const Text('CREATE USER'),
            )
          : null,
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: query.snapshots(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  'User စာရင်း ဖတ်မရပါ။ Firestore Rules ကို စစ်ဆေးပါ။\n${snapshot.error}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.orangeAccent),
                ),
              ),
            );
          }
          if (!snapshot.hasData) {
            return const Center(
              child: CircularProgressIndicator(color: green),
            );
          }

          final docs = snapshot.data!.docs.where((doc) {
            final data = doc.data();
            return data['role'] == 'user' &&
                (owner || data['agentId'] == user.uid);
          }).toList();

          if (docs.isEmpty) {
            return const Center(
              child: Text(
                'သက်ဆိုင်ရာ User မရှိသေးပါ။ User များကို Agent Code ဖြင့် ချိတ်ဆက်နိုင်ပါသည်။',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white60),
              ),
            );
          }

          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              if (!owner && agent != null)
                Card(
                  color: panel,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      'သင့် Agent Limit: ${agent['minLimit'] ?? 0} - ${agent['maxLimit'] ?? 0}',
                      style: const TextStyle(
                        color: green,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              Card(
                color: panel,
                child: ListTile(
                  title: const Text(
                    'TOTAL USERS',
                    style: TextStyle(color: Colors.white60, fontSize: 11),
                  ),
                  subtitle: Text(
                    '${docs.length}',
                    style: const TextStyle(
                      color: green,
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
              ...docs.map((doc) {
                final data = doc.data();
                final minimum = data['minBetLimit'] ?? 0;
                final maximum = data['maxBetLimit'] ?? 0;
                final active = data['isActive'] != false;
                return Card(
                  color: panel,
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: navy,
                      child: const Icon(Icons.person, color: green),
                    ),
                    title: Text(
                      data['displayName']?.toString() ?? 'User',
                      style: const TextStyle(color: pale),
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: Text(
                        '${data['phone'] ?? ''}\nBet Limit: $minimum - $maximum\n${active ? 'ACTIVE' : 'INACTIVE'}\nBetting: ${data['bettingEnabled'] == false ? 'OFF' : 'ON'}',
                        style: const TextStyle(
                          color: Colors.white60,
                          height: 1.5,
                        ),
                      ),
                    ),
                    isThreeLine: true,
                    trailing: !owner ? Row(mainAxisSize: MainAxisSize.min, children: [Switch(value: data['bettingEnabled'] != false, activeColor: green, onChanged: saving ? null : (enabled) async { try { await FirebaseFirestore.instance.collection('userProfiles').doc(doc.id).update({'bettingEnabled': enabled, 'updatedAt': DateTime.now().toUtc().toIso8601String()}); } catch (e) { if (context.mounted) showMessage(context, 'Betting ခွင့်ပြင်မရပါ: $e'); } }), IconButton(onPressed: saving ? null : () => editUserLimits(data, agent!), icon: const Icon(Icons.tune, color: green), tooltip: 'Set User Limits')]) : const Icon(Icons.visibility_outlined, color: green),
                    onTap: !owner && !saving
                        ? () => editUserLimits(data, agent!)
                        : null,
                  ),
                );
              }),
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  'Agent သည် Owner သတ်မှတ်ထားသော Min/Max Range အတွင်း၌သာ User Limit သတ်မှတ်နိုင်ပါသည်။',
                  style: TextStyle(
                    color: Colors.white54,
                    fontSize: 11,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// DEMO POINTS MANAGEMENT — Owner mints to Agents; Agents distribute to assigned Users.
class PointsManagementPage extends StatefulWidget {
  const PointsManagementPage({super.key});
  @override
  State<PointsManagementPage> createState() => _PointsManagementPageState();
}

class _PointsManagementPageState extends State<PointsManagementPage> {
  final amountController = TextEditingController();
  String? selectedUid;
  bool saving = false;
  bool deduct = false;

  @override
  void dispose() {
    amountController.dispose();
    super.dispose();
  }

  Future<void> transfer(Map<String, dynamic> recipient, bool owner) async {
    if (saving) return;
    final user = FirebaseAuth.instance.currentUser;
    final amount = int.tryParse(amountController.text.trim());
    final targetUid = recipient['uid']?.toString() ?? '';
    if (user == null || targetUid.isEmpty || amount == null || amount <= 0) {
      showMessage(context, 'လက်ခံသူနဲ့ မှန်ကန်တဲ့ Points ပမာဏ ထည့်ပါ။');
      return;
    }
    if (owner && recipient['active'] == false) {
      showMessage(context, 'Inactive Agent ကို Points စီမံမပေးနိုင်ပါ။');
      return;
    }
    if (!owner && recipient['agentId']?.toString() != user.uid) {
      showMessage(context, 'ကိုယ့်အောက်က User ကိုသာ Points စီမံနိုင်ပါသည်။');
      return;
    }

    setState(() => saving = true);
    try {
      final db = FirebaseFirestore.instance;
      final targetRef = db.collection('pointsAccounts').doc(targetUid);
      final actorRef = db.collection('pointsAccounts').doc(user.uid);
      final txRef = db.collection('pointsTransactions').doc();
      await db.runTransaction((transaction) async {
        final targetSnapshot = await transaction.get(targetRef);
        final targetData = targetSnapshot.data() ?? <String, dynamic>{};
        final targetBefore = (targetData['balance'] as num?)?.toInt() ?? 0;

        if (owner) {
          if (!AppStore.instance.isOwner) {
            throw StateError('Owner သာ Agent Points ကို စီမံနိုင်ပါသည်။');
          }
          if (deduct && !targetSnapshot.exists) {
            throw StateError('Agent Points Account မရှိသေးပါ။');
          }
          if (targetSnapshot.exists && targetData['role'] != 'agent') {
            throw StateError('လက်ခံသူ Account သည် Agent မဟုတ်ပါ။');
          }
          if (deduct && targetBefore < amount) {
            throw StateError('Agent Points မလုံလောက်ပါ။');
          }
          final targetAfter = deduct ? targetBefore - amount : targetBefore + amount;
          if (targetSnapshot.exists) {
            transaction.update(targetRef, {
              'balance': targetAfter,
              'updatedAt': FieldValue.serverTimestamp(),
              'lastTransactionId': txRef.id,
            });
          } else {
            transaction.set(targetRef, {
              'uid': targetUid,
              'role': 'agent',
              'balance': targetAfter,
              'updatedAt': FieldValue.serverTimestamp(),
              'lastTransactionId': txRef.id,
            });
          }
          transaction.set(txRef, {
            'type': deduct ? 'ownerDebit' : 'ownerCredit',
            'actorUid': user.uid,
            'senderUid': user.uid,
            'senderName': 'Owner',
            'receiverUid': targetUid,
            'receiverName': recipient['name']?.toString() ?? 'Agent',
            'userId': targetUid,
            'agentId': targetUid,
            'amount': amount,
            'senderBefore': 0,
            'senderAfter': 0,
            'receiverBefore': targetBefore,
            'receiverAfter': targetAfter,
            'balanceBefore': targetBefore,
            'balanceAfter': targetAfter,
            'createdAt': FieldValue.serverTimestamp(),
          });
          return;
        }

        final actorSnapshot = await transaction.get(actorRef);
        final targetProfileSnapshot = targetSnapshot.exists
            ? null
            : await transaction.get(
                db.collection('userProfiles').doc(targetUid),
              );
        if (!actorSnapshot.exists || (deduct && !targetSnapshot.exists)) {
          throw StateError('Agent သို့မဟုတ် User Points Account မရှိသေးပါ။');
        }
        final actorData = actorSnapshot.data()!;
        final targetProfile = targetProfileSnapshot?.data();
        final validExistingUserAccount = targetSnapshot.exists &&
            targetData['role'] == 'user' &&
            targetData['agentId']?.toString() == user.uid;
        final validNewUserAccount = !targetSnapshot.exists &&
            targetProfileSnapshot?.exists == true &&
            targetProfile?['role'] == 'user' &&
            targetProfile?['isActive'] == true &&
            targetProfile?['agentId']?.toString() == user.uid;
        if (actorData['role'] != 'agent' ||
            (!validExistingUserAccount && !validNewUserAccount)) {
          throw StateError('ကိုယ့် Agent အောက်ရှိ User Account မဟုတ်ပါ။');
        }
        final agentBefore = (actorData['balance'] as num?)?.toInt() ?? 0;
        if (deduct) {
          if (targetBefore < amount) {
            throw StateError('User Points မလုံလောက်ပါ။');
          }
          final userAfter = targetBefore - amount;
          final agentAfter = agentBefore + amount;
          transaction.update(targetRef, {
            'balance': userAfter,
            'updatedAt': FieldValue.serverTimestamp(),
            'lastTransactionId': txRef.id,
          });
          transaction.update(actorRef, {
            'balance': agentAfter,
            'updatedAt': FieldValue.serverTimestamp(),
            'lastTransactionId': txRef.id,
          });
          transaction.set(txRef, {
            'type': 'agentDebit',
            'actorUid': user.uid,
            'senderUid': targetUid,
            'senderName': recipient['displayName']?.toString() ?? 'User',
            'receiverUid': user.uid,
            'receiverName': AppStore.instance.currentAgent?['name']?.toString() ?? 'Agent',
            'userId': targetUid,
            'agentId': user.uid,
            'amount': amount,
            'senderBefore': targetBefore,
            'senderAfter': userAfter,
            'receiverBefore': agentBefore,
            'receiverAfter': agentAfter,
            'balanceBefore': targetBefore,
            'balanceAfter': userAfter,
            'createdAt': FieldValue.serverTimestamp(),
          });
        } else {
          if (agentBefore < amount) {
            throw StateError('Agent Points မလုံလောက်ပါ။');
          }
          final agentAfter = agentBefore - amount;
          final userAfter = targetBefore + amount;
          transaction.update(actorRef, {
            'balance': agentAfter,
            'updatedAt': FieldValue.serverTimestamp(),
            'lastTransactionId': txRef.id,
          });
          transaction.set(targetRef, {
            'uid': targetUid,
            'role': 'user',
            'agentId': user.uid,
            'balance': userAfter,
            'updatedAt': FieldValue.serverTimestamp(),
            'lastTransactionId': txRef.id,
          });
          transaction.set(txRef, {
            'type': 'transfer',
            'actorUid': user.uid,
            'senderUid': user.uid,
            'senderName': AppStore.instance.currentAgent?['name']?.toString() ?? 'Agent',
            'receiverUid': targetUid,
            'receiverName': recipient['displayName']?.toString() ?? 'User',
            'userId': targetUid,
            'agentId': user.uid,
            'amount': amount,
            'senderBefore': agentBefore,
            'senderAfter': agentAfter,
            'receiverBefore': targetBefore,
            'receiverAfter': userAfter,
            'balanceBefore': targetBefore,
            'balanceAfter': userAfter,
            'createdAt': FieldValue.serverTimestamp(),
          });
        }
      });
      amountController.clear();
      if (!owner) {
        try {
          await AppStore.instance.loadPointsAccount();
        } catch (refreshError) {
          debugPrint('Points balance refresh: $refreshError');
        }
      }
      if (mounted) {
        showMessage(context, deduct
            ? 'Demo Points နုတ်ယူပြီးပါပြီ။'
            : 'Demo Points လွှဲပြောင်းပြီးပါပြီ။');
      }
    } catch (e) {
      if (mounted) showMessage(context, 'Points စီမံမရပါ: ' + e.toString());
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget actionSelector() => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    activeColor: green,
    title: const Text('Points နုတ်ယူမည်', style: TextStyle(color: pale)),
    subtitle: const Text('ပိတ်ထားလျှင် Points ဖြည့်/လွှဲမည်', style: TextStyle(color: Colors.white54, fontSize: 11)),
    value: deduct,
    onChanged: saving ? null : (value) => setState(() => deduct = value),
  );

  Widget amountField() => TextField(
    controller: amountController,
    keyboardType: TextInputType.number,
    decoration: const InputDecoration(labelText: 'Demo Points ပမာဏ', hintText: 'ဥပမာ - 10000', filled: true, fillColor: panel),
  );

  Widget ownerPicker() => AnimatedBuilder(
    animation: AppStore.instance,
    builder: (context, _) {
      final agents = AppStore.instance.agents.where((a) => a['active'] != false).toList();
      if (agents.isEmpty) return const Text('Active Agent မရှိသေးပါ။', style: TextStyle(color: pale));
      final value = agents.any((a) => a['uid']?.toString() == selectedUid) ? selectedUid : agents.first['uid']?.toString();
      final selected = agents.firstWhere((a) => a['uid']?.toString() == value);
      return Column(children: [
        DropdownButtonFormField<String>(
          value: value, decoration: const InputDecoration(labelText: 'Points ဖြည့်မည့် Agent'),
          items: agents.map((a) => DropdownMenuItem(value: a['uid']?.toString(), child: Text(a['name']?.toString() ?? 'Agent'))).toList(),
          onChanged: saving ? null : (v) => setState(() => selectedUid = v),
        ),
        const SizedBox(height: 14), actionSelector(),
        const SizedBox(height: 14), amountField(), const SizedBox(height: 14),
        SizedBox(width: double.infinity, child: ElevatedButton.icon(
          onPressed: saving ? null : () => transfer(selected, true),
          icon: Icon(deduct ? Icons.remove_circle_outline : Icons.add_circle_outline),
          label: Text(saving ? 'PLEASE WAIT...' : (deduct ? 'DEDUCT AGENT POINTS' : 'CREATE & CREDIT POINTS')),
        )),
      ]);
    },
  );

  Widget agentPicker() {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return const SizedBox.shrink();
    final query = FirebaseFirestore.instance.collection('userProfiles').where('agentId', isEqualTo: user.uid);
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: query.snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) return Text('User စာရင်းဖတ်မရပါ: ' + snapshot.error.toString(), style: const TextStyle(color: Colors.orangeAccent));
        if (!snapshot.hasData) return const Center(child: CircularProgressIndicator(color: green));
        final users = snapshot.data!.docs.map((d) => d.data()).where((u) => u['isActive'] != false).toList();
        if (users.isEmpty) return const Text('ကိုယ့်အောက်မှာ Active User မရှိသေးပါ။', style: TextStyle(color: pale));
        final value = users.any((u) => u['uid']?.toString() == selectedUid) ? selectedUid : users.first['uid']?.toString();
        final selected = users.firstWhere((u) => u['uid']?.toString() == value);
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: FirebaseFirestore.instance.collection('pointsAccounts').doc(user.uid).snapshots(),
            builder: (context, account) {
              final balance = (account.data?.data()?['balance'] as num?)?.toInt() ?? 0;
              return Card(color: panel, child: ListTile(
                title: const Text('YOUR AVAILABLE POINTS', style: TextStyle(color: Colors.white60, fontSize: 11)),
                subtitle: Text(balance.toString() + ' PTS', style: const TextStyle(color: green, fontSize: 22, fontWeight: FontWeight.bold)),
              ));
            },
          ),
          DropdownButtonFormField<String>(
            value: value, decoration: const InputDecoration(labelText: 'Points ဖြည့်မည့် User'),
            items: users.map((u) => DropdownMenuItem(value: u['uid']?.toString(), child: Text(u['displayName']?.toString() ?? 'User'))).toList(),
            onChanged: saving ? null : (v) => setState(() => selectedUid = v),
          ),
          const SizedBox(height: 14), actionSelector(),
          const SizedBox(height: 14), amountField(), const SizedBox(height: 14),
          SizedBox(width: double.infinity, child: ElevatedButton.icon(
            onPressed: saving ? null : () => transfer(selected, false),
            icon: Icon(deduct ? Icons.remove_circle_outline : Icons.send),
            label: Text(saving ? 'PLEASE WAIT...' : (deduct ? 'DEDUCT USER POINTS' : 'TRANSFER POINTS')),
          )),
        ]);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final owner = AppStore.instance.isOwner;
    if (!owner && AppStore.instance.currentAgent == null) {
      return const Scaffold(body: Center(child: Text('Active Agent သာ Points လွှဲနိုင်ပါသည်။')));
    }
    return Scaffold(
      appBar: AppBar(title: Text(owner ? 'DEMO POINTS MANAGEMENT' : 'DISTRIBUTE POINTS')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(owner
          ? 'Owner သည် Points ကို အကန့်အသတ်မရှိ ဖန်တီးပြီး Agent များကိုသာ ဖြည့်ပေးနိုင်သည်။'
          : 'ကိုယ့် Agent လက်ကျန်ထဲမှ ကိုယ့်အောက်ရှိ User များကိုသာ လွှဲပေးနိုင်သည်။',
          style: const TextStyle(color: pale, height: 1.5)),
        const SizedBox(height: 18),
        if (owner) ownerPicker() else agentPicker(),
        const SizedBox(height: 18),
        const Text('Demo Points သီးသန့်ဖြစ်ပြီး ငွေသားတန်ဖိုး မရှိပါ။', style: TextStyle(color: Colors.white54, fontSize: 11)),
      ]),
    );
  }
}

// POINTS HISTORY
class PointsHistoryPage extends StatefulWidget {
  const PointsHistoryPage({super.key});

  @override
  State<PointsHistoryPage> createState() => _PointsHistoryPageState();
}

class _PointsHistoryPageState extends State<PointsHistoryPage> {
  String period = 'Today';
  double? firestoreClosingBalance;
  bool viewingAgentHistory = false;
  late Future<List<Map<String, dynamic>>> transactionsFuture;

  @override
  void initState() {
    super.initState();
    transactionsFuture = loadTransactions();
  }

  Future<List<Map<String, dynamic>>> loadTransactions() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return [];

    final db = FirebaseFirestore.instance;
    if (!AppStore.instance.isOwner) {
      final accountSnapshot = await db.collection('pointsAccounts').doc(user.uid).get();
      final account = accountSnapshot.data() ?? <String, dynamic>{};
      viewingAgentHistory = AppStore.instance.currentAgent != null ||
          account['role'] == 'agent';
      firestoreClosingBalance = accountSnapshot.exists
          ? ((account['balance'] as num?)?.toDouble() ?? 0).roundToDouble()
          : null;
    } else {
      viewingAgentHistory = false;
      firestoreClosingBalance = null;
    }
    final collected = <String, Map<String, dynamic>>{};

    if (AppStore.instance.isOwner) {
      final snapshot = await db.collection('pointsTransactions').get();
      for (final doc in snapshot.docs) {
        collected[doc.id] = {...doc.data(), '_documentId': doc.id};
      }
    } else {
      final own = await db.collection('pointsTransactions')
          .where('userId', isEqualTo: user.uid).get();
      for (final doc in own.docs) {
        collected[doc.id] = {...doc.data(), '_documentId': doc.id};
      }

      if (viewingAgentHistory) {
        final forAgent = await db.collection('pointsTransactions')
            .where('agentId', isEqualTo: user.uid).get();
        for (final doc in forAgent.docs) {
          collected[doc.id] = {...doc.data(), '_documentId': doc.id};
        }
      }
    }

    final result = collected.values.toList();
    result.sort((a, b) => transactionDate(b).compareTo(transactionDate(a)));
    return result;
  }

  DateTime transactionDate(Map<String, dynamic> item) {
    final value = item['createdAt'];
    if (value is Timestamp) return value.toDate();
    return DateTime.tryParse(value?.toString() ?? '') ?? DateTime(2000);
  }

  bool matchesPeriod(Map<String, dynamic> item) {
    final date = transactionDate(item);
    final now = DateTime.now();
    if (period == 'Today') {
      return date.year == now.year &&
          date.month == now.month &&
          date.day == now.day;
    }
    if (period == 'Monthly') {
      return date.year == now.year && date.month == now.month;
    }
    return true;
  }

  int signedAmount(Map<String, dynamic> item) {
    final type = item['type']?.toString() ?? '';
    final amount = (item['amount'] as num?)?.toInt() ?? 0;
    final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    final outgoing = (type == 'transfer' || type == 'agentDebit')
        ? item['senderUid']?.toString() == uid
        : isOutgoing(type);
    return outgoing ? -amount : amount;
  }

  int totalFor(List<Map<String, dynamic>> items, bool Function(String) test) {
    return items.fold<int>(0, (sum, item) {
      final type = item['type']?.toString() ?? '';
      return test(type) ? sum + ((item['amount'] as num?)?.toInt() ?? 0) : sum;
    });
  }

  Widget _summaryTile(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(color: Colors.white60, fontSize: 11)),
          const SizedBox(height: 5),
          Text(value, style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 15)),
        ],
      ),
    );
  }

  String transactionLabel(String type) {
    switch (type) {
      case 'credit': return 'Points Credit';
      case 'debit': return 'Points Debit';
      case 'transferIn': return 'Transfer In';
      case 'transferOut': return 'Transfer Out';
      case 'transfer': return 'Points Transfer';
      case 'ownerCredit': return 'Owner Points Credit';
      case 'ownerDebit': return 'Owner Points Deduction';
      case 'agentDebit': return 'Agent User Points Deduction';
      case 'bet': return 'Bet Points';
      case '3dBet': return '3D Bet Points';
      case '3dPayout': return '3D Win Points';
      case 'win': return 'Win Points';
      case 'loss': return 'Loss Points';
      case 'refund': return 'Refund';
      default: return type.isEmpty ? 'Transaction' : type;
    }
  }

  bool isOutgoing(String type) =>
      type == 'debit' || type == 'transferOut' || type == 'ownerDebit' || type == 'agentDebit' || type == 'bet' || type == '3dBet' || type == 'loss';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Points History'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: () => setState(() {
              transactionsFuture = loadTransactions();
            }),
            icon: const Icon(Icons.refresh, color: green),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'Today', label: Text('Today')),
                ButtonSegment(value: 'Monthly', label: Text('Monthly')),
                ButtonSegment(value: 'All', label: Text('All')),
              ],
              selected: {period},
              onSelectionChanged: (value) =>
                  setState(() => period = value.first),
              style: SegmentedButton.styleFrom(
                selectedBackgroundColor: green,
                selectedForegroundColor: navy,
              ),
            ),
          ),
          Expanded(
            child: FutureBuilder<List<Map<String, dynamic>>>(
              future: transactionsFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(
                    child: CircularProgressIndicator(color: green),
                  );
                }
                if (snapshot.hasError) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        'Points History ဖတ်မရပါ။ Firestore Rules နှင့် အင်တာနက်ကို စစ်ဆေးပါ။\n${snapshot.error}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.orangeAccent),
                      ),
                    ),
                  );
                }

                final all = snapshot.data ?? [];
                final filtered = all.where(matchesPeriod).toList();
                final chronological = [...filtered]
                  ..sort((a, b) => transactionDate(a).compareTo(transactionDate(b)));
                final now = DateTime.now();
                final periodStart = period == 'Today'
                    ? DateTime(now.year, now.month, now.day)
                    : (period == 'Monthly'
                        ? DateTime(now.year, now.month, 1)
                        : null);
                int? openingBalance;
                int balanceAfterFor(Map<String, dynamic> item) {
                  final isSenderTransfer = (item['type'] == 'transfer' || item['type'] == 'agentDebit') &&
                      item['senderUid']?.toString() == FirebaseAuth.instance.currentUser?.uid;
                  final isAgentDebitReceiver = item['type'] == 'agentDebit' &&
                      item['receiverUid']?.toString() == FirebaseAuth.instance.currentUser?.uid;
                  return ((isSenderTransfer ? item['senderAfter'] :
                      (isAgentDebitReceiver ? item['receiverAfter'] : item['balanceAfter'])) as num?)?.toInt() ?? 0;
                }
                int balanceBeforeFor(Map<String, dynamic> item) {
                  final isSenderTransfer = (item['type'] == 'transfer' || item['type'] == 'agentDebit') &&
                      item['senderUid']?.toString() == FirebaseAuth.instance.currentUser?.uid;
                  final isAgentDebitReceiver = item['type'] == 'agentDebit' &&
                      item['receiverUid']?.toString() == FirebaseAuth.instance.currentUser?.uid;
                  return ((isSenderTransfer ? item['senderBefore'] :
                      (isAgentDebitReceiver ? item['receiverBefore'] : item['balanceBefore'])) as num?)?.toInt() ??
                      (balanceAfterFor(item) - signedAmount(item));
                }
                // Agent history also includes assigned Users' activity.
                // Calculate the opening balance from the Agent's own ledger only.
                final currentUid = FirebaseAuth.instance.currentUser?.uid ?? '';
                final accountLedger = viewingAgentHistory
                    ? all.where((item) =>
                        item['userId']?.toString() == currentUid ||
                        item['senderUid']?.toString() == currentUid ||
                        item['receiverUid']?.toString() == currentUid).toList()
                    : all;
                final periodAccountLedger = accountLedger
                    .where(matchesPeriod).toList()
                  ..sort((a, b) => transactionDate(a).compareTo(transactionDate(b)));
                if (!AppStore.instance.isOwner) {
                  if (periodStart != null) {
                    final prior = accountLedger.where((item) =>
                      transactionDate(item).isBefore(periodStart)).toList()
                      ..sort((a, b) => transactionDate(b).compareTo(transactionDate(a)));
                    if (prior.isNotEmpty) {
                      openingBalance = balanceAfterFor(prior.first);
                    } else if (periodAccountLedger.isNotEmpty) {
                      openingBalance = balanceBeforeFor(periodAccountLedger.first);
                    }
                  } else if (periodAccountLedger.isNotEmpty) {
                    openingBalance = balanceBeforeFor(periodAccountLedger.first);
                  }
                }
                // Agent summary tiles show only the Agent account's own ledger.
                // Assigned Users' bets/transfers remain visible in the activity list,
                // but must not inflate the Agent's personal totals.
                final summaryItems = viewingAgentHistory
                    ? periodAccountLedger
                    : filtered;
                final recharge = totalFor(summaryItems, (type) =>
                    type == 'credit' || type == 'transferIn' || type == 'refund' || type == 'win' || type == 'ownerCredit' || type == '3dPayout')
                    + summaryItems.where((item) =>
                        (item['type'] == 'transfer' && item['receiverUid']?.toString() == currentUid) ||
                        (item['type'] == 'agentDebit' && item['receiverUid']?.toString() == currentUid))
                        .fold<int>(0, (sum, item) => sum + ((item['amount'] as num?)?.toInt() ?? 0));
                final withdraw = totalFor(summaryItems, (type) =>
                    type == 'debit' || type == 'transferOut')
                    + summaryItems.where((item) =>
                        (item['type'] == 'transfer' && item['senderUid']?.toString() == currentUid) ||
                        (item['type'] == 'agentDebit' && item['senderUid']?.toString() == currentUid) ||
                        (item['type'] == 'ownerDebit' && item['receiverUid']?.toString() == currentUid))
                        .fold<int>(0, (sum, item) => sum + ((item['amount'] as num?)?.toInt() ?? 0));
                final betPoints = totalFor(summaryItems, (type) =>
                    type == 'bet' || type == '3dBet');
                final closingBalance = firestoreClosingBalance?.round();

                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(child: _summaryTile(
                                AppStore.instance.isOwner
                                    ? 'Owner ကိုယ်ပိုင်လက်ကျန်'
                                    : (period == 'Today' ? 'ယခင်လက်ကျန်*' :
                                        (period == 'Monthly' ? 'လအစ လက်ကျန်*' : 'အစလက်ကျန်*')),
                                openingBalance == null
                                    ? (AppStore.instance.isOwner ? 'မသက်ဆိုင်ပါ' : '—')
                                    : '$openingBalance Pts',
                                pale,
                              )),
                              const SizedBox(width: 8),
                              Expanded(child: _summaryTile(
                                'လက်ရှိလက်ကျန်',
                                closingBalance == null
                                    ? (AppStore.instance.isOwner ? 'Owner ကိုယ်ပိုင် Points Account မရှိပါ' : 'Points Account မရှိသေးပါ')
                                    : '$closingBalance Pts',
                                green,
                              )),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(child: _summaryTile('Recharge / ဝင်', '$recharge Pts', green)),
                              const SizedBox(width: 8),
                              Expanded(child: _summaryTile('Withdraw / ထုတ်', '$withdraw Pts', Colors.orangeAccent)),
                            ],
                          ),
                          const SizedBox(height: 8),
                          _summaryTile('Bet Points / လောင်းကြေး', '$betPoints Pts', pale),
                          if (openingBalance == null && !AppStore.instance.isOwner)
                            const Padding(
                              padding: EdgeInsets.only(top: 5),
                              child: Text('မှတ်တမ်းမရှိသေးသဖြင့် ကာလအစလက်ကျန်ကို မတွက်နိုင်ပါ။',
                                style: TextStyle(color: Colors.white54, fontSize: 10)),
                            )
                          else if (openingBalance != null)
                            const Padding(
                              padding: EdgeInsets.only(top: 5),
                              child: Text('* Transaction မှတ်တမ်းအပြည့်အစုံရှိမှသာ ကာလအစလက်ကျန် တိကျပါမည်။',
                                style: TextStyle(color: Colors.white54, fontSize: 10)),
                            ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: filtered.isEmpty
                          ? Center(
                              child: Text(
                                all.isEmpty
                                    ? 'Points Transaction မှတ်တမ်း မရှိသေးပါ။'
                                    : '$period အတွင်း မှတ်တမ်းမရှိပါ။',
                                style: const TextStyle(color: Colors.white60),
                              ),
                            )
                          : ListView.builder(
                        padding: const EdgeInsets.all(12),
                        itemCount: filtered.length,
                        itemBuilder: (context, index) {
                          final item = filtered[index];
                    final type = item['type']?.toString() ?? '';
                    final amount = (item['amount'] as num?)?.toInt() ?? 0;
                    final isSenderTransfer = (type == 'transfer' || type == 'agentDebit') &&
                        item['senderUid']?.toString() == currentUid;
                    final isAgentDebitReceiver = type == 'agentDebit' && item['receiverUid']?.toString() == currentUid;
                    final balanceAfter = ((isSenderTransfer ? item['senderAfter'] :
                        (isAgentDebitReceiver ? item['receiverAfter'] : item['balanceAfter'])) as num?)?.toInt() ?? 0;
                    final date = transactionDate(item);
                    final outgoing = (type == 'transfer' || type == 'agentDebit')
                        ? item['senderUid']?.toString() == currentUid
                        : isOutgoing(type);
                    final relatedName = item['relatedUserName']?.toString() ??
                        ((type == 'transfer' || type == 'agentDebit')
                            ? (isSenderTransfer
                                ? item['receiverName']?.toString()
                                : item['senderName']?.toString()) ?? ''
                            : ((type == 'ownerCredit' || type == 'ownerDebit')
                            ? (AppStore.instance.isOwner
                                ? (item['receiverName']?.toString() ?? '')
                                : 'Owner')
                            : ''));
                    final activityUserName = item['userName']?.toString().isNotEmpty == true
                        ? item['userName'].toString()
                        : (type == '3dPayout' ? '' : (item['senderName']?.toString() ?? ''));

                    return Card(
                      color: panel,
                      margin: const EdgeInsets.only(bottom: 9),
                      child: Padding(
                        padding: const EdgeInsets.all(13),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  outgoing
                                      ? Icons.south_west
                                      : Icons.north_east,
                                  color: outgoing
                                      ? Colors.orangeAccent
                                      : green,
                                  size: 19,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    transactionLabel(type),
                                    style: const TextStyle(
                                      color: pale,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                Text(
                                  '${outgoing ? '-' : '+'}$amount Pts',
                                  style: TextStyle(
                                    color: outgoing
                                        ? Colors.orangeAccent
                                        : green,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 7),
                            if ((item['description']?.toString() ?? '').isNotEmpty)
                              Text(
                                item['description'].toString(),
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                            if (relatedName.isNotEmpty)
                              Text(
                                'Related: $relatedName',
                                style: const TextStyle(
                                  color: Colors.white54,
                                  fontSize: 11,
                                ),
                              ),
                            if (viewingAgentHistory &&
                                item['userId']?.toString() != currentUid &&
                                type != 'transfer' &&
                                type != 'agentDebit' &&
                                activityUserName.isNotEmpty)
                              Text(
                                'User: $activityUserName',
                                style: const TextStyle(
                                  color: Colors.white54,
                                  fontSize: 11,
                                ),
                              ),
                            const SizedBox(height: 7),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  '${date.day}/${date.month}/${date.year}  '
                                  '${date.hour.toString().padLeft(2, '0')}:'
                                  '${date.minute.toString().padLeft(2, '0')}',
                                  style: const TextStyle(
                                    color: Colors.white54,
                                    fontSize: 10,
                                  ),
                                ),
                                Text(
                                  '${viewingAgentHistory && item['userId']?.toString() != currentUid && type != 'transfer' ? 'User Balance' : 'Balance'}: $balanceAfter Pts',
                                  style: const TextStyle(
                                    color: green,
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                          );
                        },
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// HISTORY
class BetHistoryPage extends StatefulWidget {
  const BetHistoryPage({super.key});

  @override
  State<BetHistoryPage> createState() => _BetHistoryPageState();
}

class _BetHistoryPageState extends State<BetHistoryPage> {
  late Future<List<Map<String, dynamic>>> historyFuture;

  @override
  void initState() {
    super.initState();
    historyFuture = loadHistory();
  }

  Future<List<Map<String, dynamic>>> loadHistory() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return [];
    final db = FirebaseFirestore.instance;
    Query<Map<String, dynamic>> query = db.collection('betRecords');
    final store = AppStore.instance;
    if (store.isOwner) {
      // Owner may review all users' records.
    } else if (store.currentAgent != null) {
      query = query.where('agentIdAtPlacement', isEqualTo: user.uid);
    } else {
      query = query.where('userId', isEqualTo: user.uid);
    }
    final snapshot = await query.get();
    final records = snapshot.docs.map((doc) {
      return <String, dynamic>{...doc.data(), 'id': doc.id};
    }).toList();
    DateTime dateOf(Map<String, dynamic> item) {
      final value = item['createdAt'];
      if (value is Timestamp) return value.toDate();
      if (value is DateTime) return value;
      return DateTime.tryParse(value?.toString() ?? '') ?? DateTime(2000);
    }
    records.sort((a, b) => dateOf(b).compareTo(dateOf(a)));
    return records;
  }

  DateTime dateOf(Map<String, dynamic> item) {
    final value = item['createdAt'];
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;
    return DateTime.tryParse(value?.toString() ?? '') ?? DateTime(2000);
  }

  @override
  Widget build(BuildContext context) {
    final store = AppStore.instance;
    return Scaffold(
      appBar: AppBar(
        title: const Text('My Bet History'),
        actions: [
          IconButton(
            onPressed: () => setState(() => historyFuture = loadHistory()),
            icon: const Icon(Icons.refresh, color: green),
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: historyFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator(color: green));
          }
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  'Bet History ဖတ်မရပါ။ Firestore Rules နှင့် Internet ကို စစ်ဆေးပါ။\n${snapshot.error}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.orangeAccent),
                ),
              ),
            );
          }
          final records = snapshot.data ?? [];
          if (records.isEmpty) {
            return const Center(
              child: Text('Bet History မရှိသေးပါ။',
                style: TextStyle(color: Colors.white60)),
            );
          }
          return ListView.builder(
            padding: const EdgeInsets.all(12),
            itemCount: records.length,
            itemBuilder: (context, index) {
              final r = records[index];
              final selections = (r['selections'] as List?) ?? [];
              final date = dateOf(r);
              return Card(
                color: panel,
                margin: const EdgeInsets.only(bottom: 12),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(r['betType']?.toString() ?? r['type']?.toString() ?? '',
                            style: const TextStyle(color: green,
                              fontWeight: FontWeight.bold, fontSize: 16)),
                          Text(r['status']?.toString() ?? 'pending',
                            style: const TextStyle(color: Colors.orangeAccent, fontSize: 10)),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        '${date.day}/${date.month}/${date.year} '
                        '${date.hour.toString().padLeft(2, '0')}:'
                        '${date.minute.toString().padLeft(2, '0')}',
                        style: const TextStyle(color: Colors.white54, fontSize: 11),
                      ),
                      if (store.isOwner || store.currentAgent != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            'User: ${r['userName']?.toString() ?? r['userId']?.toString() ?? '—'}',
                            style: const TextStyle(color: Colors.white54, fontSize: 11),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          'Agent: ${(r['agentNameAtPlacement']?.toString() ?? '').isNotEmpty ? r['agentNameAtPlacement'] : '—'}',
                          style: const TextStyle(color: Colors.white54, fontSize: 11),
                        ),
                      ),
                      const Divider(color: Colors.white24),
                      ...selections.map((selection) {
                        final item = Map<String, dynamic>.from(selection as Map);
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(item['match']?.toString() ?? '',
                                style: const TextStyle(color: Colors.white60, fontSize: 11)),
                              const SizedBox(height: 3),
                              Text(item['team']?.toString() ?? '',
                                style: const TextStyle(color: pale, fontWeight: FontWeight.bold)),
                              Text('ကြေး ${item['odds']} • ${item['type']}',
                                style: const TextStyle(color: green, fontSize: 11)),
                            ],
                          ),
                        );
                      }),
                      const Divider(color: Colors.white24),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('BET AMT', style: TextStyle(color: pale)),
                          Text('${((r['stake'] ?? 0) as num).toStringAsFixed(0)} PTS',
                            style: const TextStyle(color: green,
                              fontWeight: FontWeight.bold, fontSize: 16)),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

// ADMIN LOGIN
class AdminLoginPage extends StatefulWidget {
  const AdminLoginPage({super.key});

  @override
  State<AdminLoginPage> createState() => _AdminLoginPageState();
}

class _AdminLoginPageState extends State<AdminLoginPage> {
  final emailController = TextEditingController();
  final passwordController = TextEditingController();
  bool loading = false;

  @override
  void dispose() {
    emailController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  Future<void> login() async {
    setState(() => loading = true);
    try {
      final credential =
          await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: emailController.text.trim(),
        password: passwordController.text,
      );

      if (!mounted) return;

      if (credential.user?.uid != adminUid) {
        await FirebaseAuth.instance.signOut();
        throw Exception('Owner account မဟုတ်ပါ။');
      }

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const AdminPage()),
      );
    } catch (e) {
      if (mounted) showMessage(context, 'Login မအောင်မြင်ပါ: $e');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Owner Login')),
    body: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(
            Icons.admin_panel_settings,
            color: green,
            size: 65,
          ),
          const SizedBox(height: 20),
          TextField(
            controller: emailController,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(
              labelText: 'Email',
              filled: true,
              fillColor: panel,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: passwordController,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Password',
              filled: true,
              fillColor: panel,
            ),
          ),
          const SizedBox(height: 20),
          ElevatedButton(
            onPressed: loading ? null : login,
            style: ElevatedButton.styleFrom(
              backgroundColor: green,
              foregroundColor: navy,
              minimumSize: const Size(double.infinity, 48),
            ),
            child: Text(loading ? 'Please wait...' : 'LOGIN'),
          ),
        ],
      ),
    ),
  );
}

// ADMIN PAGE
class AdminPage extends StatefulWidget {
  const AdminPage({super.key});

  @override
  State<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> {
  final titleController = TextEditingController();
  final messageController = TextEditingController();
  final imageUrlController = TextEditingController();
  bool saving = false;

  @override
  void initState() {
    super.initState();
    loadAdminAgents();
  }

  Future<void> loadAdminAgents() async {
    final store = AppStore.instance;
    if (!store.isOwner) return;
    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('app_config')
          .doc('main')
          .get();
      final data = snapshot.data() ?? {};
      if (data['agents'] is List) {
        await store.migrateLegacyAgents(data['agents'] as List);
      }
      await store.loadPrivateAgents();
    } catch (e) {
      debugPrint('Admin Agent migration/load: $e');
      if (mounted) {
        showMessage(
          context,
          'Agent Data ဖတ်/ပြောင်းမရပါ။ Firestore Rules ကို အရင် Deploy လုပ်ထားကြောင်း စစ်ဆေးပါ။',
        );
      }
    }
  }

  Future<void> deleteAnnouncement() async {
    if (!AppStore.instance.isOwner) return;
    setState(() => saving = true);
    try {
      await FirebaseFirestore.instance.collection('app_config').doc('main').set(
        {'announcements': <Map<String, dynamic>>[]},
        SetOptions(merge: true),
      );
      if (mounted) showMessage(context, 'Announcement ဖျက်ပြီးပါပြီ။');
    } catch (e) {
      if (mounted) showMessage(context, 'ဖျက်မရပါ: $e');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  void loadAnnouncementForEdit() {
    final list = AppStore.instance.announcements;
    if (list.isEmpty) return;
    final item = list.first;
    titleController.text = item['title']?.toString() ?? '';
    messageController.text = item['message']?.toString() ?? '';
    imageUrlController.text = item['imageUrl']?.toString() ?? '';
  }

  // Announcement အသစ်သိမ်းတိုင်း အဟောင်းကို အစားထိုးမည်။
  Future<void> saveAnnouncement() async {
    final title = titleController.text.trim();
    final message = messageController.text.trim();
    final imageUrl = imageUrlController.text.trim();

    if (title.isEmpty || message.isEmpty) {
      showMessage(context, 'ခေါင်းစဉ်နဲ့ စာသား ဖြည့်ပါ။');
      return;
    }

    setState(() => saving = true);

    try {
      final ref = FirebaseFirestore.instance
          .collection('app_config')
          .doc('main');

      final announcement = {
        'title': title,
        'message': message,
        if (imageUrl.isNotEmpty) 'imageUrl': imageUrl,
        'createdAt': DateTime.now().toIso8601String(),
      };

      await ref.set(
        {
          'announcements': [announcement],
        },
        SetOptions(merge: true),
      );

      titleController.clear();
      messageController.clear();
      imageUrlController.clear();

      if (mounted) {
        showMessage(
          context,
          'Announcement အသစ် အစားထိုးသိမ်းပြီးပါပြီ။',
        );
      }
    } catch (e) {
      if (mounted) {
        showMessage(context, 'သိမ်းမရပါ: $e');
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  void dispose() {
    titleController.dispose();
    messageController.dispose();
    imageUrlController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Owner Dashboard'),
      actions: [
        IconButton(
          icon: const Icon(Icons.logout),
          onPressed: () async {
            await FirebaseAuth.instance.signOut();
            if (context.mounted) {
              Navigator.of(context).popUntil((route) => route.isFirst);
            }
          },
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Announcement Management',
          style: TextStyle(
            color: green,
            fontWeight: FontWeight.bold,
            fontSize: 18,
          ),
        ),
        const SizedBox(height: 15),
        TextField(
          controller: titleController,
          decoration: const InputDecoration(
            labelText: 'Announcement Title',
            filled: true,
            fillColor: panel,
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: messageController,
          maxLines: 4,
          decoration: const InputDecoration(
            labelText: 'Announcement Message',
            filled: true,
            fillColor: panel,
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: imageUrlController,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            labelText: 'Announcement Image URL (Optional)',
            hintText: 'https://...',
            filled: true,
            fillColor: panel,
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: saving ? null : loadAnnouncementForEdit,
                icon: const Icon(Icons.edit),
                label: const Text('LOAD CURRENT'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: saving ? null : deleteAnnouncement,
                icon: const Icon(Icons.delete_outline),
                label: const Text('DELETE'),
                style: OutlinedButton.styleFrom(foregroundColor: Colors.redAccent),
              ),
            ),
          ],
        ),
        const SizedBox(height: 25),
        const Divider(color: Colors.white24),
        const Text(
          'Owner Management',
          style: TextStyle(
            color: green,
            fontSize: 17,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 10),
        _adminTile(
          'Competition Management',
          Icons.emoji_events,
          () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const CompetitionManagementPage(),
              ),
            );
          },
        ),
        _adminTile(
          'Agent Management',
          Icons.support_agent,
          () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const AgentManagementPage(),
              ),
            );
          },
        ),
        _adminTile(
          'User Management',
          Icons.people_outline,
          () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const UserManagementPage(),
              ),
            );
          },
        ),
        _adminTile(
          '3D Draw Management',
          Icons.confirmation_number,
          () => Navigator.push(context, MaterialPageRoute(
            builder: (_) => const ThreeDDrawManagementPage(),
          )),
        ),
        _adminTile(
          'Activity History',
          Icons.history,
          () => Navigator.push(context, MaterialPageRoute(
            builder: (_) => const PointsHistoryPage(),
          )),
        ),
        _adminTile(
          'Demo Points Management',
          Icons.account_balance_wallet,
          () => Navigator.push(context, MaterialPageRoute(
            builder: (_) => const PointsManagementPage(),
          )),
        ),
      ],
    ),
  );

  Widget _adminTile(String title, IconData icon, VoidCallback tap) =>
      Card(
        color: panel,
        child: ListTile(
          leading: Icon(icon, color: green),
          title: Text(title, style: const TextStyle(color: pale)),
          trailing: const Icon(Icons.chevron_right, color: green),
          onTap: tap,
        ),
      );
}

// 3D DEMO — Firestore-backed demo stakes and Owner-published results.
class ThreeDDemoPage extends StatefulWidget {
  const ThreeDDemoPage({super.key});
  @override
  State<ThreeDDemoPage> createState() => _ThreeDDemoPageState();
}

class _ThreeDDemoPageState extends State<ThreeDDemoPage> {
  final numberController = TextEditingController();
  final amountController = TextEditingController();
  List<Map<String, dynamic>> bets = [];
  bool loading = true;
  bool saving = false;
  bool settling = false;
  bool checkingPendingDraws = false;
  bool viewingAllBets = false;
  bool viewingAgentBets = false;

  CollectionReference<Map<String, dynamic>> get betsRef =>
      FirebaseFirestore.instance.collection('threeDBets');

  @override
  void initState() {
    super.initState();
    loadBets();
  }

  Future<void> loadBets() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      if (mounted) setState(() => loading = false);
      return;
    }
    try {
      Query<Map<String, dynamic>> query = betsRef;
      viewingAllBets = AppStore.instance.isOwner;
      viewingAgentBets = false;
      if (viewingAllBets) {
        // Owner can review every 3D bet record.
      } else {
        // Read the account role as well as AppStore state because the Agent
        // list may still be loading when this page first opens.
        final accountSnapshot = await FirebaseFirestore.instance
            .collection('pointsAccounts').doc(user.uid).get();
        final isAgentAccount = AppStore.instance.currentAgent != null ||
            accountSnapshot.data()?['role'] == 'agent';
        if (isAgentAccount) {
          viewingAgentBets = true;
          query = query.where('agentIdAtPlacement', isEqualTo: user.uid);
        } else {
          query = query.where('userId', isEqualTo: user.uid);
        }
      }
      final snapshot = await query.get();
      bets = snapshot.docs.map((doc) => {
        ...doc.data(),
        'id': doc.id,
        'settled': doc.data()['settled'] == true,
      }).toList();
      bets.sort((a, b) {
        final left = a['createdAt'];
        final right = b['createdAt'];
        if (left is Timestamp && right is Timestamp) {
          return right.compareTo(left);
        }
        return 0;
      });
    } catch (e) {
      debugPrint('3D bets load: $e');
      if (mounted) showMessage(context, '3D မှတ်တမ်း ဖတ်မရပါ။ Firestore Rules / Index စစ်ဆေးပါ။');
    } finally {
      if (mounted) setState(() => loading = false);
    }
    await settlePublishedPendingDraws();
  }

  // Recheck archived draws when a user returns after being offline.
  Future<void> settlePublishedPendingDraws() async {
    if (checkingPendingDraws || settling || !mounted) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    // Only the signed-in account's own bets may be settled from this screen.
    final pendingDrawIds = bets
        .where((bet) => bet['userId']?.toString() == user.uid &&
            bet['settled'] != true)
        .map((bet) => bet['drawId']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toSet();
    if (pendingDrawIds.isEmpty) return;

    checkingPendingDraws = true;
    try {
      for (final drawId in pendingDrawIds) {
        final snapshot = await FirebaseFirestore.instance
            .collection('threeDDraws').doc(drawId).get();
        final archivedDraw = snapshot.data();
        if (archivedDraw == null) continue;
        final winner = archivedDraw['winningNumber']?.toString() ?? '';
        if (archivedDraw['isOpen'] == false &&
            RegExp(r'^\d{3}$').hasMatch(winner)) {
          await settle({...archivedDraw, 'id': drawId});
        }
      }
    } catch (e) {
      debugPrint('3D pending draw settlement check: $e');
    } finally {
      checkingPendingDraws = false;
    }
  }

  Future<void> placeBet(Map<String, dynamic> draw) async {
    if (saving) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || AppStore.instance.isOwner) {
      showMessage(context, 'User သို့မဟုတ် Agent အကောင့်ဖြင့် Login ဝင်ပါ။');
      return;
    }
    final number = numberController.text.trim();
    final amount = int.tryParse(amountController.text.trim());
    if (!RegExp(r'^\d{3}$').hasMatch(number)) {
      showMessage(context, 'နံပါတ်ကို 000 မှ 999 အတွင်း သုံးလုံးတိတိ ထည့်ပါ။');
      return;
    }
    if (amount == null || amount < 1 || amount > 5000) {
      showMessage(context, 'တစ်နံပါတ်လျှင် အများဆုံး 5,000 Demo Points အထိသာ ထိုးနိုင်ပါတယ်။');
      return;
    }
    final drawId = draw['id']?.toString() ?? '';
    if (drawId.isEmpty || draw['isOpen'] != true ||
        (draw['winningNumber']?.toString() ?? '').isNotEmpty) {
      showMessage(context, 'လက်ရှိ 3D ထိုးကြေး လက်ခံနေခြင်း မရှိပါ။');
      return;
    }

    setState(() => saving = true);
    final db = FirebaseFirestore.instance;
    final accountRef = db.collection('pointsAccounts').doc(user.uid);
    final drawRef = db.collection('threeDDraws').doc(drawId);
    final profileRef = db.collection('userProfiles').doc(user.uid);
    try {
      final profileSnapshot = await profileRef.get();
      final profile = profileSnapshot.data() ?? {};
      if (AppStore.instance.currentAgent != null) {
        final agentSnapshot = await db.collection('agents').doc(user.uid).get();
        final agentData = agentSnapshot.data();
        if (!agentSnapshot.exists || agentData == null || agentData['active'] != true || agentData['bettingEnabled'] == false) {
          throw StateError('Owner က Agent Betting ခွင့်ကို ပိတ်ထားပါသည်။');
        }
      } else {
        if (!profileSnapshot.exists || profile['role'] != 'user' || profile['isActive'] == false || profile['bettingEnabled'] == false) {
          throw StateError('သင့် Agent က Betting ခွင့်ကို ပိတ်ထားပါသည်။');
        }
      }
      final assignedAgentId = profile['agentId']?.toString() ?? '';
      if (assignedAgentId.isNotEmpty) {
        final agentCode = profile['agentCode']?.toString() ?? '';
        final linkedAgentSnapshot = agentCode.isEmpty
            ? null
            : await db.collection('agentCodes').doc(agentCode).get();
        final linkedAgent = linkedAgentSnapshot?.data();
        if (linkedAgentSnapshot == null || !linkedAgentSnapshot.exists ||
            linkedAgent == null || linkedAgent['uid'] != assignedAgentId ||
            linkedAgent['active'] != true || linkedAgent['bettingEnabled'] == false) {
          throw StateError('သင့် Agent က Betting ခွင့်ကို ပိတ်ထားပါသည်။');
        }
      }
      final agentIdAtPlacement = assignedAgentId.isNotEmpty
          ? assignedAgentId
          : (AppStore.instance.currentAgent != null ? user.uid : '');
      final agentNameAtPlacement = assignedAgentId.isNotEmpty
          ? (profile['agentName']?.toString() ?? '')
          : (AppStore.instance.currentAgent?['name']?.toString() ?? '');
      final counterId = user.uid + '_' + drawId + '_' + number;
      final counterRef = db.collection('threeDUserCounters').doc(counterId);
      final betRef = betsRef.doc();
      final txRef = db.collection('pointsTransactions').doc();

      await db.runTransaction((transaction) async {
        final accountSnapshot = await transaction.get(accountRef);
        final counterSnapshot = await transaction.get(counterRef);
        final drawSnapshot = await transaction.get(drawRef);
        if (!accountSnapshot.exists) {
          throw StateError('Demo Points Account မရှိသေးပါ။ Agent ထံမှ Points လက်ခံပါ။');
        }
        final account = accountSnapshot.data()!;
        final liveDraw = drawSnapshot.data() ?? <String, dynamic>{};
        if (liveDraw['id']?.toString() != drawId ||
            liveDraw['isOpen'] != true ||
            (liveDraw['winningNumber']?.toString() ?? '').isNotEmpty) {
          throw StateError('Draw ပိတ်သွားပါပြီ။ ပြန်စစ်ဆေးပါ။');
        }
        final before = (account['balance'] as num?)?.toDouble() ?? 0;
        if (before < amount) throw StateError('Demo Points မလုံလောက်ပါ။');
        final previousStake = counterSnapshot.exists
            ? ((counterSnapshot.data()?['totalStake'] as num?)?.toInt() ?? 0)
            : 0;
        if (previousStake + amount > 5000) {
          throw StateError('ရွေးထားသောနံပါတ်အတွက် တစ်ဦးလျှင် စုစုပေါင်း 5,000 ထက် မကျော်ရပါ။');
        }
        final after = before - amount;
        transaction.update(accountRef, {
          'balance': after,
          'updatedAt': FieldValue.serverTimestamp(),
          'lastTransactionId': txRef.id,
        });
        transaction.set(counterRef, {
          'uid': user.uid,
          'userId': user.uid,
          'drawId': drawId,
          'number': number,
          'totalStake': previousStake + amount,
          'lastBetId': betRef.id,
          'updatedAt': FieldValue.serverTimestamp(),
        });
        transaction.set(betRef, {
          'userId': user.uid,
          'userName': profile['displayName']?.toString()
              ?? profile['name']?.toString()
              ?? AppStore.instance.currentAgent?['name']?.toString()
              ?? '',
          'agentIdAtPlacement': agentIdAtPlacement,
          'agentNameAtPlacement': agentNameAtPlacement,
          'drawId': drawId,
          'drawDate': liveDraw['drawDate']?.toString() ?? '',
          'number': number,
          'amount': amount,
          'settled': false,
          'won': false,
          'payout': 0,
          'counterId': counterId,
          'pointsTransactionId': txRef.id,
          'createdAt': FieldValue.serverTimestamp(),
        });
        transaction.set(txRef, {
          'type': '3dBet',
          'actorUid': user.uid,
          'senderUid': user.uid,
          'receiverUid': '',
          'senderName': profile['displayName']?.toString()
              ?? AppStore.instance.currentAgent?['name']?.toString()
              ?? 'Account',
          'receiverName': '',
          'userId': user.uid,
          'agentId': agentIdAtPlacement,
          'amount': amount,
          'senderBefore': before,
          'senderAfter': after,
          'receiverBefore': 0,
          'receiverAfter': 0,
          'balanceBefore': before,
          'balanceAfter': after,
          'drawId': drawId,
          'threeDBetId': betRef.id,
          'counterId': counterId,
          'number': number,
          'createdAt': FieldValue.serverTimestamp(),
        });
      });
      numberController.clear();
      amountController.clear();
      try {
        await AppStore.instance.loadPointsAccount();
      } catch (refreshError) {
        debugPrint('3D bet balance refresh: $refreshError');
      }
      await loadBets();
      if (mounted) showMessage(context, '3D Demo ထိုးကြေး လက်ခံပြီးပါပြီ။');
    } catch (e) {
      debugPrint('3D bet transaction: $e');
      if (mounted) showMessage(context, e is StateError
          ? e.message.toString()
          : 'ထိုးကြေးသိမ်းမရပါ။ Internet / Firestore Rules စစ်ဆေးပါ။');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> settle(Map<String, dynamic> draw) async {
    final user = FirebaseAuth.instance.currentUser;
    final drawId = draw['id']?.toString() ?? '';
    final winner = draw['winningNumber']?.toString() ?? '';
    if (user == null || drawId.isEmpty ||
        !RegExp(r'^\d{3}$').hasMatch(winner) || settling) return;

    settling = true;
    var totalPayout = 0;
    try {
      final userBets = await betsRef
          .where('userId', isEqualTo: user.uid)
          .get();
      final pending = userBets.docs.where((doc) =>
          doc.data()['drawId']?.toString() == drawId &&
          doc.data()['settled'] != true);
      for (final betDoc in pending) {
        final db = FirebaseFirestore.instance;
        final betRef = betDoc.reference;
        final accountRef = db.collection('pointsAccounts').doc(user.uid);
        final drawRef = db.collection('threeDDraws').doc(drawId);
        final txRef = db.collection('pointsTransactions').doc();
        var credited = 0;
        await db.runTransaction((transaction) async {
          final betSnapshot = await transaction.get(betRef);
          final accountSnapshot = await transaction.get(accountRef);
          final drawSnapshot = await transaction.get(drawRef);
          if (!betSnapshot.exists || !accountSnapshot.exists) return;
          final bet = betSnapshot.data()!;
          if (bet['settled'] == true) return;
          final liveDraw = drawSnapshot.data() ?? <String, dynamic>{};
          if (liveDraw['id']?.toString() != drawId ||
              liveDraw['isOpen'] == true ||
              liveDraw['winningNumber']?.toString() != winner) {
            throw StateError('Owner ထုတ်ပြန်ထားသော Draw Result နှင့် မကိုက်ညီပါ။');
          }
          final stake = (bet['amount'] as num?)?.toInt() ?? 0;
          final won = bet['number']?.toString() == winner;
          final payout = won ? stake * 550 : 0;
          final account = accountSnapshot.data()!;
          final before = (account['balance'] as num?)?.toDouble() ?? 0;
          final after = before + payout;
          transaction.update(betRef, {
            'settled': true,
            'won': won,
            'winningNumber': winner,
            'payout': payout,
            'settledAt': FieldValue.serverTimestamp(),
            if (payout > 0) 'settlementTransactionId': txRef.id,
          });
          if (payout > 0) {
            transaction.update(accountRef, {
              'balance': after,
              'updatedAt': FieldValue.serverTimestamp(),
              'lastTransactionId': txRef.id,
            });
            transaction.set(txRef, {
              'type': '3dPayout',
              'actorUid': user.uid,
              'senderUid': '',
              'receiverUid': user.uid,
              'senderName': '3D Demo',
              'receiverName': 'Account',
              'userName': bet['userName']?.toString() ?? '',
              'userId': user.uid,
              'agentId': bet['agentIdAtPlacement']?.toString() ?? '',
              'amount': payout,
              'senderBefore': 0,
              'senderAfter': 0,
              'receiverBefore': before,
              'receiverAfter': after,
              'balanceBefore': before,
              'balanceAfter': after,
              'drawId': drawId,
              'threeDBetId': betRef.id,
              'number': bet['number']?.toString() ?? '',
              'createdAt': FieldValue.serverTimestamp(),
            });
          }
          credited = payout;
        });
        totalPayout += credited;
      }
      try {
        await AppStore.instance.loadPointsAccount();
      } catch (refreshError) {
        debugPrint('3D payout balance refresh: $refreshError');
      }
      await loadBets();
      if (mounted && totalPayout > 0) {
        showMessage(context, 'အနိုင်ရ Demo Points ' + totalPayout.toString() + ' ပြန်ပေးပြီးပါပြီ။');
      }
    } catch (e) {
      debugPrint('3D settlement: $e');
      if (mounted) showMessage(context, '3D ဆုကြေးရှင်းတမ်း မပြီးသေးပါ။ နောက်တစ်ကြိမ် ပြန်စမ်းပါ။');
    } finally {
      settling = false;
    }
  }

  @override
  void dispose() {
    numberController.dispose();
    amountController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return const Scaffold(body: Center(child: Text('အရင် Login ဝင်ပါ။')));
    }
    return Scaffold(
      appBar: AppBar(title: const Text('3D DEMO')),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance.collection('app_config').doc('main').snapshots(),
        builder: (context, snapshot) {
          final config = snapshot.data?.data() ?? {};
          final draw = config['threeDDraw'] is Map
            ? Map<String, dynamic>.from(config['threeDDraw'] as Map)
            : <String, dynamic>{};
          if (draw.isNotEmpty &&
              (draw['winningNumber']?.toString() ?? '').isNotEmpty &&
              !settling &&
              bets.any((bet) =>
                bet['userId']?.toString() == user.uid &&
                bet['drawId']?.toString() == draw['id']?.toString() &&
                bet['settled'] != true)) {
            WidgetsBinding.instance.addPostFrameCallback((_) => settle(draw));
          }
          final isOpen = draw['isOpen'] == true &&
            (draw['winningNumber']?.toString() ?? '').isEmpty;
          final drawId = draw['id']?.toString() ?? '';
          final chosen = numberController.text.trim();
          final used = bets.where((b) =>
            b['userId']?.toString() == user.uid &&
            b['drawId']?.toString() == drawId &&
            b['number']?.toString() == chosen
          ).fold<int>(0, (sum, b) => sum + ((b['amount'] as num?)?.toInt() ?? 0));
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                color: panel,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('လက်ကျန် Demo Points', style: TextStyle(color: pale)),
                      const SizedBox(height: 5),
                      AnimatedBuilder(
                        animation: AppStore.instance,
                        builder: (context, _) => Text(
                          AppStore.instance.balance.toStringAsFixed(0),
                          style: const TextStyle(color: green, fontSize: 26, fontWeight: FontWeight.bold),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text('Draw ရက်စွဲ: ' + (draw['drawDate']?.toString() ?? 'မရှိသေးပါ'),
                        style: const TextStyle(color: pale)),
                      Text(isOpen ? 'ထိုးကြေး လက်ခံနေသည်' :
                        (draw.isEmpty ? 'Draw မရှိသေးပါ' : 'ထိုးကြေး ပိတ်ထားသည်'),
                        style: TextStyle(color: isOpen ? green : Colors.orangeAccent)),
                    ],
                  ),
                ),
              ),
              if (isOpen && !AppStore.instance.isOwner) ...[
                TextField(controller: numberController, keyboardType: TextInputType.number,
                  maxLength: 3, onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(labelText: 'နံပါတ် (000–999)', counterText: '')),
                TextField(controller: amountController, keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'ထိုးမည့် Demo Points (အများဆုံး 5,000)')),
                const SizedBox(height: 6),
                Text('ရွေးထားသောနံပါတ် ထိုးပြီး: ' + used.toString() + ' / 5,000',
                  style: const TextStyle(color: pale)),
                const SizedBox(height: 10),
                SizedBox(width: double.infinity, child: ElevatedButton(
                  onPressed: saving ? null : () => placeBet(draw),
                  child: Text(saving ? 'သိမ်းဆည်းနေသည်...' : 'ထိုးမည်'),
                )),
              ] else if (isOpen && AppStore.instance.isOwner) ...[
                const Card(
                  color: panel,
                  child: Padding(
                    padding: EdgeInsets.all(14),
                    child: Text(
                      'Owner App မှ ပွဲစဉ်နှင့် 3D ရလဒ်များကို ကြည့်ရှုနိုင်သော်လည်း Betting လုပ်ခွင့်မရှိပါ။',
                      style: TextStyle(color: pale),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ] else if ((draw['winningNumber']?.toString() ?? '').isNotEmpty) ...[
                Card(color: panel, child: ListTile(
                  title: const Text('ထွက်ဂဏန်း', style: TextStyle(color: pale)),
                  trailing: Text(draw['winningNumber'].toString(),
                    style: const TextStyle(color: green, fontSize: 28, fontWeight: FontWeight.bold)),
                )),
                const Text('နံပါတ်မှန်လျှင် ထိုးကြေး × 550 ဆ ပြန်ပေးပါသည်။',
                  style: TextStyle(color: pale)),
              ],
              const SizedBox(height: 18),
              Text(
                viewingAllBets
                    ? 'အသုံးပြုသူအားလုံး၏ 3D မှတ်တမ်း'
                    : (viewingAgentBets
                        ? 'မိမိ Agent အောက်ရှိ User များ၏ 3D မှတ်တမ်း'
                        : 'ကျွန်ုပ်၏ 3D မှတ်တမ်း'),
                style: const TextStyle(color: green, fontSize: 17, fontWeight: FontWeight.bold),
              ),
              if (loading) const Center(child: CircularProgressIndicator())
              else if (bets.isEmpty) const Text('မှတ်တမ်း မရှိသေးပါ။', style: TextStyle(color: pale))
              else ...bets.take(30).map((bet) {
                final won = bet['won'] == true;
                return Card(color: panel, child: ListTile(
                  title: Text(bet['number'].toString() + ' • ' + bet['amount'].toString() + ' pts',
                    style: const TextStyle(color: pale, fontWeight: FontWeight.bold)),
                  subtitle: Text(
                    ((viewingAllBets || viewingAgentBets)
                        ? ((bet['userName']?.toString().isNotEmpty == true)
                            ? bet['userName'].toString()
                            : (bet['userId']?.toString() ?? 'User'))
                        : (bet['drawDate'] ?? '').toString()) +
                    ((viewingAllBets || viewingAgentBets)
                        ? ' • ' + (bet['drawDate'] ?? '').toString()
                        : '') +
                    ' • ' +
                    (bet['settled'] == true ? (won ? 'အနိုင်' : 'ရှုံး') : 'စောင့်ဆိုင်းဆဲ'),
                    style: const TextStyle(color: pale),
                  ),
                  trailing: Text(won ? '+' + (bet['payout'] ?? 0).toString() : '—',
                    style: TextStyle(color: won ? green : pale)),
                ));
              }),
              const SizedBox(height: 12),
              const Text('Demo Points သီးသန့်ဖြစ်ပြီး ထိုးကြေး၊ ဆုကြေးနှင့် မှတ်တမ်းများကို Firestore တွင် သိမ်းဆည်းထားပါသည်။',
                style: TextStyle(color: Colors.orangeAccent, fontSize: 12)),
            ],
          );
        },
      ),
    );
  }
}
class ThreeDDrawManagementPage extends StatefulWidget {
  const ThreeDDrawManagementPage({super.key});
  @override
  State<ThreeDDrawManagementPage> createState() => _ThreeDDrawManagementPageState();
}

class _ThreeDDrawManagementPageState extends State<ThreeDDrawManagementPage> {
  @override
  void initState() {
    super.initState();
    syncCurrentDrawArchive();
  }

  Future<void> syncCurrentDrawArchive() async {
    if (!AppStore.instance.isOwner) return;
    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('app_config').doc('main').get();
      final raw = snapshot.data()?['threeDDraw'];
      if (raw is! Map) return;
      final draw = Map<String, dynamic>.from(raw);
      final id = draw['id']?.toString() ?? '';
      if (id.isEmpty) return;
      final archiveRef = FirebaseFirestore.instance
          .collection('threeDDraws').doc(id);
      final archive = await archiveRef.get();
      if (!archive.exists) await archiveRef.set(draw);
    } catch (e) {
      debugPrint('3D draw archive migration: $e');
    }
  }

  final dateController = TextEditingController(
    text: DateTime.now().toIso8601String().substring(0, 10),
  );
  final winnerController = TextEditingController();
  bool saving = false;

  DocumentReference<Map<String, dynamic>> get drawRef =>
    FirebaseFirestore.instance.collection('app_config').doc('main');

  Future<void> updateDraw(Map<String, dynamic> current, Map<String, dynamic> changes) async {
    if (!AppStore.instance.isOwner) {
      showMessage(context, 'Owner သာ 3D Draw ကို စီမံနိုင်ပါသည်။');
      return;
    }
    setState(() => saving = true);
    try {
      final updated = Map<String, dynamic>.from(current)..addAll(changes);
      updated['updatedAt'] = DateTime.now().toIso8601String();
      final batch = FirebaseFirestore.instance.batch();
      batch.set(drawRef, {'threeDDraw': updated}, SetOptions(merge: true));
      final drawId = updated['id']?.toString() ?? '';
      if (drawId.isNotEmpty) {
        batch.set(
          FirebaseFirestore.instance.collection('threeDDraws').doc(drawId),
          updated,
          SetOptions(merge: true),
        );
      }
      await batch.commit();
      if (mounted) showMessage(context, '3D Draw ပြင်ဆင်ပြီးပါပြီ။');
    } catch (e) {
      if (mounted) showMessage(context, 'သိမ်းမရပါ: ' + e.toString());
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> createDraw() async {
    if (!AppStore.instance.isOwner) return;
    final date = dateController.text.trim();
    if (date.isEmpty) {
      showMessage(context, 'Draw ရက်စွဲ ထည့်ပါ။');
      return;
    }
    try {
      final snapshot = await drawRef.get();
      final previous = snapshot.data()?['threeDDraw'];
      if (previous is Map && (previous['winningNumber']?.toString() ?? '').isEmpty) {
        showMessage(context, 'လက်ရှိ Draw Result မထုတ်ရသေးပါ။ Result ထုတ်ပြီးမှ Draw အသစ်ဖွင့်ပါ။');
        return;
      }
    } catch (e) {
      showMessage(context, 'Draw စစ်ဆေးမရပါ: ' + e.toString());
      return;
    }
    winnerController.clear();
    await updateDraw({}, {
      'id': DateTime.now().microsecondsSinceEpoch.toString(),
      'drawDate': date,
      'winningNumber': '',
      'isOpen': true,
      'createdAt': DateTime.now().toIso8601String(),
    });
  }

  Future<void> publishResult(Map<String, dynamic> current) async {
    final winner = winnerController.text.trim();
    if (!RegExp(r'^\d{3}$').hasMatch(winner)) {
      showMessage(context, 'အနိုင်ရနံပါတ်ကို 000–999 အတွင်း သုံးလုံးတိတိ ထည့်ပါ။');
      return;
    }
    if (current['isOpen'] == true) {
      showMessage(context, 'အရင်ဆုံး ထိုးကြေးပိတ်ပြီးမှ Result ထုတ်ပါ။');
      return;
    }
    await updateDraw(current, {
      'winningNumber': winner,
      'isOpen': false,
      'resultConfirmedAt': DateTime.now().toIso8601String(),
    });
    winnerController.clear();
  }

  @override
  void dispose() {
    dateController.dispose();
    winnerController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!AppStore.instance.isOwner) {
      return const Scaffold(body: Center(child: Text('Owner သာ အသုံးပြုနိုင်ပါသည်။')));
    }
    return Scaffold(
      appBar: AppBar(title: const Text('3D DRAW MANAGEMENT')),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: drawRef.snapshots(),
        builder: (context, snapshot) {
          final config = snapshot.data?.data() ?? {};
          final draw = config['threeDDraw'] is Map
            ? Map<String, dynamic>.from(config['threeDDraw'] as Map)
            : <String, dynamic>{};
          final exists = draw.isNotEmpty;
          final isOpen = draw['isOpen'] == true;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text('Draw အသစ်ဖန်တီးရန်',
                style: TextStyle(color: green, fontSize: 17, fontWeight: FontWeight.bold)),
              TextField(controller: dateController,
                decoration: const InputDecoration(labelText: 'Draw Date (YYYY-MM-DD)')),
              const SizedBox(height: 10),
              SizedBox(width: double.infinity, child: ElevatedButton(
                onPressed: saving ? null : createDraw,
                child: const Text('DRAW အသစ်ဖွင့်မည်'),
              )),
              const Divider(color: Colors.white24),
              const Text('လက်ရှိ Draw',
                style: TextStyle(color: green, fontSize: 17, fontWeight: FontWeight.bold)),
              if (!exists)
                const Text('Draw မရှိသေးပါ။', style: TextStyle(color: pale))
              else ...[
                Card(color: panel, child: ListTile(
                  title: Text(draw['drawDate']?.toString() ?? '', style: const TextStyle(color: pale)),
                  subtitle: Text(isOpen ? 'ထိုးကြေးဖွင့်ထားသည်' : 'ထိုးကြေးပိတ်ထားသည်',
                    style: TextStyle(color: isOpen ? green : Colors.orangeAccent)),
                  trailing: Text((draw['winningNumber']?.toString() ?? '').isNotEmpty
                    ? draw['winningNumber'].toString() : '---',
                    style: const TextStyle(color: green, fontSize: 24, fontWeight: FontWeight.bold)),
                )),
                if (isOpen) SizedBox(width: double.infinity, child: OutlinedButton(
                  onPressed: saving ? null : () => updateDraw(draw, {'isOpen': false}),
                  child: const Text('ထိုးကြေးပိတ်မည်'),
                )),
                if (!isOpen && (draw['winningNumber']?.toString() ?? '').isEmpty) ...[
                  TextField(controller: winnerController, keyboardType: TextInputType.number,
                    maxLength: 3, decoration: const InputDecoration(labelText: 'အနိုင်ရနံပါတ် (000–999)', counterText: '')),
                  SizedBox(width: double.infinity, child: ElevatedButton(
                    onPressed: saving ? null : () => publishResult(draw),
                    child: const Text('RESULT ထုတ်ပြန်မည်'),
                  )),
                ],
              ],
              const SizedBox(height: 12),
              const Text('နံပါတ်မှန်လျှင် ထိုးကြေး × 550 ဆ ပြန်ပေးမည်။',
                style: TextStyle(color: pale)),
            ],
          );
        },
      ),
    );
  }
}

// AGENT MANAGEMENT
class AgentManagementPage extends StatefulWidget {
  const AgentManagementPage({super.key});

  @override
  State<AgentManagementPage> createState() =>
      _AgentManagementPageState();
}

class _AgentManagementPageState extends State<AgentManagementPage> {
  bool saving = false;

  Future<void> createAgent() async {
    if (!AppStore.instance.isOwner) {
      showMessage(context, 'Owner သာ Agent ဖန်တီးနိုင်ပါသည်။');
      return;
    }

    final name = TextEditingController();
    final phone = TextEditingController();
    final password = TextEditingController();
    final minLimit = TextEditingController(text: '0');
    final maxLimit = TextEditingController(text: '100000');

    final result = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: panel,
        title: const Text(
          'CREATE AGENT',
          style: TextStyle(color: green),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                decoration: const InputDecoration(
                  labelText: 'Agent Name',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Phone Number',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: password,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Password (အနည်းဆုံး ၆ လုံး)',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: minLimit,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Agent Minimum Limit',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: maxLimit,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Agent Maximum Limit',
                  filled: true,
                  fillColor: navy,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: green,
              foregroundColor: navy,
            ),
            onPressed: () => Navigator.pop(d, true),
            child: const Text('CREATE'),
          ),
        ],
      ),
    );

    if (result != true) {
      name.dispose();
      phone.dispose();
      password.dispose();
      minLimit.dispose();
      maxLimit.dispose();
      return;
    }

    final agentName = name.text.trim();
    final number = normalizePhone(phone.text);
    final pass = password.text;
    final minimum = double.tryParse(minLimit.text.trim()) ?? -1;
    final limit = double.tryParse(maxLimit.text.trim()) ?? 0;

    name.dispose();
    phone.dispose();
    password.dispose();
    minLimit.dispose();
    maxLimit.dispose();

    if (agentName.isEmpty) {
      showMessage(context, 'Agent Name ထည့်ပါ။');
      return;
    }
    if (number.length < 7 || number.length > 15) {
      showMessage(context, 'မှန်ကန်တဲ့ ဖုန်းနံပါတ် ထည့်ပါ။');
      return;
    }
    if (pass.length < 6) {
      showMessage(context, 'Password အနည်းဆုံး ၆ လုံး ထည့်ပါ။');
      return;
    }
    if (minimum < 0 || limit <= 0 || minimum > limit) {
      showMessage(context, 'Minimum / Maximum Limit တန်ဖိုး မှန်ကန်စွာ ထည့်ပါ။');
      return;
    }

    final email = phoneToEmail(number);
    FirebaseApp? secondaryApp;
    FirebaseAuth? secondaryAuth;
    UserCredential? credential;
    bool metadataSaved = false;
    bool createdAuthAccount = false;

    setState(() => saving = true);

    try {
      try {
        secondaryApp = Firebase.app('agentCreator');
      } catch (_) {
        secondaryApp = await Firebase.initializeApp(
          name: 'agentCreator',
          options: Firebase.app().options,
        );
      }

      secondaryAuth = FirebaseAuth.instanceFor(app: secondaryApp);

      // Reuse an existing Firebase Auth account when its phone number was
      // created by an earlier app version. This restores the missing Agent
      // profile without creating a second account or changing its password.
      try {
        credential = await secondaryAuth.createUserWithEmailAndPassword(
          email: email,
          password: pass,
        );
        createdAuthAccount = true;
      } on FirebaseAuthException catch (authError) {
        if (authError.code != 'email-already-in-use') rethrow;
        try {
          credential = await secondaryAuth.signInWithEmailAndPassword(
            email: email,
            password: pass,
          );
        } on FirebaseAuthException catch (signInError) {
          if (mounted) {
            final message = signInError.code == 'wrong-password' ||
                    signInError.code == 'invalid-credential'
                ? 'ဒီဖုန်းနံပါတ်အကောင့် ရှိပြီးသားပါ။ အရင် Agent Password အဟောင်းကို မှန်ကန်စွာ ထည့်ပါ။'
                : 'ရှိပြီးသားအကောင့်သို့ ဝင်မရပါ: ${signInError.message ?? signInError.code}';
            showMessage(context, message);
          }
          return;
        }
      }

      final agentUid = credential?.user?.uid;
      if (agentUid == null || agentUid.isEmpty) {
        throw StateError('Agent အကောင့် UID မရရှိပါ။');
      }

      final usedCodes = AppStore.instance.agents
          .map((a) => a['agentCode']?.toString())
          .whereType<String>()
          .toSet();
      final random = Random.secure();
      String agentCode;
      do {
        agentCode = (100000 + random.nextInt(900000)).toString();
      } while (usedCodes.contains(agentCode));

      final agent = <String, dynamic>{
        'uid': agentUid,
        'agentCode': agentCode,
        'name': agentName,
        'phone': number,
        'email': email,
        'minLimit': minimum,
        'maxLimit': limit,
        'active': true,
        'bettingEnabled': true,
        'createdAt': DateTime.now().toIso8601String(),
      };

      AppStore.instance.agents.removeWhere(
        (a) => a['uid']?.toString() == agentUid ||
            normalizePhone(a['phone']?.toString() ?? '') == number,
      );
      AppStore.instance.agents.add(agent);
      await AppStore.instance.saveAgents();
      metadataSaved = true;

      if (mounted) {
        showMessage(
          context,
          'Agent အကောင့်ကို ${createdAuthAccount ? 'ဖန်တီး' : 'ပြန်လည်ချိတ်ဆက်'}ပြီး စာရင်းသိမ်းပြီးပါပြီ။',
        );
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        showMessage(context, 'Agent ဖန်တီးမရပါ: ${e.message ?? e.code}');
      }
    } catch (e) {
      if (!metadataSaved && createdAuthAccount && credential?.user != null) {
        try {
          await credential!.user!.delete();
        } catch (_) {}
      }
      if (mounted) showMessage(context, 'Agent သိမ်းမရပါ: $e');
    } finally {
      try {
        await secondaryAuth?.signOut();
      } catch (_) {}
      try {
        await secondaryApp?.delete();
      } catch (_) {}
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> editAgent(Map<String, dynamic> agent) async {
    if (!AppStore.instance.isOwner) {
      showMessage(context, 'Owner သာ ပြင်ဆင်နိုင်ပါသည်။');
      return;
    }

    final min = TextEditingController(
      text: (agent['minLimit'] ?? 0).toString(),
    );
    final max = TextEditingController(
      text: (agent['maxLimit'] ?? 0).toString(),
    );
    bool active = agent['active'] != false;
    bool bettingEnabled = agent['bettingEnabled'] != false;

    final result = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setDialog) => AlertDialog(
          backgroundColor: panel,
          title: const Text(
            'EDIT AGENT SETTINGS',
            style: TextStyle(color: green),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                agent['name']?.toString() ?? '',
                style: const TextStyle(
                  color: pale,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: min,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Minimum Limit',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: max,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Maximum Limit (Owner Ceiling)',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              SwitchListTile(value: bettingEnabled, activeColor: green, title: const Text('Agent Betting ခွင့်ပြု', style: TextStyle(color: pale)), subtitle: const Text('ပိတ်ပါက Agent ကိုယ်တိုင် Betting မလုပ်နိုင်ပါ', style: TextStyle(color: Colors.white54, fontSize: 11)), onChanged: (v) => setDialog(() => bettingEnabled = v)),
              SwitchListTile(
                value: active,
                activeColor: green,
                title: const Text(
                  'Active',
                  style: TextStyle(color: pale),
                ),
                onChanged: (v) => setDialog(() => active = v),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d, false),
              child: const Text('CANCEL'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: green,
                foregroundColor: navy,
              ),
              onPressed: () => Navigator.pop(d, true),
              child: const Text('SAVE'),
            ),
          ],
        ),
      ),
    );

    if (result == true) {
      final minValue = double.tryParse(min.text.trim());
      final maxValue = double.tryParse(max.text.trim());

      if (minValue == null ||
          maxValue == null ||
          minValue < 0 ||
          maxValue <= 0 ||
          minValue > maxValue) {
        showMessage(context, 'Limit တန်ဖိုးများ မှန်ကန်စွာ ထည့်ပါ။');
      } else {
        setState(() => saving = true);
        try {
          final index = AppStore.instance.agents.indexWhere(
            (a) => a['uid'] == agent['uid'],
          );

          if (index >= 0) {
            AppStore.instance.agents[index]['minLimit'] = minValue;
            AppStore.instance.agents[index]['maxLimit'] = maxValue;
            AppStore.instance.agents[index]['active'] = active;
            AppStore.instance.agents[index]['bettingEnabled'] = bettingEnabled;
            await AppStore.instance.saveAgents();
          }

          if (mounted) {
            showMessage(context, 'Agent Limit ပြင်ဆင်ပြီးပါပြီ။');
          }
        } catch (e) {
          if (mounted) showMessage(context, 'ပြင်ဆင်မရပါ: $e');
        } finally {
          if (mounted) setState(() => saving = false);
        }
      }
    }

    min.dispose();
    max.dispose();
  }

  Future<void> removeAgent(Map<String, dynamic> agent) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: panel,
        title: const Text('REMOVE AGENT?'),
        content: Text(
          '${agent['name']} ကို Agent စာရင်းမှ ဖယ်ရှားမှာ သေချာပါသလား?',
          style: const TextStyle(color: pale),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
            ),
            onPressed: () => Navigator.pop(d, true),
            child: const Text('REMOVE'),
          ),
        ],
      ),
    );

    if (yes != true) return;

    setState(() => saving = true);
    try {
      final uid = agent['uid']?.toString() ?? '';
      final code = agent['agentCode']?.toString() ?? '';
      final db = FirebaseFirestore.instance;
      final batch = db.batch();
      if (uid.isNotEmpty) batch.delete(db.collection('agents').doc(uid));
      if (code.isNotEmpty) batch.delete(db.collection('agentCodes').doc(code));
      AppStore.instance.agents.removeWhere((a) => a['uid'] == uid);
      batch.set(
        db.collection('app_config').doc('main'),
        {'agents': FieldValue.delete()},
        SetOptions(merge: true),
      );
      await batch.commit();
      AppStore.instance.notifyListeners();

      if (mounted) {
        showMessage(
          context,
          'Agent ကို စာရင်းမှ ဖယ်ရှားပြီးပါပြီ။',
        );
      }
    } catch (e) {
      if (mounted) showMessage(context, 'ဖယ်ရှားမရပါ: $e');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = AppStore.instance;

    if (!store.isOwner) {
      return Scaffold(
        appBar: AppBar(title: const Text('Agent Management')),
        body: const Center(
          child: Text(
            'Owner သာ Agent Management ကို အသုံးပြုနိုင်ပါသည်။',
            style: TextStyle(color: Colors.redAccent),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Agent Management'),
        actions: [
          IconButton(
            onPressed: saving ? null : createAgent,
            icon: const Icon(Icons.person_add, color: green),
            tooltip: 'Create Agent',
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: green,
        foregroundColor: navy,
        onPressed: saving ? null : createAgent,
        icon: const Icon(Icons.add),
        label: const Text('CREATE AGENT'),
      ),
      body: AnimatedBuilder(
        animation: store,
        builder: (context, _) {
          if (store.agents.isEmpty) {
            return const Center(
              child: Text(
                'Agent မရှိသေးပါ။ + ကိုနှိပ်ပြီး Agent အသစ်ဖန်တီးပါ။',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white60),
              ),
            );
          }

          return ListView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 90),
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: panel,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'Total Agents: ${store.agents.length}',
                  style: const TextStyle(
                    color: green,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              ...store.agents.map((agent) {
                final active = agent['active'] != false;
                return Card(
                  color: panel,
                  margin: const EdgeInsets.only(bottom: 10),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const CircleAvatar(
                              backgroundColor: navy,
                              child: Icon(
                                Icons.support_agent,
                                color: green,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    agent['name']?.toString() ?? '',
                                    style: const TextStyle(
                                      color: pale,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16,
                                    ),
                                  ),
                                  Text(
                                    agent['phone']?.toString() ?? '',
                                    style: const TextStyle(
                                      color: Colors.white60,
                                      fontSize: 12,
                                    ),
                                  ),
                                  Text(
                                    agent['bettingEnabled'] == false ? 'BETTING DISABLED' : 'BETTING ENABLED',
                                    style: TextStyle(
                                      color: agent['bettingEnabled'] == false ? Colors.redAccent : Colors.lightGreenAccent,
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  if ((agent['agentCode']?.toString() ?? '').isNotEmpty)
                                    SelectableText(
                                      'Agent Code: ${agent['agentCode']}',
                                      style: const TextStyle(
                                        color: green,
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: active
                                    ? green.withOpacity(.15)
                                    : Colors.red.withOpacity(.15),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                active ? 'ACTIVE' : 'INACTIVE',
                                style: TextStyle(
                                  color: active
                                      ? green
                                      : Colors.redAccent,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const Divider(color: Colors.white24),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Minimum Limit',
                              style: TextStyle(color: Colors.white60),
                            ),
                            Text(
                              '${agent['minLimit'] ?? 0}',
                              style: const TextStyle(color: pale),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Owner Maximum Limit',
                              style: TextStyle(color: Colors.white60),
                            ),
                            Text(
                              '${agent['maxLimit'] ?? 0}',
                              style: const TextStyle(
                                color: green,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: saving
                                    ? null
                                    : () => editAgent(agent),
                                icon: const Icon(Icons.edit, size: 17),
                                label: const Text('EDIT SETTINGS'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: green,
                                  side: const BorderSide(color: green),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            IconButton(
                              onPressed: saving
                                  ? null
                                  : () => removeAgent(agent),
                              icon: const Icon(
                                Icons.delete_outline,
                                color: Colors.redAccent,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }),
              const SizedBox(height: 12),
              const Text(
                'မှတ်ချက် - Agent ကို ဖယ်ရှားခြင်းသည် Agent စာရင်းထဲမှ Metadata ကိုသာ ဖယ်ရှားခြင်းဖြစ်ပြီး Firebase Authentication အကောင့်ကို မဖျက်ပါ။ Active/Inactive သည် လက်ရှိတွင် စာရင်းအခြေအနေကိုသာ ပြသပါသည်။',
                style: TextStyle(
                  color: Colors.orangeAccent,
                  fontSize: 11,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// COMPETITION MANAGEMENT
class CompetitionManagementPage extends StatefulWidget {
  const CompetitionManagementPage({super.key});

  @override
  State<CompetitionManagementPage> createState() =>
      _CompetitionManagementPageState();
}

class _CompetitionManagementPageState
    extends State<CompetitionManagementPage> {
  bool saving = false;

  Future<void> editCompetition({Map<String, dynamic>? old}) async {
    final name = TextEditingController(
      text: old?['name']?.toString() ?? '',
    );
    final country = TextEditingController(
      text: old?['country']?.toString() ?? '',
    );
    final category = TextEditingController(
      text: old?['category']?.toString() ?? 'League',
    );
    final rank = TextEditingController(
      text: old?['rank']?.toString() ?? '99',
    );

    bool topFive = old?['topFive'] == true;
    bool active = old?['active'] != false;

    final result = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setDialog) => AlertDialog(
          backgroundColor: panel,
          title: Text(
            old == null ? 'ADD COMPETITION' : 'EDIT COMPETITION',
            style: const TextStyle(color: green),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: name,
                  decoration: const InputDecoration(
                    labelText: 'League / Competition Name',
                    filled: true,
                    fillColor: navy,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: country,
                  decoration: const InputDecoration(
                    labelText: 'Country / Region',
                    filled: true,
                    fillColor: navy,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: category,
                  decoration: const InputDecoration(
                    labelText: 'Category (League / Cup / International)',
                    filled: true,
                    fillColor: navy,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: rank,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'League Rank (1 = highest)',
                    filled: true,
                    fillColor: navy,
                  ),
                ),
                CheckboxListTile(
                  value: topFive,
                  activeColor: green,
                  title: const Text(
                    'Top 5 League',
                    style: TextStyle(color: pale),
                  ),
                  onChanged: (v) => setDialog(
                    () => topFive = v ?? false,
                  ),
                ),
                CheckboxListTile(
                  value: active,
                  activeColor: green,
                  title: const Text(
                    'Active / Show in App',
                    style: TextStyle(color: pale),
                  ),
                  onChanged: (v) => setDialog(
                    () => active = v ?? true,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d, false),
              child: const Text('CANCEL'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: green,
                foregroundColor: navy,
              ),
              onPressed: () => Navigator.pop(d, true),
              child: const Text('SAVE'),
            ),
          ],
        ),
      ),
    );

    if (result != true) {
      name.dispose();
      country.dispose();
      category.dispose();
      rank.dispose();
      return;
    }

    if (name.text.trim().isEmpty) {
      showMessage(context, 'Competition Name ထည့်ပါ။');
      name.dispose();
      country.dispose();
      category.dispose();
      rank.dispose();
      return;
    }

    final store = AppStore.instance;
    final item = <String, dynamic>{
      'id': old?['id'] ?? DateTime.now().microsecondsSinceEpoch.toString(),
      'name': name.text.trim(),
      'country': country.text.trim(),
      'category': category.text.trim().isEmpty
          ? 'League'
          : category.text.trim(),
      'rank': int.tryParse(rank.text.trim()) ?? 99,
      'topFive': topFive,
      'active': active,
    };

    name.dispose();
    country.dispose();
    category.dispose();
    rank.dispose();

    setState(() => saving = true);
    try {
      if (old == null) {
        store.competitions.add(item);
      } else {
        final index = store.competitions.indexWhere(
          (e) => e['id'] == old['id'],
        );
        if (index >= 0) store.competitions[index] = item;
      }

      await store.saveCompetitions();
      if (mounted) showMessage(context, 'Competition သိမ်းပြီးပါပြီ။');
    } catch (e) {
      if (mounted) showMessage(context, 'သိမ်းမရပါ: $e');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> deleteCompetition(Map<String, dynamic> item) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: panel,
        title: const Text('DELETE COMPETITION?'),
        content: Text(
          '${item['name']} ကို ဖျက်မှာ သေချာပါသလား?',
          style: const TextStyle(color: pale),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(d, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
            ),
            child: const Text('DELETE'),
          ),
        ],
      ),
    );

    if (yes != true) return;

    final store = AppStore.instance;
    setState(() => saving = true);
    try {
      store.competitions.removeWhere((e) => e['id'] == item['id']);
      await store.saveCompetitions();
      if (mounted) showMessage(context, 'ဖျက်ပြီးပါပြီ။');
    } catch (e) {
      if (mounted) showMessage(context, 'ဖျက်မရပါ: $e');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = AppStore.instance;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Competition Management'),
        actions: [
          IconButton(
            onPressed: saving ? null : () => editCompetition(),
            icon: const Icon(Icons.add_circle, color: green),
            tooltip: 'Add Competition',
          ),
        ],
      ),
      body: AnimatedBuilder(
        animation: store,
        builder: (context, _) {
          final list = [...store.competitions];
          list.sort((a, b) {
            final ar = (a['rank'] as num?)?.toInt() ?? 999;
            final br = (b['rank'] as num?)?.toInt() ?? 999;
            return ar.compareTo(br);
          });

          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              const Text(
                'League / Cup / International ပြိုင်ပွဲများကို စီမံပါ။',
                style: TextStyle(color: Colors.white60),
              ),
              const SizedBox(height: 12),
              if (list.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(25),
                  child: Text(
                    'Competition မရှိသေးပါ။ + ကိုနှိပ်ပြီး ထည့်ပါ။',
                    textAlign: TextAlign.center,
                  ),
                ),
              ...list.map((item) => Card(
                color: panel,
                child: ListTile(
                  title: Text(
                    item['name']?.toString() ?? '',
                    style: const TextStyle(
                      color: pale,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  subtitle: Text(
                    '${item['country'] ?? ''} • '
                    '${item['category'] ?? 'League'} • '
                    'Rank ${item['rank'] ?? 99}\n'
                    '${item['active'] == false ? 'Hidden' : 'Active'}'
                    '${item['topFive'] == true ? ' • Top 5' : ''}',
                    style: const TextStyle(
                      color: Colors.white60,
                      fontSize: 11,
                    ),
                  ),
                  isThreeLine: true,
                  trailing: PopupMenuButton<String>(
                    onSelected: (v) {
                      if (v == 'edit') {
                        editCompetition(old: item);
                      } else if (v == 'delete') {
                        deleteCompetition(item);
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'edit',
                        child: Text('Edit'),
                      ),
                      PopupMenuItem(
                        value: 'delete',
                        child: Text('Delete'),
                      ),
                    ],
                  ),
                ),
              )),
              const SizedBox(height: 12),
              const Text(
                'မှတ်ချက် - ဒီစာရင်းက Competition အမည်နှင့် စီစဉ်ပုံအတွက်ဖြစ်ပြီး ပွဲစဉ်အသစ်များကို API သို့မဟုတ် Top Match Management မှ နောက်အဆင့်တွင် ချိတ်ဆက်ပါမည်။',
                style: TextStyle(
                  color: Colors.orangeAccent,
                  fontSize: 11,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
).hasMatch(winner)) return 0;
  if (bet == winner) return 550;
  final betDigits = bet.split('')..sort();
  final winnerDigits = winner.split('')..sort();
  if (betDigits.join() == winnerDigits.join()) return 10;
  if (bet.substring(0, 2) == winner.substring(0, 2) && (int.parse(bet[2]) - int.parse(winner[2])).abs() == 1) return 10;
  return 0;
}

int timeValue(String value) {
  try {
    final parts = value.trim().split(' ');
    final hm = parts[0].split(':');
    var hour = int.parse(hm[0]);
    final minute = int.parse(hm[1]);
    final period = parts.length > 1 ? parts[1].toUpperCase() : '';
    if (period == 'PM' && hour != 12) hour += 12;
    if (period == 'AM' && hour == 12) hour = 0;
    return hour * 60 + minute;
  } catch (_) {
    return 99999;
  }
}

class AppStore extends ChangeNotifier {
  AppStore._();
  static final instance = AppStore._();

  double balance = 1000;
  bool english = false;
  String slipType = 'Single';
  bool sortByTime = false;

  final List<Map<String, dynamic>> slip = [];
  final List<Map<String, dynamic>> betHistory = [];
  List<Map<String, dynamic>> announcements = [];
  List<Map<String, dynamic>> competitions = [];
  List<Map<String, dynamic>> agents = [];
  String? lastBetError;

  Map<String, dynamic>? get currentAgent {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return null;
    for (final agent in agents) {
      if (agent['uid']?.toString() == uid) return agent;
    }
    return null;
  }

  final List<Map<String, dynamic>> matches = [
    {
      'id': 'm1',
      'league': 'England - Premier League',
      'time': '7:30 PM',
      'home': 'Chelsea',
      'away': 'Aston Villa',
      'handicapTeam': 'Aston Villa',
      'handicap': 'L-80',
      'overUnder': '2-100'
    },
    {
      'id': 'm2',
      'league': 'Spain - La Liga',
      'time': '8:00 PM',
      'home': 'Real Madrid',
      'away': 'Barcelona',
      'handicapTeam': 'Real Madrid',
      'handicap': '1+80',
      'overUnder': '3+50'
    },
    {
      'id': 'm3',
      'league': 'Italy - Serie A',
      'time': '9:00 PM',
      'home': 'Inter Milan',
      'away': 'AC Milan',
      'handicapTeam': 'Inter Milan',
      'handicap': 'L-50',
      'overUnder': '2-50'
    },
    {
      'id': 'm4',
      'league': 'Germany - Bundesliga',
      'time': '10:00 PM',
      'home': 'Bayern Munich',
      'away': 'Dortmund',
      'handicapTeam': 'Bayern Munich',
      'handicap': '1-80',
      'overUnder': '3-50'
    },
    {
      'id': 'm5',
      'league': 'France - Ligue 1',
      'time': '10:30 PM',
      'home': 'PSG',
      'away': 'Marseille',
      'handicapTeam': 'PSG',
      'handicap': '1+50',
      'overUnder': '3+80'
    },
  ];

  bool get isOwner =>
      FirebaseAuth.instance.currentUser?.uid == adminUid;

  List<String> get leagueNames {
    final names = <String>{};
    for (final m in matches) {
      names.add(m['league'].toString());
    }
    for (final c in competitions) {
      if (c['active'] != false) {
        names.add(c['name'].toString());
      }
    }
    return names.toList();
  }

  int rankOf(String name) {
    for (final c in competitions) {
      if (c['name'] == name) {
        return (c['rank'] as num?)?.toInt() ?? 999;
      }
    }
    final defaults = [
      'England - Premier League',
      'Spain - La Liga',
      'Italy - Serie A',
      'Germany - Bundesliga',
      'France - Ligue 1',
    ];
    final index = defaults.indexOf(name);
    return index < 0 ? 999 : index + 1;
  }

  bool isTopFive(String name) => rankOf(name) <= 5;

  bool pointsAccountLoaded = false;
  String? pointsAccountListeningUid;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
      pointsAccountSubscription;
  String? agentsListeningUid;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>?
      agentsCollectionSubscription;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
      ownAgentSubscription;
  String? pointsAccountError;

  Future<void> loadPointsAccount() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    try {
      if (pointsAccountListeningUid != user.uid) {
        await pointsAccountSubscription?.cancel();
        pointsAccountSubscription = null;
        pointsAccountListeningUid = user.uid;
        pointsAccountLoaded = false;
        balance = 0;
        pointsAccountError = null;
        notifyListeners();
      }

      if (isOwner) {
        await pointsAccountSubscription?.cancel();
        pointsAccountSubscription = null;
        balance = 0;
        pointsAccountLoaded = true;
        pointsAccountError = null;
        notifyListeners();
        return;
      }

      final accountRef = FirebaseFirestore.instance
          .collection('pointsAccounts').doc(user.uid);
      final snapshot = await accountRef.get();
      if (FirebaseAuth.instance.currentUser?.uid != user.uid ||
          pointsAccountListeningUid != user.uid) return;

      balance = snapshot.exists
          ? ((snapshot.data()?['balance'] as num?)?.toDouble() ?? 0)
          : 0;
      pointsAccountLoaded = true;
      pointsAccountError = snapshot.exists
          ? null
          : 'Demo Points Account မရှိသေးပါ။ Agent ထံမှ Points လက်ခံပြီးမှ အသုံးပြုနိုင်ပါသည်။';

      if (pointsAccountSubscription == null) {
        pointsAccountSubscription = accountRef.snapshots().listen((liveSnapshot) {
          if (FirebaseAuth.instance.currentUser?.uid != user.uid ||
              pointsAccountListeningUid != user.uid) return;
          balance = liveSnapshot.exists
              ? ((liveSnapshot.data()?['balance'] as num?)?.toDouble() ?? 0)
              : 0;
          pointsAccountError = liveSnapshot.exists
              ? null
              : 'Demo Points Account မရှိသေးပါ။ Agent ထံမှ Points လက်ခံပြီးမှ အသုံးပြုနိုင်ပါသည်။';
          pointsAccountLoaded = true;
          notifyListeners();
        }, onError: (Object error) {
          if (FirebaseAuth.instance.currentUser?.uid != user.uid ||
              pointsAccountListeningUid != user.uid) return;
          pointsAccountError = 'Demo Points လက်ကျန် Update မရပါ။';
          debugPrint('Points account listener: $error');
          notifyListeners();
        });
      }
      notifyListeners();
    } catch (e) {
      if (FirebaseAuth.instance.currentUser?.uid == user.uid) {
        pointsAccountLoaded = false;
        pointsAccountError = 'Demo Points လက်ကျန် ဖတ်မရပါ။ Internet / Firestore Rules စစ်ဆေးပါ။';
        debugPrint('Points account load: $e');
        notifyListeners();
      }
      rethrow;
    }
  }

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    balance = 0;
    pointsAccountLoaded = false;
    english = p.getBool('english') ?? false;

    final saved = p.getString('betHistory');
    if (saved != null) {
      try {
        final data = jsonDecode(saved);
        if (data is List) {
          betHistory.addAll(
            data.map((e) => Map<String, dynamic>.from(e)),
          );
        }
      } catch (e) {
        debugPrint('History load: $e');
      }
    }

    try {
      final ref = FirebaseFirestore.instance
          .collection('app_config')
          .doc('main');

      final snapshot = await ref.get();
      final data = snapshot.data() ?? {};

      if (data['announcements'] is List) {
        announcements = List<Map<String, dynamic>>.from(
          (data['announcements'] as List)
              .map((e) => Map<String, dynamic>.from(e)),
        );
      }

      if (data['competitions'] is List) {
        competitions = List<Map<String, dynamic>>.from(
          (data['competitions'] as List)
              .map((e) => Map<String, dynamic>.from(e)),
        );
      }

      if (isOwner && data['agents'] is List) {
        await migrateLegacyAgents(data['agents'] as List);
      }
      await loadPrivateAgents();
      ref.snapshots().listen((s) {
        if (!s.exists) return;
        final d = s.data() ?? {};

        if (d['announcements'] is List) {
          announcements = List<Map<String, dynamic>>.from(
            (d['announcements'] as List)
                .map((e) => Map<String, dynamic>.from(e)),
          );
        }

        if (d['competitions'] is List) {
          competitions = List<Map<String, dynamic>>.from(
            (d['competitions'] as List)
                .map((e) => Map<String, dynamic>.from(e)),
          );
        }

        notifyListeners();
      });
    } catch (e) {
      debugPrint('Firestore load: $e');
    }

    notifyListeners();
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    // Demo Points are Firestore-authoritative; only preferences/history stay local.
    await p.setBool('english', english);
    await p.setString('betHistory', jsonEncode(betHistory));
  }

  Future<void> saveCompetitions() async {
    await FirebaseFirestore.instance
        .collection('app_config')
        .doc('main')
        .set({'competitions': competitions}, SetOptions(merge: true));
    notifyListeners();
  }

  Future<void> migrateLegacyAgents(List legacyAgents) async {
    final db = FirebaseFirestore.instance;
    final batch = db.batch();
    final usedCodes = <String>{};

    for (final item in legacyAgents) {
      if (item is! Map) continue;
      final agent = Map<String, dynamic>.from(item);
      final uid = agent['uid']?.toString() ?? '';
      if (uid.isEmpty) continue;

      var code = agent['agentCode']?.toString() ?? '';
      if (code.length != 6 || int.tryParse(code) == null || usedCodes.contains(code)) {
        do {
          code = (100000 + Random.secure().nextInt(900000)).toString();
        } while (usedCodes.contains(code));
      }
      usedCodes.add(code);
      agent['agentCode'] = code;

      batch.set(db.collection('agents').doc(uid), agent);
      batch.set(db.collection('agentCodes').doc(code), {
        'uid': uid,
        'name': agent['name']?.toString() ?? '',
        'phone': agent['phone']?.toString() ?? '',
        'minLimit': agent['minLimit'] ?? 0,
        'maxLimit': agent['maxLimit'] ?? 0,
        'active': agent['active'] != false,
        'bettingEnabled': agent['bettingEnabled'] != false,
      });
    }

    batch.set(
      db.collection('app_config').doc('main'),
      {'agents': FieldValue.delete()},
      SetOptions(merge: true),
    );
    await batch.commit();
  }

  Future<void> loadPrivateAgents() async {
    final db = FirebaseFirestore.instance;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    final owner = isOwner;

    if (agentsListeningUid != user.uid) {
      await agentsCollectionSubscription?.cancel();
      await ownAgentSubscription?.cancel();
      agentsCollectionSubscription = null;
      ownAgentSubscription = null;
      agentsListeningUid = user.uid;
      agents = [];
      notifyListeners();
    }

    bool isCurrentLoad() =>
        FirebaseAuth.instance.currentUser?.uid == user.uid &&
        agentsListeningUid == user.uid;

    try {
      QuerySnapshot<Map<String, dynamic>>? result;
      if (owner) {
        final configSnapshot =
            await db.collection('app_config').doc('main').get();
        if (!isCurrentLoad()) return;
        final legacyAgents = configSnapshot.data()?['agents'];
        if (legacyAgents is List && legacyAgents.isNotEmpty) {
          await migrateLegacyAgents(legacyAgents);
          if (!isCurrentLoad()) return;
        }
        result = await db.collection('agents').get();
      } else {
        final own = await db.collection('agents').doc(user.uid).get();
        if (!isCurrentLoad()) return;
        agents = own.exists ? [own.data()!] : [];
        notifyListeners();
      }

      if (!isCurrentLoad()) return;
      if (result != null) {
        agents = result.docs.map((doc) => doc.data()).toList();
        agents.sort((a, b) =>
            (a['name'] ?? '').toString().compareTo((b['name'] ?? '').toString()));

        // Upgrade existing lookup documents with current Owner-set limit ceilings.
        final codeBatch = db.batch();
        var codeUpdates = 0;
        for (final agent in agents) {
          final code = agent['agentCode']?.toString() ?? '';
          final uid = agent['uid']?.toString() ?? '';
          if (code.length != 6 || uid.isEmpty) continue;
          codeBatch.set(db.collection('agentCodes').doc(code), {
            'uid': uid,
            'name': agent['name']?.toString() ?? '',
            'minLimit': agent['minLimit'] ?? 0,
            'maxLimit': agent['maxLimit'] ?? 0,
            'active': agent['active'] != false,
            'bettingEnabled': agent['bettingEnabled'] != false,
          });
          codeUpdates++;
        }
        if (codeUpdates > 0) await codeBatch.commit();
        if (!isCurrentLoad()) return;
        notifyListeners();
      }

      if (!isCurrentLoad()) return;
      if (owner) {
        if (agentsCollectionSubscription == null) {
          agentsCollectionSubscription =
              db.collection('agents').snapshots().listen((snapshot) {
            if (!isCurrentLoad() || !isOwner) return;
            agents = snapshot.docs.map((doc) => doc.data()).toList();
            agents.sort((a, b) =>
                (a['name'] ?? '').toString().compareTo((b['name'] ?? '').toString()));
            notifyListeners();
          });
        }
      } else if (ownAgentSubscription == null) {
        ownAgentSubscription =
            db.collection('agents').doc(user.uid).snapshots().listen((snapshot) {
          if (!isCurrentLoad() || isOwner) return;
          agents = snapshot.exists ? [snapshot.data()!] : [];
          notifyListeners();
        });
      }
    } catch (e) {
      if (isCurrentLoad()) {
        debugPrint('Private Agent load: $e');
      }
    }
  }

  Future<void> saveAgents() async {
    final db = FirebaseFirestore.instance;
    final batch = db.batch();

    for (final agent in agents) {
      final uid = agent['uid']?.toString() ?? '';
      final code = agent['agentCode']?.toString() ?? '';
      if (uid.isEmpty || code.length != 6) {
        throw StateError('Agent UID သို့မဟုတ် Agent Code မမှန်ပါ။');
      }

      batch.set(db.collection('agents').doc(uid), agent);
      batch.set(db.collection('agentCodes').doc(code), {
        'uid': uid,
        'name': agent['name']?.toString() ?? '',
        'phone': agent['phone']?.toString() ?? '',
        'minLimit': agent['minLimit'] ?? 0,
        'maxLimit': agent['maxLimit'] ?? 0,
        'active': agent['active'] != false,
        'bettingEnabled': agent['bettingEnabled'] != false,
      });
    }

    batch.set(
      db.collection('app_config').doc('main'),
      {'agents': FieldValue.delete()},
      SetOptions(merge: true),
    );
    await batch.commit();
    notifyListeners();
  }

  Map<String, dynamic>? pickFor(String id) {
    for (final p in slip) {
      if (p['matchId'] == id) return p;
    }
    return null;
  }

  void addPick({
    required String matchId,
    required String match,
    required String team,
    required String odds,
    required String type,
  }) {
    final existing = pickFor(matchId);

    if (existing != null &&
        existing['team'] == team &&
        existing['odds'] == odds &&
        existing['type'] == type) {
      slip.removeWhere((p) => p['matchId'] == matchId);
    } else {
      if (slipType == 'Parley' &&
          existing == null &&
          slip.length >= 6) return;

      slip.removeWhere((p) => p['matchId'] == matchId);
      slip.add({
        'matchId': matchId,
        'match': match,
        'team': team,
        'odds': odds,
        'type': type,
        'amount': 0.0,
      });
    }
    notifyListeners();
  }

  void removePick(String id) {
    slip.removeWhere((p) => p['matchId'] == id);
    notifyListeners();
  }

  void clearSlip() {
    slip.clear();
    notifyListeners();
  }

  void setSlipType(String type) {
    slipType = type;
    notifyListeners();
  }

  void changeAmount(String id, double amount) {
    final p = pickFor(id);
    if (p == null) return;
    p['amount'] = amount;
    notifyListeners();
  }

  double get totalAmount => slip.fold<double>(
    0,
    (sum, p) => sum + ((p['amount'] ?? 0) as num).toDouble(),
  );

  Future<bool> confirmBet(double stake, {String? singleMatchId}) async {
    lastBetError = null;
    final signedInUser = FirebaseAuth.instance.currentUser;
    if (signedInUser == null || isOwner || appRole == 'owner') {
      lastBetError = 'Owner အကောင့်တွင် Betting လုပ်ခွင့်မရှိပါ။';
      return false;
    }
    if (!pointsAccountLoaded) {
      try {
        await loadPointsAccount();
      } catch (_) {
        lastBetError = pointsAccountError ?? 'Demo Points လက်ကျန် ဖတ်မရပါ။';
        return false;
      }
    }
    final betPicks = slipType == 'Single' && singleMatchId != null
        ? slip.where((p) => p['matchId'] == singleMatchId).toList()
        : slip;
    if (slip.isEmpty || betPicks.isEmpty ||
        (slipType == 'Single' && singleMatchId == null) ||
        stake <= 0 || stake > balance) {
      lastBetError = 'Bet ပမာဏ သို့မဟုတ် ရွေးချယ်ထားသောပွဲကို စစ်ဆေးပါ။';
      return false;
    }

    Map<String, dynamic>? agent = currentAgent;
    if (agent != null) {
      final freshAgent = await FirebaseFirestore.instance.collection('agents').doc(signedInUser.uid).get();
      final agentData = freshAgent.data();
      if (!freshAgent.exists || agentData == null || agentData['active'] != true) {
        lastBetError = 'Agent အကောင့်သည် Active မဖြစ်ပါ။';
        return false;
      }
      agent = agentData;
      if (agentData['bettingEnabled'] == false) { lastBetError = 'Owner က Agent Betting ခွင့်ကို ပိတ်ထားပါသည်။'; return false; }
      final minLimit = (agentData['minLimit'] as num?)?.toDouble() ?? 0;
      final maxLimit = (agentData['maxLimit'] as num?)?.toDouble() ?? 0;
      if (stake < minLimit || stake > maxLimit) {
        lastBetError = 'Agent Bet Limit သည် $minLimit မှ $maxLimit အတွင်း ဖြစ်ရပါမည်။';
        return false;
      }
    }

    String agentIdAtPlacement = '';
    String agentNameAtPlacement = '';
    String accountDisplayName = 'Account';
    try {
      final profileSnapshot = await FirebaseFirestore.instance
          .collection('userProfiles').doc(signedInUser.uid).get();
      final profile = profileSnapshot.data();
      accountDisplayName = profile?['displayName']?.toString()
          ?? agent?['name']?.toString() ?? 'Account';
      if (agent == null && (profile == null || profile['role'] != 'user' || profile['isActive'] == false || profile['bettingEnabled'] == false)) {
        lastBetError = 'User အကောင့်တွင် Betting လုပ်ခွင့်မရှိပါ။'; return false;
      }
      final assignedAgentId = profile?['agentId']?.toString() ?? '';
      if (assignedAgentId.isNotEmpty) {
        final code = profile?['agentCode']?.toString() ?? '';
        final codeSnapshot = code.isEmpty ? null : await FirebaseFirestore.instance
            .collection('agentCodes').doc(code).get();
        final linked = codeSnapshot?.data();
        if (codeSnapshot == null || !codeSnapshot.exists ||
            linked?['uid'] != assignedAgentId || linked?['active'] != true || linked?['bettingEnabled'] == false) {
          lastBetError = 'ချိတ်ဆက်ထားသော Agent သည် Active မဖြစ်တော့ပါ။';
          return false;
        }
        final minLimit = (profile?['minBetLimit'] as num?)?.toDouble() ?? 0;
        final maxLimit = (profile?['maxBetLimit'] as num?)?.toDouble() ?? 0;
        final agentMin = (linked?['minLimit'] as num?)?.toDouble() ?? 0;
        final agentMax = (linked?['maxLimit'] as num?)?.toDouble() ?? 0;
        if (maxLimit <= 0 || stake < minLimit || stake > maxLimit ||
            stake < agentMin || stake > agentMax) {
          lastBetError = maxLimit <= 0
              ? 'Agent မှ User Bet Limit မသတ်မှတ်ရသေးပါ။'
              : 'User Bet Limit သည် $minLimit မှ $maxLimit အတွင်း ဖြစ်ရပါမည်။';
          return false;
        }
        agentIdAtPlacement = assignedAgentId;
        agentNameAtPlacement = profile?['agentName']?.toString() ?? '';
      } else if (agent != null) {
        agentIdAtPlacement = signedInUser.uid;
        agentNameAtPlacement = agent['name']?.toString() ?? '';
      }
    } catch (e) {
      debugPrint('Bet Agent attribution read: $e');
      lastBetError = 'User / Agent Limit စစ်ဆေးမရပါ။ Internet / Firestore Rules စစ်ဆေးပါ။';
      return false;
    }

    final selections = betPicks.map((p) => <String, dynamic>{
      'matchId': p['matchId'], 'match': p['match'], 'team': p['team'],
      'odds': p['odds'], 'type': p['type'],
      'amount': slipType == 'Single' ? p['amount'] : stake,
    }).toList();
    final record = <String, dynamic>{
      'userId': signedInUser.uid,
      'userName': accountDisplayName,
      'betType': slipType, 'type': slipType, 'stake': stake,
      'agentIdAtPlacement': agentIdAtPlacement,
      'agentNameAtPlacement': agentNameAtPlacement,
      'selections': selections, 'status': 'pending',
      'createdAt': DateTime.now().toIso8601String(),
    };

    try {
      final db = FirebaseFirestore.instance;
      final accountRef = db.collection('pointsAccounts').doc(signedInUser.uid);
      final betRef = db.collection('betRecords').doc();
      final txRef = db.collection('pointsTransactions').doc();
      var updatedBalance = 0.0;
      await db.runTransaction((transaction) async {
        final accountSnapshot = await transaction.get(accountRef);
        if (!accountSnapshot.exists) {
          throw StateError('Demo Points Account မရှိသေးပါ။ Agent ထံမှ Points လက်ခံပါ။');
        }
        final account = accountSnapshot.data()!;
        final before = (account['balance'] as num?)?.toDouble() ?? 0;
        if (before < stake) throw StateError('Demo Points မလုံလောက်ပါ။');
        if (account['role'] != 'user' && account['role'] != 'agent') {
          throw StateError('Demo Points Account အမျိုးအစား မမှန်ပါ။');
        }
        updatedBalance = before - stake;
        transaction.update(accountRef, {
          'balance': updatedBalance,
          'updatedAt': FieldValue.serverTimestamp(),
          'lastTransactionId': txRef.id,
        });
        transaction.set(betRef, {
          ...record,
          'createdAt': FieldValue.serverTimestamp(),
          'pointsTransactionId': txRef.id,
        });
        transaction.set(txRef, {
          'type': 'bet', 'actorUid': signedInUser.uid,
          'senderUid': signedInUser.uid, 'receiverUid': '',
          'senderName': accountDisplayName,
          'receiverName': '', 'userId': signedInUser.uid,
          'agentId': agentIdAtPlacement, 'amount': stake,
          'senderBefore': before, 'senderAfter': updatedBalance,
          'receiverBefore': 0, 'receiverAfter': 0,
          'balanceBefore': before, 'balanceAfter': updatedBalance,
          'betType': slipType,
          'selections': selections,
          'betRecordId': betRef.id,
          'createdAt': FieldValue.serverTimestamp(),
        });
      });

      balance = updatedBalance;
      pointsAccountLoaded = true;
      betHistory.insert(0, record);
      try {
        await save();
      } catch (e) {
        debugPrint('Local bet history cache save: $e');
      }
      slip.clear();
      notifyListeners();
      return true;
    } catch (e) {
      lastBetError = e is StateError
          ? e.message
          : 'Bet သိမ်းမရပါ။ Internet / Firestore Rules ကို စစ်ဆေးပါ။';
      debugPrint('Firestore bet transaction: $e');
      return false;
    }
  }


  void toggleLanguage() {
    english = !english;
    save();
    notifyListeners();
  }
}

// APP
class GreatApp extends StatelessWidget {
  const GreatApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: appRole == 'owner' ? 'Great Owner' : appRole == 'agent' ? 'Great Agent' : 'Great User',
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: navy,
        primaryColor: green,
        colorScheme: const ColorScheme.dark(
          primary: green,
          secondary: green,
          surface: panel,
        ),
        useMaterial3: true,
      ),
      home: const AuthGate(),
    );
  }
}

// LOGIN GATE
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  String? _checkingUid;
  Future<bool>? _roleCheck;

  Future<bool> _checkRole(User user) {
    if (_checkingUid != user.uid || _roleCheck == null) {
      _checkingUid = user.uid;
      _roleCheck = _accountMatchesAppRole(user).timeout(
        const Duration(seconds: 15),
        onTimeout: () => throw TimeoutException(
          'အကောင့်အခန်းကဏ္ဍ စစ်ဆေးချိန်ကြာမြင့်နေပါသည်။ Internet နှင့် Firestore ချိတ်ဆက်မှုကို စစ်ဆေးပါ။',
        ),
      );
    }
    return _roleCheck!;
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator(color: green)),
          );
        }

        final user = snapshot.data;
        if (user == null) {
          _checkingUid = null;
          _roleCheck = null;
          return const UserLoginPage();
        }

        return FutureBuilder<bool>(
          future: _checkRole(user),
          builder: (context, roleSnapshot) {
            if (roleSnapshot.connectionState == ConnectionState.waiting) {
              return const Scaffold(
                body: Center(child: CircularProgressIndicator(color: green)),
              );
            }
            if (roleSnapshot.hasError) {
              final error = roleSnapshot.error;
              var message = 'အကောင့်အချက်အလက် စစ်ဆေးမရပါ။';
              if (error is FirebaseException) {
                if (error.code == 'permission-denied') {
                  message = 'Firestore ခွင့်ပြုချက် မရှိပါ။ Firebase Console မှ Firestore Rules ကို Publish လုပ်ထားခြင်း ရှိ၊ မရှိ စစ်ဆေးပါ။';
                } else if (error.code == 'unavailable' ||
                    error.code == 'deadline-exceeded') {
                  message = 'Firebase ချိတ်ဆက်မှု မရပါ။ Internet ပြန်စစ်ပြီး ထပ်ကြိုးစားပါ။';
                } else {
                  message = 'Firebase အမှား (' + error.code + '): ' + (error.message ?? '');
                }
              } else if (error is TimeoutException) {
                message = error.message ?? message;
              }
              return RoleCheckErrorPage(
                message: message,
                onRetry: () => setState(() => _roleCheck = _accountMatchesAppRole(user).timeout(
                  const Duration(seconds: 15),
                )),
                onLogout: () => FirebaseAuth.instance.signOut(),
              );
            }
            if (roleSnapshot.data != true) {
              final retryRoleCheck = () {
                setState(() {
                  _checkingUid = null;
                  _roleCheck = null;
                });
              };
              if (appRole == 'user') {
                return UserProfileRecoveryPage(
                  user: user,
                  onCompleted: retryRoleCheck,
                  onLogout: () => FirebaseAuth.instance.signOut(),
                );
              }
              return RoleMismatchPage(user: user, onRetry: retryRoleCheck);
            }
            return const MainShell();
          },
        );
      },
    );
  }
}

Future<bool> _accountMatchesAppRole(User user) async {
  if (appRole == 'owner') return user.uid == adminUid;
  if (user.uid == adminUid) return false;
  if (appRole == 'agent') {
    final d = await FirebaseFirestore.instance
        .collection('agents')
        .doc(user.uid)
        .get()
        .timeout(const Duration(seconds: 12));
    return d.exists && d.data()?['active'] == true;
  }
  final d = await FirebaseFirestore.instance
      .collection('userProfiles')
      .doc(user.uid)
      .get()
      .timeout(const Duration(seconds: 12));
  return d.exists && d.data()?['role'] == 'user';
}

class RoleCheckErrorPage extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  final VoidCallback onLogout;

  const RoleCheckErrorPage({
    super.key,
    required this.message,
    required this.onRetry,
    required this.onLogout,
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, color: Colors.orangeAccent, size: 42),
              const SizedBox(height: 16),
              const Text('အကောင့်ဝင်ပြီးပါပြီ။ Agent ခွင့်ပြုချက်စစ်ဆေးရာတွင် ပြဿနာရှိနေပါသည်။',
                textAlign: TextAlign.center,
                style: TextStyle(color: pale, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              Text(message, textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70)),
              const SizedBox(height: 20),
              ElevatedButton(onPressed: onRetry, child: const Text('ပြန်စစ်မည်')),
              TextButton(onPressed: onLogout, child: const Text('LOG OUT')),
            ],
          ),
        ),
      ),
    ),
  );
}

// Self-service repair for an authenticated User whose Firestore profile is missing.
class UserProfileRecoveryPage extends StatefulWidget {
  final User user;
  final VoidCallback onCompleted;
  final VoidCallback onLogout;

  const UserProfileRecoveryPage({
    super.key,
    required this.user,
    required this.onCompleted,
    required this.onLogout,
  });

  @override
  State<UserProfileRecoveryPage> createState() => _UserProfileRecoveryPageState();
}

class _UserProfileRecoveryPageState extends State<UserProfileRecoveryPage> {
  final agentCode = TextEditingController();
  bool loading = false;
  String? errorText;

  @override
  void dispose() {
    agentCode.dispose();
    super.dispose();
  }

  Future<void> linkProfile() async {
    final code = agentCode.text.trim();
    if (code.length != 6 || int.tryParse(code) == null) {
      setState(() => errorText = 'Agent Code ဂဏန်း ၆ လုံး ထည့်ပါ။');
      return;
    }
    if (FirebaseAuth.instance.currentUser?.uid != widget.user.uid) {
      setState(() => errorText = 'Login အကောင့် ပြောင်းလဲသွားပါသည်။ ပြန်ဝင်ပါ။');
      return;
    }

    setState(() {
      loading = true;
      errorText = null;
    });

    try {
      final db = FirebaseFirestore.instance;
      final profileRef = db.collection('userProfiles').doc(widget.user.uid);
      final existingProfile = await profileRef.get();
      if (existingProfile.exists) {
        throw StateError('ဒီအကောင့်အတွက် Profile ရှိပြီးသားဖြစ်နေပါသည်။ Agent သို့ Owner ထံ ဆက်သွယ်ပါ။');
      }

      final codeSnapshot = await db.collection('agentCodes').doc(code).get();
      final codeData = codeSnapshot.data();
      if (!codeSnapshot.exists ||
          codeData == null ||
          codeData['active'] != true ||
          (codeData['uid']?.toString() ?? '').isEmpty) {
        throw StateError('Agent Code မမှန်ပါ သို့မဟုတ် Agent အသုံးပြုခွင့် ပိတ်ထားပါသည်။');
      }

      final agentUid = codeData['uid'].toString();
      final minLimit = (codeData['minLimit'] as num?)?.toDouble() ?? -1;
      final maxLimit = (codeData['maxLimit'] as num?)?.toDouble() ?? -1;
      if (minLimit < 0 || maxLimit <= 0 || minLimit > maxLimit) {
        throw StateError('Agent Bet Limit အချက်အလက် မမှန်ပါ။ Agent ထံ ဆက်သွယ်ပါ။');
      }

      final email = widget.user.email ?? '';
      final emailLocal = email.contains('@') ? email.split('@').first : '';
      final phoneNumber = normalizePhone(emailLocal);
      final now = DateTime.now().toUtc().toIso8601String();
      final profile = <String, dynamic>{
        'uid': widget.user.uid,
        'displayName': (widget.user.displayName ?? '').trim().isEmpty
            ? 'User'
            : widget.user.displayName!.trim(),
        'role': 'user',
        'agentId': agentUid,
        'agentName': codeData['name']?.toString() ?? '',
        'agentCode': code,
        'minBetLimit': minLimit,
        'maxBetLimit': maxLimit,
        'isActive': true,
        'bettingEnabled': true,
        'is3DEnabled': true,
        'createdAt': now,
        'updatedAt': now,
      };
      if (phoneNumber.isNotEmpty) profile['phone'] = phoneNumber;

      await profileRef.set(profile);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Agent နှင့် ချိတ်ဆက်ပြီးပါပြီ။ Home Page ဝင်နေပါသည်။')),
      );
      widget.onCompleted();
    } on FirebaseException catch (e) {
      if (mounted) {
        setState(() => errorText = e.code == 'permission-denied'
            ? 'Profile ဖန်တီးခွင့် မရှိပါ။ လက်ရှိ Firestore Rules ကို Publish လုပ်ထားခြင်း ရှိ၊ မရှိ စစ်ဆေးပါ။'
            : 'Firebase အမှား: ${e.message ?? e.code}');
      }
    } catch (e) {
      if (mounted) {
        final message = e is StateError ? e.message.toString() : e.toString();
        setState(() => errorText = message);
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(Icons.link, color: green, size: 48),
                  const SizedBox(height: 16),
                  const Text(
                    'USER ACCOUNT ချိတ်ဆက်ရန်',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: green, fontSize: 21, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'ဒီ Login အကောင့်အတွက် User Profile မတွေ့သေးပါ။ မိမိကို ဖန်တီးပေးထားသော Agent ရဲ့ ၆ လုံးပါ Agent Code ကို ထည့်ပါ။',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white70),
                  ),
                  const SizedBox(height: 18),
                  TextField(
                    controller: agentCode,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    textAlign: TextAlign.center,
                    decoration: const InputDecoration(
                      labelText: 'Agent Code',
                      hintText: 'ဥပမာ 606924',
                      filled: true,
                      fillColor: panel,
                      counterText: '',
                    ),
                  ),
                  if (errorText != null) ...[
                    const SizedBox(height: 12),
                    Text(errorText!, textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.orangeAccent)),
                  ],
                  const SizedBox(height: 18),
                  ElevatedButton(
                    onPressed: loading ? null : linkProfile,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: green,
                      foregroundColor: navy,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    child: loading
                        ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('AGENT နှင့် ချိတ်ဆက်မည်'),
                  ),
                  TextButton(
                    onPressed: loading ? null : widget.onLogout,
                    child: const Text('LOG OUT'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class RoleMismatchPage extends StatelessWidget {
  final User user;
  final VoidCallback onRetry;

  const RoleMismatchPage({
    super.key,
    required this.user,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final agentDoc = FirebaseFirestore.instance
        .collection('agents')
        .doc(user.uid)
        .get();

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.no_accounts_outlined,
                    color: Colors.orangeAccent, size: 42),
                const SizedBox(height: 16),
                const Text(
                  'ဒီ App အတွက် ခွင့်ပြုထားသော Account မဟုတ်ပါ။',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: pale, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 18),
                Text('App Role: $appRole',
                    style: const TextStyle(color: Colors.white70)),
                const SizedBox(height: 8),
                SelectableText('Login UID: ${user.uid}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70)),
                const SizedBox(height: 16),
                if (appRole == 'agent')
                  FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                    future: agentDoc,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return const CircularProgressIndicator();
                      }
                      if (snapshot.hasError) {
                        return Text(
                          'Agent Document ဖတ်မရပါ: ${snapshot.error}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.orangeAccent),
                        );
                      }
                      final exists = snapshot.data?.exists ?? false;
                      final data = snapshot.data?.data();
                      final active = data?['active'];
                      return Column(
                        children: [
                          Text('agents/${user.uid} ရှိ/မရှိ: ${exists ? "ရှိသည်" : "မရှိပါ"}',
                              style: const TextStyle(color: Colors.white70)),
                          const SizedBox(height: 6),
                          Text('active: ${active ?? "မတွေ့ပါ"} (${active.runtimeType})',
                              style: const TextStyle(color: Colors.white70)),
                          const SizedBox(height: 6),
                          Text('Document UID Field: ${data?['uid'] ?? "မတွေ့ပါ"}',
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white70)),
                        ],
                      );
                    },
                  ),
                const SizedBox(height: 22),
                ElevatedButton(
                  onPressed: onRetry,
                  child: const Text('ပြန်စစ်မည်'),
                ),
                TextButton(
                  onPressed: () => FirebaseAuth.instance.signOut(),
                  child: const Text('LOG OUT'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// USER LOGIN / REGISTER
class UserLoginPage extends StatefulWidget {
  const UserLoginPage({super.key});

  @override
  State<UserLoginPage> createState() => _UserLoginPageState();
}

class _UserLoginPageState extends State<UserLoginPage> {
  final phone = TextEditingController();
  final password = TextEditingController();
  final displayName = TextEditingController();
  final agentCode = TextEditingController();

  bool registerMode = false;
  bool loading = false;
  bool hidePassword = true;

  @override
  void dispose() {
    phone.dispose();
    password.dispose();
    displayName.dispose();
    agentCode.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    final entered = phone.text.trim();
    final pass = password.text;

    if (entered.isEmpty) {
      showMessage(
        context,
        registerMode
            ? 'ဖုန်းနံပါတ် ထည့်ပါ။'
            : 'ဖုန်းနံပါတ် သို့မဟုတ် Owner Email ထည့်ပါ။',
      );
      return;
    }

    if (pass.length < 6) {
      showMessage(context, 'Password အနည်းဆုံး ၆ လုံး ထည့်ပါ။');
      return;
    }

    final name = displayName.text.trim();
    final code = agentCode.text.trim();
    if (registerMode && name.isEmpty) {
      showMessage(context, 'အမည် ထည့်ပါ။');
      return;
    }
    if (registerMode && code.isNotEmpty &&
        (code.length != 6 || int.tryParse(code) == null)) {
      showMessage(context, 'Agent Code သည် ဂဏန်း ၆ လုံး ဖြစ်ရပါမည်။');
      return;
    }

    String loginEmail;

    if (registerMode) {
      final number = normalizePhone(entered);
      if (number.length < 7 || number.length > 15) {
        showMessage(context, 'မှန်ကန်တဲ့ ဖုန်းနံပါတ် ထည့်ပါ။');
        return;
      }
      loginEmail = phoneToEmail(number);
    } else {
      if (entered.contains('@')) {
        loginEmail = entered.toLowerCase();
      } else {
        final number = normalizePhone(entered);
        if (number.length < 7 || number.length > 15) {
          showMessage(
            context,
            'ဖုန်းနံပါတ် သို့မဟုတ် မှန်ကန်တဲ့ Email ထည့်ပါ။',
          );
          return;
        }
        loginEmail = phoneToEmail(number);
      }
    }

    setState(() => loading = true);

    try {
      if (registerMode) {
        final credential =
            await FirebaseAuth.instance.createUserWithEmailAndPassword(
          email: loginEmail,
          password: pass,
        );
        final uid = credential.user!.uid;
        String? assignedAgentId;
        String? assignedAgentName;
        String? assignedAgentCode;
        double assignedMinLimit = 0;
        double assignedMaxLimit = 0;

        if (code.isNotEmpty) {
          final codeSnapshot = await FirebaseFirestore.instance
              .collection('agentCodes')
              .doc(code)
              .get();
          final codeData = codeSnapshot.data();
          if (!codeSnapshot.exists ||
              codeData == null ||
              codeData['active'] != true ||
              (codeData['uid']?.toString() ?? '').isEmpty) {
            await credential.user!.delete();
            throw StateError('Agent Code မမှန်ပါ သို့မဟုတ် အသုံးပြုခွင့်မရှိပါ။');
          }
          assignedAgentId = codeData['uid'].toString();
          assignedAgentName = codeData['name']?.toString() ?? '';
          assignedMinLimit = (codeData['minLimit'] as num?)?.toDouble() ?? 0;
          assignedMaxLimit = (codeData['maxLimit'] as num?)?.toDouble() ?? 0;
          assignedAgentCode = code;
        }

        try {
          final now = DateTime.now().toUtc().toIso8601String();
          await FirebaseFirestore.instance
              .collection('userProfiles')
              .doc(uid)
              .set({
            'uid': uid,
            'displayName': name,
            'phone': normalizePhone(entered),
            'role': 'user',
            'agentId': assignedAgentId,
            'agentName': assignedAgentName,
            'agentCode': assignedAgentCode,
            'minBetLimit': assignedMinLimit,
            'maxBetLimit': assignedMaxLimit,
            'isActive': true,
            'bettingEnabled': true,
            'is3DEnabled': true,
            'createdAt': now,
            'updatedAt': now,
          });
        } catch (_) {
          try {
            await credential.user!.delete();
          } catch (_) {}
          rethrow;
        }

        if (mounted) {
          showMessage(context, 'အကောင့်ဖွင့်ခြင်း အောင်မြင်ပါသည်။');
        }
      } else {
        await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: loginEmail,
          password: pass,
        );
      }
    } on FirebaseAuthException catch (e) {
      var message = e.message ?? e.code;

      if (e.code == 'email-already-in-use') {
        message = 'ဒီဖုန်းနံပါတ်ဖြင့် အကောင့်ရှိပြီးသားပါ။';
      } else if (e.code == 'user-not-found' ||
          e.code == 'wrong-password' ||
          e.code == 'invalid-credential') {
        message = 'Email / ဖုန်းနံပါတ် သို့မဟုတ် Password မှားနေပါတယ်။';
      } else if (e.code == 'weak-password') {
        message = 'Password ပိုမိုခိုင်မာအောင် ထည့်ပါ။';
      } else if (e.code == 'invalid-email') {
        message = 'Email ပုံစံ မှန်ကန်မှုမရှိပါ။';
      } else if (e.code == 'network-request-failed') {
        message = 'Internet Connection စစ်ဆေးပါ။';
      } else if (e.code == 'too-many-requests') {
        message = 'Login ကြိုးစားမှုများလွန်းနေပါသည်။ ခဏစောင့်ပါ။';
      }

      if (mounted) showMessage(context, message);
    } catch (e) {
      if (mounted) showMessage(context, 'လုပ်ဆောင်မရပါ: $e');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: Column(
              children: [
                const SizedBox(height: 25),
                const Text(
                  'Great✅',
                  style: TextStyle(
                    color: green,
                    fontSize: 42,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 5),
                const Text(
                  appRole == 'owner' ? 'GREAT OWNER' : appRole == 'agent' ? 'GREAT AGENT' : 'GREAT USER',
                  style: TextStyle(
                    color: pale,
                    fontSize: 21,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.5,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  appRole == 'owner' ? 'OWNER MANAGEMENT APP' : appRole == 'agent' ? 'AGENT MANAGEMENT APP' : 'USER SPORTSBOOK APP',
                  style: TextStyle(color: Colors.white54, fontSize: 11),
                ),
                const SizedBox(height: 35),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: panel,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: Colors.white10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        registerMode ? 'CREATE ACCOUNT' : (appRole == 'owner' ? 'OWNER LOGIN' : appRole == 'agent' ? 'AGENT LOGIN' : 'USER LOGIN'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: green,
                          fontWeight: FontWeight.bold,
                          fontSize: 20,
                        ),
                      ),
                      const SizedBox(height: 22),
                      if (registerMode) ...[
                        TextField(
                          controller: displayName,
                          decoration: const InputDecoration(
                            labelText: 'အမည်',
                            prefixIcon: Icon(Icons.badge_outlined),
                            filled: true,
                            fillColor: navy,
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],
                      TextField(
                        controller: phone,
                        keyboardType: appRole == 'owner' ? TextInputType.emailAddress : TextInputType.phone,
                        decoration: InputDecoration(
                          labelText: appRole == 'owner' ? 'Owner Email' : 'Phone Number',
                          prefixIcon: Icon(
                            registerMode ? Icons.phone : Icons.person,
                          ),
                          filled: true,
                          fillColor: navy,
                        ),
                      ),
                      if (registerMode) ...[
                        const SizedBox(height: 14),
                        TextField(
                          controller: agentCode,
                          keyboardType: TextInputType.number,
                          maxLength: 6,
                          decoration: const InputDecoration(
                            labelText: 'Agent Code (ရှိပါက ထည့်ပါ)',
                            prefixIcon: Icon(Icons.support_agent),
                            filled: true,
                            fillColor: navy,
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      TextField(
                        controller: password,
                        obscureText: hidePassword,
                        decoration: InputDecoration(
                          labelText: 'Password',
                          prefixIcon: const Icon(Icons.lock),
                          filled: true,
                          fillColor: navy,
                          suffixIcon: IconButton(
                            onPressed: () => setState(
                              () => hidePassword = !hidePassword,
                            ),
                            icon: Icon(
                              hidePassword
                                  ? Icons.visibility
                                  : Icons.visibility_off,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      ElevatedButton(
                        onPressed: loading ? null : submit,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: green,
                          foregroundColor: navy,
                          minimumSize: const Size(double.infinity, 50),
                        ),
                        child: Text(
                          loading
                              ? 'PLEASE WAIT...'
                              : registerMode ? 'REGISTER' : 'LOGIN',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (appRole == 'user') OutlinedButton(
                        onPressed: loading
                            ? null
                            : () {
                                setState(() {
                                  registerMode = !registerMode;
                                  phone.clear();
                                  password.clear();
                                  displayName.clear();
                                  agentCode.clear();
                                });
                              },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: green,
                          side: const BorderSide(color: green),
                          minimumSize: const Size(double.infinity, 48),
                        ),
                        child: Text(
                          registerMode
                              ? 'BACK TO LOGIN'
                              : 'CREATE NEW ACCOUNT / REGISTER',
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Demo points only • No cash value',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white38,
                          fontSize: 10,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// MAIN SHELL
class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int current = 0;
  bool initializing = true;

  @override
  void initState() {
    super.initState();
    _initializeAccount();
  }

  Future<void> _initializeAccount() async {
    try {
      await AppStore.instance.loadPrivateAgents();
      await AppStore.instance.loadPointsAccount();
    } catch (e) {
      debugPrint('Account initialization: $e');
    } finally {
      if (mounted) setState(() => initializing = false);
    }
  }

  final pages = const [
    HomePage(),
    FootballPage(),
    BetSlipPage(),
    AccountPage(),
  ];

  @override
  Widget build(BuildContext context) {
    if (initializing) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator(color: green)),
      );
    }
    return Scaffold(
      body: SafeArea(child: pages[current]),
      bottomNavigationBar: NavigationBar(
        backgroundColor: panel,
        indicatorColor: green.withOpacity(.2),
        selectedIndex: current,
        onDestinationSelected: (i) => setState(() => current = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Icon(Icons.sports_soccer_outlined),
            selectedIcon: Icon(Icons.sports_soccer),
            label: 'Football',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long),
            label: 'Bet Slip',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
            label: 'Account',
          ),
        ],
      ),
    );
  }
}

Widget pageTitle(String title, {Widget? trailing}) => Padding(
  padding: const EdgeInsets.fromLTRB(16, 18, 16, 14),
  child: Row(
    children: [
      Expanded(
        child: Text(
          title,
          style: const TextStyle(
            fontSize: 21,
            fontWeight: FontWeight.bold,
            color: pale,
          ),
        ),
      ),
      if (trailing != null) trailing,
    ],
  ),
);

Widget balanceCard() => Container(
  width: double.infinity,
  padding: const EdgeInsets.all(18),
  decoration: BoxDecoration(
    gradient: const LinearGradient(
      colors: [Color(0xFF123C61), appAccent],
    ),
    borderRadius: BorderRadius.circular(16),
  ),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text(
        'YOUR DEMO POINTS',
        style: TextStyle(color: Colors.white70, fontSize: 12),
      ),
      const SizedBox(height: 8),
      AnimatedBuilder(
        animation: AppStore.instance,
        builder: (context, _) => Text(
          '${AppStore.instance.balance.toStringAsFixed(0)} PTS',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 28,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      const SizedBox(height: 5),
      const Text(
        'Demo points only • No cash value',
        style: TextStyle(color: Colors.white70, fontSize: 11),
      ),
    ],
  ),
);

Widget sectionTitle(String title) => Padding(
  padding: const EdgeInsets.fromLTRB(16, 22, 16, 12),
  child: Text(
    title,
    style: const TextStyle(
      color: pale,
      fontSize: 17,
      fontWeight: FontWeight.bold,
    ),
  ),
);

void showMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message)),
  );
}

// HOME
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.only(bottom: 20),
      children: [
        pageTitle('Great✅ SPORTSBOOK'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: balanceCard(),
        ),
        sectionTitle('Announcement'),
        AnimatedBuilder(
          animation: AppStore.instance,
          builder: (context, _) {
            final items = AppStore.instance.announcements;
            if (items.isEmpty) {
              return Container(
                margin: const EdgeInsets.symmetric(horizontal: 16),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: panel,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text(
                  'Welcome to Great SPORTSBOOK Demo.',
                  style: TextStyle(color: pale),
                ),
              );
            }

            return Column(
              children: items.map((item) => Container(
                width: double.infinity,
                margin: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: panel,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if ((item['imageUrl']?.toString() ?? '').startsWith('https://') ||
                        (item['imageUrl']?.toString() ?? '').startsWith('http://')) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.network(
                          item['imageUrl'].toString(),
                          width: double.infinity,
                          height: 150,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    Text(
                      item['title']?.toString() ?? '',
                      style: const TextStyle(
                        color: green,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      item['message']?.toString() ?? '',
                      style: const TextStyle(color: pale),
                    ),
                  ],
                ),
              )).toList(),
            );
          },
        ),
        sectionTitle('Quick Access'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: GridView.count(
            crossAxisCount: 3,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.1,
            children: [
              _shortcut(context, 'Parley', Icons.link, 'Parley'),
              _shortcut(context, 'Single', Icons.sports_soccer, 'Single'),
              _shortcut(context, '3D Demo', Icons.confirmation_number, '3D Demo'),
              _shortcut(context, 'Result', Icons.emoji_events, 'Result'),
              _shortcut(context, 'Myanmar Style', Icons.chat, 'Myanmar Style'),
              _shortcut(context, 'My Bet Slip', Icons.receipt_long, 'Bet Slip'),
              _shortcut(context, 'Recharge', Icons.add_circle, 'Recharge'),
              _shortcut(context, 'Withdraw', Icons.remove_circle, 'Withdraw'),
              _shortcut(context, 'My Agent', Icons.support_agent, 'My Agent'),
            ],
          ),
        ),
      ],
    );
  }

  Widget _shortcut(
    BuildContext context,
    String title,
    IconData icon,
    String action,
  ) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () {
        if (action == 'Single' || action == 'Parley') {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => FixturePage(mode: action),
            ),
          );
        } else if (action == 'Bet Slip') {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => const BetHistoryPage(),
            ),
          );
        } else if (action == 'My Agent') {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => const MyAgentPage(),
            ),
          );
        } else if (action == '3D Demo') {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const ThreeDDemoPage()),
          );
        } else {
          showMessage(
            context,
            action == 'Recharge' || action == 'Withdraw'
                ? '$action သည် Demo Points အတွက်သာ ဖြစ်ပါတယ်။'
                : '$action ကို နောက်အဆင့်တွင် ထည့်သွင်းပါမည်။',
          );
        }
      },
      child: Container(
        decoration: BoxDecoration(
          color: panel,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: green, size: 27),
            const SizedBox(height: 9),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: pale,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class MyAgentPage extends StatefulWidget {
  const MyAgentPage({super.key});

  @override
  State<MyAgentPage> createState() => _MyAgentPageState();
}

class _MyAgentPageState extends State<MyAgentPage> {
  final codeController = TextEditingController();
  bool loading = true;
  bool saving = false;
  Map<String, dynamic>? profile;

  @override
  void initState() {
    super.initState();
    loadProfile();
  }

  @override
  void dispose() {
    codeController.dispose();
    super.dispose();
  }

  Future<void> loadProfile() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      if (mounted) setState(() => loading = false);
      return;
    }
    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('userProfiles')
          .doc(user.uid)
          .get();
      profile = snapshot.data();
      codeController.text = profile?['agentCode']?.toString() ?? '';
    } catch (e) {
      if (mounted) showMessage(context, 'Agent အချက်အလက် ဖတ်မရပါ: $e');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> saveAgentCode() async {
    final user = FirebaseAuth.instance.currentUser;
    final code = codeController.text.trim();
    if (user == null) return;
    if (code.isNotEmpty && (code.length != 6 || int.tryParse(code) == null)) {
      showMessage(context, 'Agent Code သည် ဂဏန်း ၆ လုံး ဖြစ်ရပါမည်။');
      return;
    }

    setState(() => saving = true);
    try {
      String? agentId;
      String? agentName;
      String? agentCode;
      double minBetLimit = 0;
      double maxBetLimit = 0;
      if (code.isNotEmpty) {
        final snapshot = await FirebaseFirestore.instance
            .collection('agentCodes')
            .doc(code)
            .get();
        final data = snapshot.data();
        if (!snapshot.exists ||
            data == null ||
            data['active'] != true ||
            (data['uid']?.toString() ?? '').isEmpty) {
          throw StateError('Agent Code မမှန်ပါ သို့မဟုတ် အသုံးပြုခွင့်မရှိပါ။');
        }
        agentId = data['uid'].toString();
        agentName = data['name']?.toString() ?? '';
        minBetLimit = (data['minLimit'] as num?)?.toDouble() ?? 0;
        maxBetLimit = (data['maxLimit'] as num?)?.toDouble() ?? 0;
        agentCode = code;
      }

      await FirebaseFirestore.instance
          .collection('userProfiles')
          .doc(user.uid)
          .update({
        'agentId': agentId,
        'agentName': agentName,
        'agentCode': agentCode,
        'minBetLimit': minBetLimit,
        'maxBetLimit': maxBetLimit,
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
      });
      await loadProfile();
      if (mounted) {
        showMessage(
          context,
          code.isEmpty
              ? 'Agent ချိတ်ဆက်မှု ဖြုတ်ပြီးပါပြီ။'
              : 'Agent Code ချိတ်ဆက်ပြီးပါပြီ။',
        );
      }
    } catch (e) {
      if (mounted) showMessage(context, 'သိမ်းမရပါ: $e');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final linked = (profile?['agentId']?.toString() ?? '').isNotEmpty;
    return Scaffold(
      appBar: AppBar(title: const Text('My Agent')),
      body: loading
          ? const Center(child: CircularProgressIndicator(color: green))
          : profile == null
              ? const Center(
                  child: Text(
                    'User Profile မရှိသေးပါ။ အကောင့်အသစ်ဖွင့်ပြီး ပြန်ဝင်ပါ။',
                    style: TextStyle(color: pale),
                    textAlign: TextAlign.center,
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Card(
                      color: panel,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'CURRENT AGENT',
                              style: TextStyle(
                                color: green,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              linked
                                  ? 'Agent Code: ' + (profile?['agentCode']?.toString() ?? '')
                                  : 'Agent မချိတ်ဆက်ရသေးပါ။',
                              style: const TextStyle(color: pale),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: codeController,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      decoration: const InputDecoration(
                        labelText: 'Agent Code (၆ လုံး)',
                        prefixIcon: Icon(Icons.support_agent),
                        filled: true,
                        fillColor: panel,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ElevatedButton(
                      onPressed: saving ? null : saveAgentCode,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: green,
                        foregroundColor: navy,
                        minimumSize: const Size(double.infinity, 48),
                      ),
                      child: Text(
                        saving ? 'PLEASE WAIT...' : 'SAVE AGENT CODE',
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Agent ပြောင်းလဲပါက ယခင် Bet History မှတ်တမ်းများကို မပြောင်းလဲပါ။ နောက်ထပ် Bet များတွင် Agent အသစ်ကို အသုံးပြုမည်ဖြစ်သည်။',
                      style: TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                  ],
                ),
    );
  }
}

// FOOTBALL PAGE
class FootballPage extends StatelessWidget {
  const FootballPage({super.key});

  @override
  Widget build(BuildContext context) =>
      const FixturePage(mode: 'Football');
}

// FIXTURE PAGE
class FixturePage extends StatefulWidget {
  final String mode;
  const FixturePage({super.key, required this.mode});

  @override
  State<FixturePage> createState() => _FixturePageState();
}

class _FixturePageState extends State<FixturePage> {
  String selectedLeague = 'All';

  @override
  void initState() {
    super.initState();
    if (widget.mode == 'Single' || widget.mode == 'Parley') {
      AppStore.instance.setSlipType(widget.mode);
    }
  }

  Future<void> showLeagueFilter() async {
    final store = AppStore.instance;
    final result = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: panel,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'FILTER LEAGUE',
                style: TextStyle(
                  color: green,
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                ),
              ),
            ),
            ListTile(
              title: const Text('All Leagues'),
              onTap: () => Navigator.pop(context, 'All'),
            ),
            ...store.leagueNames.map((name) => ListTile(
              title: Text(name),
              onTap: () => Navigator.pop(context, name),
            )),
          ],
        ),
      ),
    );

    if (result != null && mounted) {
      setState(() => selectedLeague = result);
    }
  }

  Future<void> singleBet(Map<String, dynamic> pick) async {
    final amount = TextEditingController();
    final store = AppStore.instance;

    final stake = await showDialog<double>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: panel,
        title: const Text('SINGLE BET', style: TextStyle(color: green)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              pick['team'].toString(),
              style: const TextStyle(
                color: pale,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              'ကြေး: ${pick['odds']} • ${pick['type']}',
              style: const TextStyle(color: green),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'ENTER BET AMT',
                filled: true,
                fillColor: navy,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: green,
              foregroundColor: navy,
            ),
            onPressed: () => Navigator.pop(
              d,
              double.tryParse(amount.text.trim()),
            ),
            child: const Text('CONFIRM'),
          ),
        ],
      ),
    );

    amount.dispose();
    if (stake == null || !mounted) return;

    if (stake <= 0) {
      showMessage(context, 'မှန်ကန်တဲ့ BET AMT ထည့်ပါ။');
      return;
    }
    if (stake > store.balance) {
      showMessage(context, 'Demo Points မလုံလောက်ပါ။');
      return;
    }

    store.changeAmount(pick['matchId'].toString(), stake);
    final ok = await store.confirmBet(
      stake,
      singleMatchId: pick['matchId'].toString(),
    );

    if (mounted) {
      showMessage(
        context,
        ok ? 'Single Bet အတည်ပြုပြီးပါပြီ။' : (store.lastBetError ?? 'Bet သိမ်းမရပါ။'),
      );
    }
  }

  Future<void> parleyConfirm() async {
    final store = AppStore.instance;

    if (store.slip.length < 3 || store.slip.length > 6) {
      showMessage(context, 'Parley အတွက် ပွဲ ၃ ပွဲမှ ၆ ပွဲအထိ ရွေးပါ။');
      return;
    }

    final amount = TextEditingController();
    final stake = await showDialog<double>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: panel,
        title: const Text(
          'PARLEY BET CONFIRM',
          style: TextStyle(color: green),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ...store.slip.map((p) => ListTile(
              dense: true,
              title: Text(
                p['team'].toString(),
                style: const TextStyle(color: pale),
              ),
              subtitle: Text(
                '${p['match']} • ${p['odds']}',
                style: const TextStyle(color: green, fontSize: 11),
              ),
            )),
            TextField(
              controller: amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'BET AMT',
                filled: true,
                fillColor: navy,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: green,
              foregroundColor: navy,
            ),
            onPressed: () => Navigator.pop(
              d,
              double.tryParse(amount.text.trim()),
            ),
            child: const Text('CONFIRM'),
          ),
        ],
      ),
    );

    amount.dispose();
    if (stake == null || !mounted) return;

    if (stake <= 0) {
      showMessage(context, 'BET AMT ထည့်ပေးပါ။');
      return;
    }
    if (stake > store.balance) {
      showMessage(context, 'Demo Points မလုံလောက်ပါ။');
      return;
    }

    final ok = await store.confirmBet(stake);
    if (mounted) {
      showMessage(
        context,
        ok ? 'Parley Bet အတည်ပြုပြီးပါပြီ။' : (store.lastBetError ?? 'Bet သိမ်းမရပါ။'),
      );
    }
  }

  void onPick(Map<String, String> p) {
    final store = AppStore.instance;
    if (store.isOwner) {
      showMessage(context, 'Owner အကောင့်တွင် Betting လုပ်ခွင့်မရှိပါ။');
      return;
    }
    final matchId = p['matchId'] ?? '';
    final old = store.pickFor(matchId);

    if (widget.mode == 'Parley' &&
        old == null &&
        store.slip.length >= 6) {
      showMessage(context, 'Parley မှာ ၆ ပွဲအထိသာ ရွေးနိုင်ပါတယ်။');
      return;
    }

    store.setSlipType(
      widget.mode == 'Football' ? store.slipType : widget.mode,
    );

    store.addPick(
      matchId: matchId,
      match: p['match'] ?? '',
      team: p['team'] ?? '',
      odds: p['odds'] ?? '',
      type: p['type'] ?? '',
    );

    if (widget.mode == 'Single' &&
        store.pickFor(matchId) != null) {
      singleBet(store.pickFor(matchId)!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = AppStore.instance;

    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        final visible = store.matches.where((m) {
          return selectedLeague == 'All' ||
              m['league'] == selectedLeague;
        }).toList();

        final leagues = <String, List<Map<String, dynamic>>>{};
        for (final m in visible) {
          final name = m['league'].toString();
          leagues.putIfAbsent(name, () => []);
          leagues[name]!.add(m);
        }

        for (final list in leagues.values) {
          list.sort((a, b) =>
              timeValue(a['time'].toString())
                  .compareTo(timeValue(b['time'].toString())));
        }

        final names = leagues.keys.toList();
        names.sort((a, b) {
          final atop = store.isTopFive(a);
          final btop = store.isTopFive(b);
          if (atop != btop) return atop ? -1 : 1;
          if (atop && btop) {
            return store.rankOf(a).compareTo(store.rankOf(b));
          }
          if (store.sortByTime) {
            final at = timeValue(leagues[a]!.first['time'].toString());
            final bt = timeValue(leagues[b]!.first['time'].toString());
            return at.compareTo(bt);
          }
          return store.rankOf(a).compareTo(store.rankOf(b));
        });

        return Scaffold(
          body: ListView(
            padding: const EdgeInsets.only(bottom: 100),
            children: [
              pageTitle(
                widget.mode == 'Football' ? 'Football' : widget.mode,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Filter League',
                      onPressed: showLeagueFilter,
                      icon: Icon(
                        Icons.filter_list,
                        color: selectedLeague == 'All'
                            ? green
                            : Colors.orangeAccent,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Fixture Sorting',
                      onPressed: () {
                        store.sortByTime = !store.sortByTime;
                        store.notifyListeners();
                      },
                      icon: Icon(
                        Icons.swap_vert,
                        color: store.sortByTime
                            ? Colors.orangeAccent
                            : green,
                      ),
                    ),
                  ],
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  "Today's Fixtures",
                  style: TextStyle(
                    color: green,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              if (visible.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(30),
                  child: Text(
                    'ဒီ League မှာ ပွဲစဉ်မရှိသေးပါ။',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white60),
                  ),
                ),
              ...names.map((name) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.fromLTRB(12, 12, 12, 5),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: panel,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      name,
                      style: const TextStyle(
                        color: green,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  ...leagues[name]!.map((m) => MatchCard(
                    match: m,
                    onPick: onPick,
                  )),
                ],
              )),
            ],
          ),
          bottomNavigationBar: widget.mode == 'Parley'
              ? Container(
                  color: panel,
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Total Matches: ${store.slip.length}',
                          style: const TextStyle(
                            color: pale,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: green,
                          foregroundColor: navy,
                        ),
                        onPressed: parleyConfirm,
                        child: const Text('CONFIRM'),
                      ),
                    ],
                  ),
                )
              : null,
        );
      },
    );
  }
}

// MATCH CARD
class MatchCard extends StatelessWidget {
  final Map<String, dynamic> match;
  final void Function(Map<String, String>) onPick;

  const MatchCard({
    super.key,
    required this.match,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final store = AppStore.instance;
    final id = match['id'].toString();
    final home = match['home'].toString();
    final away = match['away'].toString();
    final giving = match['handicapTeam'].toString();
    final handicap = match['handicap'].toString();
    final total = match['overUnder'].toString();
    final selected = store.pickFor(id);

    void choose(String team, String odds, String type) {
      onPick({
        'matchId': id,
        'match': '$home vs $away',
        'team': team,
        'odds': odds,
        'type': type,
      });
    }

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12),
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: const BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Colors.white30, width: .7),
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  match['time'].toString(),
                  style: const TextStyle(
                    color: Colors.white60,
                    fontSize: 11,
                  ),
                ),
              ),
              Text(
                match['league'].toString(),
                style: const TextStyle(
                  color: Colors.white60,
                  fontSize: 11,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _teamButton(
                  home,
                  giving == home,
                  selected?['team'] == home,
                  () => choose(
                    home,
                    handicap,
                    giving == home ? 'အပေါ်ကြေး' : 'အောက်ကြေး',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                handicap,
                style: const TextStyle(
                  color: green,
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _teamButton(
                  away,
                  giving == away,
                  selected?['team'] == away,
                  () => choose(
                    away,
                    handicap,
                    giving == away ? 'အပေါ်ကြေး' : 'အောက်ကြေး',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _marketButton(
                  'Over',
                  total,
                  selected?['team'] == 'Over',
                  () => choose('Over', total, 'Over'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _marketButton(
                  'Under',
                  total,
                  selected?['team'] == 'Under',
                  () => choose('Under', total, 'Under'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _teamButton(
    String name,
    bool giving,
    bool active,
    VoidCallback tap,
  ) => InkWell(
    onTap: tap,
    child: Container(
      height: 46,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: active ? green : navy,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: active ? green : Colors.white10,
        ),
        boxShadow: active
            ? [
                BoxShadow(
                  color: green.withOpacity(.55),
                  blurRadius: 12,
                  spreadRadius: 1,
                ),
              ]
            : [],
      ),
      child: Text(
        name,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: active
              ? navy
              : (giving ? Colors.redAccent : pale),
          fontWeight: FontWeight.bold,
          fontSize: 13,
        ),
      ),
    ),
  );

  Widget _marketButton(
    String name,
    String odds,
    bool active,
    VoidCallback tap,
  ) => InkWell(
    onTap: tap,
    child: Container(
      height: 46,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: active ? green : navy,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: active ? green : Colors.white12,
        ),
        boxShadow: active
            ? [
                BoxShadow(
                  color: green.withOpacity(.55),
                  blurRadius: 12,
                  spreadRadius: 1,
                ),
              ]
            : [],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            name,
            style: TextStyle(
              color: active ? navy : pale,
              fontSize: 12,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            odds,
            style: TextStyle(
              color: active ? navy : green,
              fontSize: 12,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    ),
  );
}

// BET SLIP
class BetSlipPage extends StatelessWidget {
  const BetSlipPage({super.key});

  @override
  Widget build(BuildContext context) => const BetHistoryPage();
}

// MY PROFILE
class MyProfilePage extends StatelessWidget {
  const MyProfilePage({super.key});

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return Scaffold(
        backgroundColor: panel,
        appBar: AppBar(title: const Text('My Profile')),
        body: const Center(child: Text('အကောင့်ဝင်ထားခြင်း မရှိပါ။')),
      );
    }

    return Scaffold(
      backgroundColor: panel,
      appBar: AppBar(
        title: const Text('My Profile'),
        backgroundColor: panel,
      ),
      body: FutureBuilder<List<DocumentSnapshot<Map<String, dynamic>>>>(
        future: Future.wait([
          FirebaseFirestore.instance.collection('userProfiles').doc(user.uid).get(),
          FirebaseFirestore.instance.collection('pointsAccounts').doc(user.uid).get(),
        ]),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('Profile အချက်အလက် ဖတ်မရပါ။ Internet / Firestore Rules ကို စစ်ဆေးပါ။',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: pale)),
              ),
            );
          }
          final profile = snapshot.data?[0].data() ?? <String, dynamic>{};
          final points = snapshot.data?[1].data() ?? <String, dynamic>{};
          final role = (profile['role'] ?? points['role'] ??
              (AppStore.instance.isOwner ? 'owner' : 'user'))
              .toString().toLowerCase();
          final roleLabel = role == 'owner' ? 'Owner'
              : role == 'agent' ? 'Agent' : 'User';
          final name = profile['displayName']?.toString() ??
              profile['name']?.toString() ?? user.displayName ?? 'မသတ်မှတ်ရသေးပါ';
          final rows = <MapEntry<String, String>>[
            MapEntry('အမည်', name),
            MapEntry('Account အမျိုးအစား', roleLabel),
            MapEntry('Email', user.email ?? 'မရှိပါ'),
            MapEntry('ဖုန်းနံပါတ်', profile['phone']?.toString() ?? 'မရှိပါ'),
            if ((profile['agentCode']?.toString() ?? '').isNotEmpty)
              MapEntry('Agent Code', profile['agentCode'].toString()),
            if ((profile['agentName']?.toString() ?? '').isNotEmpty)
              MapEntry('ချိတ်ဆက်ထားသော Agent', profile['agentName'].toString()),
            MapEntry('Account UID', user.uid),
          ];
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: panel,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: green.withOpacity(.35)),
                ),
                child: Column(
                  children: [
                    CircleAvatar(
                      radius: 30,
                      backgroundColor: green.withOpacity(.15),
                      child: const Icon(Icons.person, color: green, size: 32),
                    ),
                    const SizedBox(height: 10),
                    Text(name, style: const TextStyle(
                      color: pale, fontSize: 18, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 5),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                      decoration: BoxDecoration(
                        color: green.withOpacity(.14),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(roleLabel, style: const TextStyle(
                        color: green, fontWeight: FontWeight.bold)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              ...rows.map((entry) => Card(
                color: panel,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(entry.key, style: const TextStyle(
                        color: Colors.white54, fontSize: 12)),
                      const SizedBox(height: 5),
                      SelectableText(entry.value, style: const TextStyle(color: pale)),
                    ],
                  ),
                ),
              )),
            ],
          );
        },
      ),
    );
  }
}

// ACCOUNT
class AccountPage extends StatelessWidget {
  const AccountPage({super.key});

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;

    return ListView(
      children: [
        pageTitle('Account'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: balanceCard(),
        ),
        const SizedBox(height: 15),
        _accountItem(
          Icons.person,
          'My Profile',
          user?.email ?? 'User',
          () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const MyProfilePage(),
              ),
            );
          },
        ),
        _accountItem(
          Icons.history,
          'My Bet History',
          'View prediction history',
          () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const BetHistoryPage(),
              ),
            );
          },
        ),
        _accountItem(
          Icons.account_balance_wallet,
          'Points History',
          'Demo points transactions',
          () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const PointsHistoryPage(),
              ),
            );
          },
        ),
        if (appRole == 'user') _accountItem(
          Icons.support_agent,
          'My Agent',
          'View assigned Agent',
          () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const MyAgentPage(),
              ),
            );
          },
        ),
        if (appRole == 'agent') AnimatedBuilder(
          animation: AppStore.instance,
          builder: (context, _) {
            if (AppStore.instance.currentAgent == null) return const SizedBox.shrink();
            return _accountItem(
              Icons.account_balance_wallet,
              'Distribute Demo Points',
              'Transfer Points to your assigned Users',
              () => Navigator.push(context, MaterialPageRoute(
                builder: (_) => const PointsManagementPage(),
              )),
            );
          },
        ),
        if (appRole == 'agent') AnimatedBuilder(
          animation: AppStore.instance,
          builder: (context, _) {
            if (AppStore.instance.currentAgent == null) {
              return const SizedBox.shrink();
            }
            return _accountItem(
              Icons.groups_outlined,
              'My Users',
              'Manage users and their betting limits',
              () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const UserManagementPage(),
                  ),
                );
              },
            );
          },
        ),
        _accountItem(
          Icons.language,
          'Language',
          AppStore.instance.english ? 'English' : 'မြန်မာ',
          () => AppStore.instance.toggleLanguage(),
        ),
        if (appRole == 'owner') _accountItem(
          Icons.admin_panel_settings,
          'Owner Management',
          'Owner သီးသန့် စီမံခန့်ခွဲမှုများ',
          () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const AdminPage(),
              ),
            );
          },
        ),
        if (user != null)
          _accountItem(
            Icons.logout,
            'Logout',
            user.email ?? '',
            () async {
              await FirebaseAuth.instance.signOut();
            },
          ),
        const Padding(
          padding: EdgeInsets.all(20),
          child: Text(
            'Great SPORTSBOOK • Demo Version\nPoints have no cash value.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white38,
              fontSize: 11,
            ),
          ),
        ),
      ],
    );
  }

  Widget _accountItem(
    IconData icon,
    String title,
    String subtitle,
    VoidCallback tap,
  ) => ListTile(
    leading: Icon(icon, color: green),
    title: Text(title, style: const TextStyle(color: pale)),
    subtitle: Text(
      subtitle,
      style: const TextStyle(
        color: Colors.white54,
        fontSize: 12,
      ),
    ),
    trailing: const Icon(
      Icons.chevron_right,
      color: Colors.white38,
    ),
    onTap: tap,
  );
}

// USER MANAGEMENT / AGENT-ASSIGNED USER BET LIMITS
class UserManagementPage extends StatefulWidget {
  const UserManagementPage({super.key});

  @override
  State<UserManagementPage> createState() => _UserManagementPageState();
}

class _UserManagementPageState extends State<UserManagementPage> {
  bool saving = false;

  @override
  void initState() {
    super.initState();
    AppStore.instance.addListener(refreshFromStore);
  }

  void refreshFromStore() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    AppStore.instance.removeListener(refreshFromStore);
    super.dispose();
  }

  Future<void> createUser(Map<String, dynamic> agent) async {
    final agentUid = agent['uid']?.toString() ?? '';
    final agentCode = agent['agentCode']?.toString() ?? '';
    if (agentUid.isEmpty || agentCode.length != 6 || agent['active'] != true) {
      showMessage(context, 'Active Agent Code မရှိပါ။');
      return;
    }

    final name = TextEditingController();
    final phone = TextEditingController();
    final password = TextEditingController();
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: panel,
        title: const Text('CREATE USER', style: TextStyle(color: green)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                decoration: const InputDecoration(
                  labelText: 'User Name',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Phone Number',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: password,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Password (အနည်းဆုံး ၆ လုံး)',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Agent Code: $agentCode',
                style: const TextStyle(color: green, fontWeight: FontWeight.bold),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: green,
              foregroundColor: navy,
            ),
            child: const Text('CREATE USER'),
          ),
        ],
      ),
    );

    if (result != true) {
      name.dispose();
      phone.dispose();
      password.dispose();
      return;
    }

    final displayName = name.text.trim();
    final number = normalizePhone(phone.text);
    final pass = password.text;
    name.dispose();
    phone.dispose();
    password.dispose();

    if (displayName.isEmpty) {
      showMessage(context, 'User အမည် ထည့်ပါ။');
      return;
    }
    if (number.length < 7 || number.length > 15) {
      showMessage(context, 'မှန်ကန်တဲ့ ဖုန်းနံပါတ် ထည့်ပါ။');
      return;
    }
    if (pass.length < 6) {
      showMessage(context, 'Password အနည်းဆုံး ၆ လုံး ထည့်ပါ။');
      return;
    }

    FirebaseApp? secondaryApp;
    FirebaseAuth? secondaryAuth;
    UserCredential? credential;
    bool profileCreated = false;
    setState(() => saving = true);

    try {
      try {
        secondaryApp = Firebase.app('userCreator');
      } catch (_) {
        secondaryApp = await Firebase.initializeApp(
          name: 'userCreator',
          options: Firebase.app().options,
        );
      }
      secondaryAuth = FirebaseAuth.instanceFor(app: secondaryApp);
      credential = await secondaryAuth.createUserWithEmailAndPassword(
        email: phoneToEmail(number),
        password: pass,
      );

      final userUid = credential.user!.uid;
      final userDb = FirebaseFirestore.instanceFor(app: secondaryApp!);
      final codeSnapshot = await userDb
          .collection('agentCodes')
          .doc(agentCode)
          .get();
      final codeData = codeSnapshot.data();
      if (!codeSnapshot.exists ||
          codeData == null ||
          codeData['uid'] != agentUid ||
          codeData['active'] != true) {
        throw StateError('Agent Code သည် မမှန်ပါ သို့မဟုတ် Active မဟုတ်ပါ။');
      }

      final minLimit = (codeData['minLimit'] as num?)?.toDouble() ?? 0;
      final maxLimit = (codeData['maxLimit'] as num?)?.toDouble() ?? 0;
      if (maxLimit <= 0 || minLimit > maxLimit) {
        throw StateError('Owner သတ်မှတ်ထားသော Agent Limit မမှန်ပါ။');
      }

      final now = DateTime.now().toUtc().toIso8601String();
      await userDb.collection('userProfiles').doc(userUid).set({
        'uid': userUid,
        'displayName': displayName,
        'phone': number,
        'role': 'user',
        'agentId': agentUid,
        'agentName': codeData['name']?.toString() ?? '',
        'agentCode': agentCode,
        'minBetLimit': minLimit,
        'maxBetLimit': maxLimit,
        'isActive': true,
        'is3DEnabled': true,
        'createdAt': now,
        'updatedAt': now,
      });
      profileCreated = true;

      if (mounted) showMessage(context, 'User အကောင့် ဖန်တီးပြီးပါပြီ။');
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        final message = e.code == 'email-already-in-use'
            ? 'ဒီဖုန်းနံပါတ်ဖြင့် User အကောင့် ရှိပြီးသားပါ။'
            : 'User ဖန်တီးမရပါ: ${e.message ?? e.code}';
        showMessage(context, message);
      }
    } catch (e) {
      if (!profileCreated && credential?.user != null) {
        try {
          await credential!.user!.delete();
        } catch (_) {}
      }
      if (mounted) showMessage(context, 'User ဖန်တီးမရပါ: $e');
    } finally {
      try {
        await secondaryAuth?.signOut();
      } catch (_) {}
      try {
        await secondaryApp?.delete();
      } catch (_) {}
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> editUserLimits(
    Map<String, dynamic> user,
    Map<String, dynamic> agent,
  ) async {
    final minController = TextEditingController(
      text: (user['minBetLimit'] ?? agent['minLimit'] ?? 0).toString(),
    );
    final maxController = TextEditingController(
      text: (user['maxBetLimit'] ?? agent['maxLimit'] ?? 0).toString(),
    );
    final agentMin = (agent['minLimit'] as num?)?.toDouble() ?? 0;
    final agentMax = (agent['maxLimit'] as num?)?.toDouble() ?? 0;

    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: panel,
        title: const Text(
          'USER BET LIMIT',
          style: TextStyle(color: green),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                user['displayName']?.toString() ?? 'User',
                style: const TextStyle(
                  color: pale,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Agent ခွင့်ပြုထားသော Range: $agentMin - $agentMax',
                style: const TextStyle(color: Colors.white60, fontSize: 12),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: minController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'User Minimum Bet',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: maxController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'User Maximum Bet',
                  filled: true,
                  fillColor: navy,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: green,
              foregroundColor: navy,
            ),
            child: const Text('SAVE LIMIT'),
          ),
        ],
      ),
    );

    if (result == true) {
      final minimum = double.tryParse(minController.text.trim());
      final maximum = double.tryParse(maxController.text.trim());
      if (minimum == null ||
          maximum == null ||
          minimum < agentMin ||
          maximum > agentMax ||
          minimum > maximum ||
          maximum <= 0) {
        showMessage(
          context,
          'User Limit သည် Agent ခွင့်ပြုထားသော $agentMin မှ $agentMax အတွင်း ဖြစ်ရပါမည်။',
        );
      } else {
        setState(() => saving = true);
        try {
          await FirebaseFirestore.instance
              .collection('userProfiles')
              .doc(user['uid'].toString())
              .update({
            'minBetLimit': minimum,
            'maxBetLimit': maximum,
            'updatedAt': DateTime.now().toUtc().toIso8601String(),
          });
          if (mounted) {
            showMessage(context, 'User Bet Limit သိမ်းပြီးပါပြီ။');
          }
        } catch (e) {
          if (mounted) showMessage(context, 'Limit သိမ်းမရပါ: $e');
        } finally {
          if (mounted) setState(() => saving = false);
        }
      }
    }

    minController.dispose();
    maxController.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final store = AppStore.instance;
    final owner = store.isOwner;
    final agent = store.currentAgent;

    if (user == null || (!owner && agent == null)) {
      return Scaffold(
        appBar: AppBar(title: const Text('User Management')),
        body: const Center(
          child: Text(
            'Active Agent သာ User Management ကို အသုံးပြုနိုင်ပါသည်။',
            style: TextStyle(color: pale),
          ),
        ),
      );
    }

    final query = owner
        ? FirebaseFirestore.instance.collection('userProfiles')
        : FirebaseFirestore.instance
            .collection('userProfiles')
            .where('agentId', isEqualTo: user.uid);

    return Scaffold(
      appBar: AppBar(title: const Text('User Management')),
      floatingActionButton: !owner && agent != null
          ? FloatingActionButton.extended(
              onPressed: saving ? null : () => createUser(agent!),
              backgroundColor: green,
              foregroundColor: navy,
              icon: const Icon(Icons.person_add_alt_1),
              label: const Text('CREATE USER'),
            )
          : null,
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: query.snapshots(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  'User စာရင်း ဖတ်မရပါ။ Firestore Rules ကို စစ်ဆေးပါ။\n${snapshot.error}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.orangeAccent),
                ),
              ),
            );
          }
          if (!snapshot.hasData) {
            return const Center(
              child: CircularProgressIndicator(color: green),
            );
          }

          final docs = snapshot.data!.docs.where((doc) {
            final data = doc.data();
            return data['role'] == 'user' &&
                (owner || data['agentId'] == user.uid);
          }).toList();

          if (docs.isEmpty) {
            return const Center(
              child: Text(
                'သက်ဆိုင်ရာ User မရှိသေးပါ။ User များကို Agent Code ဖြင့် ချိတ်ဆက်နိုင်ပါသည်။',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white60),
              ),
            );
          }

          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              if (!owner && agent != null)
                Card(
                  color: panel,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      'သင့် Agent Limit: ${agent['minLimit'] ?? 0} - ${agent['maxLimit'] ?? 0}',
                      style: const TextStyle(
                        color: green,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              Card(
                color: panel,
                child: ListTile(
                  title: const Text(
                    'TOTAL USERS',
                    style: TextStyle(color: Colors.white60, fontSize: 11),
                  ),
                  subtitle: Text(
                    '${docs.length}',
                    style: const TextStyle(
                      color: green,
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
              ...docs.map((doc) {
                final data = doc.data();
                final minimum = data['minBetLimit'] ?? 0;
                final maximum = data['maxBetLimit'] ?? 0;
                final active = data['isActive'] != false;
                return Card(
                  color: panel,
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: navy,
                      child: const Icon(Icons.person, color: green),
                    ),
                    title: Text(
                      data['displayName']?.toString() ?? 'User',
                      style: const TextStyle(color: pale),
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: Text(
                        '${data['phone'] ?? ''}\nBet Limit: $minimum - $maximum\n${active ? 'ACTIVE' : 'INACTIVE'}\nBetting: ${data['bettingEnabled'] == false ? 'OFF' : 'ON'}',
                        style: const TextStyle(
                          color: Colors.white60,
                          height: 1.5,
                        ),
                      ),
                    ),
                    isThreeLine: true,
                    trailing: !owner ? Row(mainAxisSize: MainAxisSize.min, children: [Switch(value: data['bettingEnabled'] != false, activeColor: green, onChanged: saving ? null : (enabled) async { try { await FirebaseFirestore.instance.collection('userProfiles').doc(doc.id).update({'bettingEnabled': enabled, 'updatedAt': DateTime.now().toUtc().toIso8601String()}); } catch (e) { if (context.mounted) showMessage(context, 'Betting ခွင့်ပြင်မရပါ: $e'); } }), IconButton(onPressed: saving ? null : () => editUserLimits(data, agent!), icon: const Icon(Icons.tune, color: green), tooltip: 'Set User Limits')]) : const Icon(Icons.visibility_outlined, color: green),
                    onTap: !owner && !saving
                        ? () => editUserLimits(data, agent!)
                        : null,
                  ),
                );
              }),
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  'Agent သည် Owner သတ်မှတ်ထားသော Min/Max Range အတွင်း၌သာ User Limit သတ်မှတ်နိုင်ပါသည်။',
                  style: TextStyle(
                    color: Colors.white54,
                    fontSize: 11,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// DEMO POINTS MANAGEMENT — Owner mints to Agents; Agents distribute to assigned Users.
class PointsManagementPage extends StatefulWidget {
  const PointsManagementPage({super.key});
  @override
  State<PointsManagementPage> createState() => _PointsManagementPageState();
}

class _PointsManagementPageState extends State<PointsManagementPage> {
  final amountController = TextEditingController();
  String? selectedUid;
  bool saving = false;
  bool deduct = false;

  @override
  void dispose() {
    amountController.dispose();
    super.dispose();
  }

  Future<void> transfer(Map<String, dynamic> recipient, bool owner) async {
    if (saving) return;
    final user = FirebaseAuth.instance.currentUser;
    final amount = int.tryParse(amountController.text.trim());
    final targetUid = recipient['uid']?.toString() ?? '';
    if (user == null || targetUid.isEmpty || amount == null || amount <= 0) {
      showMessage(context, 'လက်ခံသူနဲ့ မှန်ကန်တဲ့ Points ပမာဏ ထည့်ပါ။');
      return;
    }
    if (owner && recipient['active'] == false) {
      showMessage(context, 'Inactive Agent ကို Points စီမံမပေးနိုင်ပါ။');
      return;
    }
    if (!owner && recipient['agentId']?.toString() != user.uid) {
      showMessage(context, 'ကိုယ့်အောက်က User ကိုသာ Points စီမံနိုင်ပါသည်။');
      return;
    }

    setState(() => saving = true);
    try {
      final db = FirebaseFirestore.instance;
      final targetRef = db.collection('pointsAccounts').doc(targetUid);
      final actorRef = db.collection('pointsAccounts').doc(user.uid);
      final txRef = db.collection('pointsTransactions').doc();
      await db.runTransaction((transaction) async {
        final targetSnapshot = await transaction.get(targetRef);
        final targetData = targetSnapshot.data() ?? <String, dynamic>{};
        final targetBefore = (targetData['balance'] as num?)?.toInt() ?? 0;

        if (owner) {
          if (!AppStore.instance.isOwner) {
            throw StateError('Owner သာ Agent Points ကို စီမံနိုင်ပါသည်။');
          }
          if (deduct && !targetSnapshot.exists) {
            throw StateError('Agent Points Account မရှိသေးပါ။');
          }
          if (targetSnapshot.exists && targetData['role'] != 'agent') {
            throw StateError('လက်ခံသူ Account သည် Agent မဟုတ်ပါ။');
          }
          if (deduct && targetBefore < amount) {
            throw StateError('Agent Points မလုံလောက်ပါ။');
          }
          final targetAfter = deduct ? targetBefore - amount : targetBefore + amount;
          if (targetSnapshot.exists) {
            transaction.update(targetRef, {
              'balance': targetAfter,
              'updatedAt': FieldValue.serverTimestamp(),
              'lastTransactionId': txRef.id,
            });
          } else {
            transaction.set(targetRef, {
              'uid': targetUid,
              'role': 'agent',
              'balance': targetAfter,
              'updatedAt': FieldValue.serverTimestamp(),
              'lastTransactionId': txRef.id,
            });
          }
          transaction.set(txRef, {
            'type': deduct ? 'ownerDebit' : 'ownerCredit',
            'actorUid': user.uid,
            'senderUid': user.uid,
            'senderName': 'Owner',
            'receiverUid': targetUid,
            'receiverName': recipient['name']?.toString() ?? 'Agent',
            'userId': targetUid,
            'agentId': targetUid,
            'amount': amount,
            'senderBefore': 0,
            'senderAfter': 0,
            'receiverBefore': targetBefore,
            'receiverAfter': targetAfter,
            'balanceBefore': targetBefore,
            'balanceAfter': targetAfter,
            'createdAt': FieldValue.serverTimestamp(),
          });
          return;
        }

        final actorSnapshot = await transaction.get(actorRef);
        final targetProfileSnapshot = targetSnapshot.exists
            ? null
            : await transaction.get(
                db.collection('userProfiles').doc(targetUid),
              );
        if (!actorSnapshot.exists || (deduct && !targetSnapshot.exists)) {
          throw StateError('Agent သို့မဟုတ် User Points Account မရှိသေးပါ။');
        }
        final actorData = actorSnapshot.data()!;
        final targetProfile = targetProfileSnapshot?.data();
        final validExistingUserAccount = targetSnapshot.exists &&
            targetData['role'] == 'user' &&
            targetData['agentId']?.toString() == user.uid;
        final validNewUserAccount = !targetSnapshot.exists &&
            targetProfileSnapshot?.exists == true &&
            targetProfile?['role'] == 'user' &&
            targetProfile?['isActive'] == true &&
            targetProfile?['agentId']?.toString() == user.uid;
        if (actorData['role'] != 'agent' ||
            (!validExistingUserAccount && !validNewUserAccount)) {
          throw StateError('ကိုယ့် Agent အောက်ရှိ User Account မဟုတ်ပါ။');
        }
        final agentBefore = (actorData['balance'] as num?)?.toInt() ?? 0;
        if (deduct) {
          if (targetBefore < amount) {
            throw StateError('User Points မလုံလောက်ပါ။');
          }
          final userAfter = targetBefore - amount;
          final agentAfter = agentBefore + amount;
          transaction.update(targetRef, {
            'balance': userAfter,
            'updatedAt': FieldValue.serverTimestamp(),
            'lastTransactionId': txRef.id,
          });
          transaction.update(actorRef, {
            'balance': agentAfter,
            'updatedAt': FieldValue.serverTimestamp(),
            'lastTransactionId': txRef.id,
          });
          transaction.set(txRef, {
            'type': 'agentDebit',
            'actorUid': user.uid,
            'senderUid': targetUid,
            'senderName': recipient['displayName']?.toString() ?? 'User',
            'receiverUid': user.uid,
            'receiverName': AppStore.instance.currentAgent?['name']?.toString() ?? 'Agent',
            'userId': targetUid,
            'agentId': user.uid,
            'amount': amount,
            'senderBefore': targetBefore,
            'senderAfter': userAfter,
            'receiverBefore': agentBefore,
            'receiverAfter': agentAfter,
            'balanceBefore': targetBefore,
            'balanceAfter': userAfter,
            'createdAt': FieldValue.serverTimestamp(),
          });
        } else {
          if (agentBefore < amount) {
            throw StateError('Agent Points မလုံလောက်ပါ။');
          }
          final agentAfter = agentBefore - amount;
          final userAfter = targetBefore + amount;
          transaction.update(actorRef, {
            'balance': agentAfter,
            'updatedAt': FieldValue.serverTimestamp(),
            'lastTransactionId': txRef.id,
          });
          transaction.set(targetRef, {
            'uid': targetUid,
            'role': 'user',
            'agentId': user.uid,
            'balance': userAfter,
            'updatedAt': FieldValue.serverTimestamp(),
            'lastTransactionId': txRef.id,
          });
          transaction.set(txRef, {
            'type': 'transfer',
            'actorUid': user.uid,
            'senderUid': user.uid,
            'senderName': AppStore.instance.currentAgent?['name']?.toString() ?? 'Agent',
            'receiverUid': targetUid,
            'receiverName': recipient['displayName']?.toString() ?? 'User',
            'userId': targetUid,
            'agentId': user.uid,
            'amount': amount,
            'senderBefore': agentBefore,
            'senderAfter': agentAfter,
            'receiverBefore': targetBefore,
            'receiverAfter': userAfter,
            'balanceBefore': targetBefore,
            'balanceAfter': userAfter,
            'createdAt': FieldValue.serverTimestamp(),
          });
        }
      });
      amountController.clear();
      if (!owner) {
        try {
          await AppStore.instance.loadPointsAccount();
        } catch (refreshError) {
          debugPrint('Points balance refresh: $refreshError');
        }
      }
      if (mounted) {
        showMessage(context, deduct
            ? 'Demo Points နုတ်ယူပြီးပါပြီ။'
            : 'Demo Points လွှဲပြောင်းပြီးပါပြီ။');
      }
    } catch (e) {
      if (mounted) showMessage(context, 'Points စီမံမရပါ: ' + e.toString());
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget actionSelector() => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    activeColor: green,
    title: const Text('Points နုတ်ယူမည်', style: TextStyle(color: pale)),
    subtitle: const Text('ပိတ်ထားလျှင် Points ဖြည့်/လွှဲမည်', style: TextStyle(color: Colors.white54, fontSize: 11)),
    value: deduct,
    onChanged: saving ? null : (value) => setState(() => deduct = value),
  );

  Widget amountField() => TextField(
    controller: amountController,
    keyboardType: TextInputType.number,
    decoration: const InputDecoration(labelText: 'Demo Points ပမာဏ', hintText: 'ဥပမာ - 10000', filled: true, fillColor: panel),
  );

  Widget ownerPicker() => AnimatedBuilder(
    animation: AppStore.instance,
    builder: (context, _) {
      final agents = AppStore.instance.agents.where((a) => a['active'] != false).toList();
      if (agents.isEmpty) return const Text('Active Agent မရှိသေးပါ။', style: TextStyle(color: pale));
      final value = agents.any((a) => a['uid']?.toString() == selectedUid) ? selectedUid : agents.first['uid']?.toString();
      final selected = agents.firstWhere((a) => a['uid']?.toString() == value);
      return Column(children: [
        DropdownButtonFormField<String>(
          value: value, decoration: const InputDecoration(labelText: 'Points ဖြည့်မည့် Agent'),
          items: agents.map((a) => DropdownMenuItem(value: a['uid']?.toString(), child: Text(a['name']?.toString() ?? 'Agent'))).toList(),
          onChanged: saving ? null : (v) => setState(() => selectedUid = v),
        ),
        const SizedBox(height: 14), actionSelector(),
        const SizedBox(height: 14), amountField(), const SizedBox(height: 14),
        SizedBox(width: double.infinity, child: ElevatedButton.icon(
          onPressed: saving ? null : () => transfer(selected, true),
          icon: Icon(deduct ? Icons.remove_circle_outline : Icons.add_circle_outline),
          label: Text(saving ? 'PLEASE WAIT...' : (deduct ? 'DEDUCT AGENT POINTS' : 'CREATE & CREDIT POINTS')),
        )),
      ]);
    },
  );

  Widget agentPicker() {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return const SizedBox.shrink();
    final query = FirebaseFirestore.instance.collection('userProfiles').where('agentId', isEqualTo: user.uid);
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: query.snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) return Text('User စာရင်းဖတ်မရပါ: ' + snapshot.error.toString(), style: const TextStyle(color: Colors.orangeAccent));
        if (!snapshot.hasData) return const Center(child: CircularProgressIndicator(color: green));
        final users = snapshot.data!.docs.map((d) => d.data()).where((u) => u['isActive'] != false).toList();
        if (users.isEmpty) return const Text('ကိုယ့်အောက်မှာ Active User မရှိသေးပါ။', style: TextStyle(color: pale));
        final value = users.any((u) => u['uid']?.toString() == selectedUid) ? selectedUid : users.first['uid']?.toString();
        final selected = users.firstWhere((u) => u['uid']?.toString() == value);
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: FirebaseFirestore.instance.collection('pointsAccounts').doc(user.uid).snapshots(),
            builder: (context, account) {
              final balance = (account.data?.data()?['balance'] as num?)?.toInt() ?? 0;
              return Card(color: panel, child: ListTile(
                title: const Text('YOUR AVAILABLE POINTS', style: TextStyle(color: Colors.white60, fontSize: 11)),
                subtitle: Text(balance.toString() + ' PTS', style: const TextStyle(color: green, fontSize: 22, fontWeight: FontWeight.bold)),
              ));
            },
          ),
          DropdownButtonFormField<String>(
            value: value, decoration: const InputDecoration(labelText: 'Points ဖြည့်မည့် User'),
            items: users.map((u) => DropdownMenuItem(value: u['uid']?.toString(), child: Text(u['displayName']?.toString() ?? 'User'))).toList(),
            onChanged: saving ? null : (v) => setState(() => selectedUid = v),
          ),
          const SizedBox(height: 14), actionSelector(),
          const SizedBox(height: 14), amountField(), const SizedBox(height: 14),
          SizedBox(width: double.infinity, child: ElevatedButton.icon(
            onPressed: saving ? null : () => transfer(selected, false),
            icon: Icon(deduct ? Icons.remove_circle_outline : Icons.send),
            label: Text(saving ? 'PLEASE WAIT...' : (deduct ? 'DEDUCT USER POINTS' : 'TRANSFER POINTS')),
          )),
        ]);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final owner = AppStore.instance.isOwner;
    if (!owner && AppStore.instance.currentAgent == null) {
      return const Scaffold(body: Center(child: Text('Active Agent သာ Points လွှဲနိုင်ပါသည်။')));
    }
    return Scaffold(
      appBar: AppBar(title: Text(owner ? 'DEMO POINTS MANAGEMENT' : 'DISTRIBUTE POINTS')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(owner
          ? 'Owner သည် Points ကို အကန့်အသတ်မရှိ ဖန်တီးပြီး Agent များကိုသာ ဖြည့်ပေးနိုင်သည်။'
          : 'ကိုယ့် Agent လက်ကျန်ထဲမှ ကိုယ့်အောက်ရှိ User များကိုသာ လွှဲပေးနိုင်သည်။',
          style: const TextStyle(color: pale, height: 1.5)),
        const SizedBox(height: 18),
        if (owner) ownerPicker() else agentPicker(),
        const SizedBox(height: 18),
        const Text('Demo Points သီးသန့်ဖြစ်ပြီး ငွေသားတန်ဖိုး မရှိပါ။', style: TextStyle(color: Colors.white54, fontSize: 11)),
      ]),
    );
  }
}

// POINTS HISTORY
class PointsHistoryPage extends StatefulWidget {
  const PointsHistoryPage({super.key});

  @override
  State<PointsHistoryPage> createState() => _PointsHistoryPageState();
}

class _PointsHistoryPageState extends State<PointsHistoryPage> {
  String period = 'Today';
  double? firestoreClosingBalance;
  bool viewingAgentHistory = false;
  late Future<List<Map<String, dynamic>>> transactionsFuture;

  @override
  void initState() {
    super.initState();
    transactionsFuture = loadTransactions();
  }

  Future<List<Map<String, dynamic>>> loadTransactions() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return [];

    final db = FirebaseFirestore.instance;
    if (!AppStore.instance.isOwner) {
      final accountSnapshot = await db.collection('pointsAccounts').doc(user.uid).get();
      final account = accountSnapshot.data() ?? <String, dynamic>{};
      viewingAgentHistory = AppStore.instance.currentAgent != null ||
          account['role'] == 'agent';
      firestoreClosingBalance = accountSnapshot.exists
          ? ((account['balance'] as num?)?.toDouble() ?? 0).roundToDouble()
          : null;
    } else {
      viewingAgentHistory = false;
      firestoreClosingBalance = null;
    }
    final collected = <String, Map<String, dynamic>>{};

    if (AppStore.instance.isOwner) {
      final snapshot = await db.collection('pointsTransactions').get();
      for (final doc in snapshot.docs) {
        collected[doc.id] = {...doc.data(), '_documentId': doc.id};
      }
    } else {
      final own = await db.collection('pointsTransactions')
          .where('userId', isEqualTo: user.uid).get();
      for (final doc in own.docs) {
        collected[doc.id] = {...doc.data(), '_documentId': doc.id};
      }

      if (viewingAgentHistory) {
        final forAgent = await db.collection('pointsTransactions')
            .where('agentId', isEqualTo: user.uid).get();
        for (final doc in forAgent.docs) {
          collected[doc.id] = {...doc.data(), '_documentId': doc.id};
        }
      }
    }

    final result = collected.values.toList();
    result.sort((a, b) => transactionDate(b).compareTo(transactionDate(a)));
    return result;
  }

  DateTime transactionDate(Map<String, dynamic> item) {
    final value = item['createdAt'];
    if (value is Timestamp) return value.toDate();
    return DateTime.tryParse(value?.toString() ?? '') ?? DateTime(2000);
  }

  bool matchesPeriod(Map<String, dynamic> item) {
    final date = transactionDate(item);
    final now = DateTime.now();
    if (period == 'Today') {
      return date.year == now.year &&
          date.month == now.month &&
          date.day == now.day;
    }
    if (period == 'Monthly') {
      return date.year == now.year && date.month == now.month;
    }
    return true;
  }

  int signedAmount(Map<String, dynamic> item) {
    final type = item['type']?.toString() ?? '';
    final amount = (item['amount'] as num?)?.toInt() ?? 0;
    final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    final outgoing = (type == 'transfer' || type == 'agentDebit')
        ? item['senderUid']?.toString() == uid
        : isOutgoing(type);
    return outgoing ? -amount : amount;
  }

  int totalFor(List<Map<String, dynamic>> items, bool Function(String) test) {
    return items.fold<int>(0, (sum, item) {
      final type = item['type']?.toString() ?? '';
      return test(type) ? sum + ((item['amount'] as num?)?.toInt() ?? 0) : sum;
    });
  }

  Widget _summaryTile(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(color: Colors.white60, fontSize: 11)),
          const SizedBox(height: 5),
          Text(value, style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 15)),
        ],
      ),
    );
  }

  String transactionLabel(String type) {
    switch (type) {
      case 'credit': return 'Points Credit';
      case 'debit': return 'Points Debit';
      case 'transferIn': return 'Transfer In';
      case 'transferOut': return 'Transfer Out';
      case 'transfer': return 'Points Transfer';
      case 'ownerCredit': return 'Owner Points Credit';
      case 'ownerDebit': return 'Owner Points Deduction';
      case 'agentDebit': return 'Agent User Points Deduction';
      case 'bet': return 'Bet Points';
      case '3dBet': return '3D Bet Points';
      case '3dPayout': return '3D Win Points';
      case 'win': return 'Win Points';
      case 'loss': return 'Loss Points';
      case 'refund': return 'Refund';
      default: return type.isEmpty ? 'Transaction' : type;
    }
  }

  bool isOutgoing(String type) =>
      type == 'debit' || type == 'transferOut' || type == 'ownerDebit' || type == 'agentDebit' || type == 'bet' || type == '3dBet' || type == 'loss';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Points History'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: () => setState(() {
              transactionsFuture = loadTransactions();
            }),
            icon: const Icon(Icons.refresh, color: green),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'Today', label: Text('Today')),
                ButtonSegment(value: 'Monthly', label: Text('Monthly')),
                ButtonSegment(value: 'All', label: Text('All')),
              ],
              selected: {period},
              onSelectionChanged: (value) =>
                  setState(() => period = value.first),
              style: SegmentedButton.styleFrom(
                selectedBackgroundColor: green,
                selectedForegroundColor: navy,
              ),
            ),
          ),
          Expanded(
            child: FutureBuilder<List<Map<String, dynamic>>>(
              future: transactionsFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(
                    child: CircularProgressIndicator(color: green),
                  );
                }
                if (snapshot.hasError) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        'Points History ဖတ်မရပါ။ Firestore Rules နှင့် အင်တာနက်ကို စစ်ဆေးပါ။\n${snapshot.error}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.orangeAccent),
                      ),
                    ),
                  );
                }

                final all = snapshot.data ?? [];
                final filtered = all.where(matchesPeriod).toList();
                final chronological = [...filtered]
                  ..sort((a, b) => transactionDate(a).compareTo(transactionDate(b)));
                final now = DateTime.now();
                final periodStart = period == 'Today'
                    ? DateTime(now.year, now.month, now.day)
                    : (period == 'Monthly'
                        ? DateTime(now.year, now.month, 1)
                        : null);
                int? openingBalance;
                int balanceAfterFor(Map<String, dynamic> item) {
                  final isSenderTransfer = (item['type'] == 'transfer' || item['type'] == 'agentDebit') &&
                      item['senderUid']?.toString() == FirebaseAuth.instance.currentUser?.uid;
                  final isAgentDebitReceiver = item['type'] == 'agentDebit' &&
                      item['receiverUid']?.toString() == FirebaseAuth.instance.currentUser?.uid;
                  return ((isSenderTransfer ? item['senderAfter'] :
                      (isAgentDebitReceiver ? item['receiverAfter'] : item['balanceAfter'])) as num?)?.toInt() ?? 0;
                }
                int balanceBeforeFor(Map<String, dynamic> item) {
                  final isSenderTransfer = (item['type'] == 'transfer' || item['type'] == 'agentDebit') &&
                      item['senderUid']?.toString() == FirebaseAuth.instance.currentUser?.uid;
                  final isAgentDebitReceiver = item['type'] == 'agentDebit' &&
                      item['receiverUid']?.toString() == FirebaseAuth.instance.currentUser?.uid;
                  return ((isSenderTransfer ? item['senderBefore'] :
                      (isAgentDebitReceiver ? item['receiverBefore'] : item['balanceBefore'])) as num?)?.toInt() ??
                      (balanceAfterFor(item) - signedAmount(item));
                }
                // Agent history also includes assigned Users' activity.
                // Calculate the opening balance from the Agent's own ledger only.
                final currentUid = FirebaseAuth.instance.currentUser?.uid ?? '';
                final accountLedger = viewingAgentHistory
                    ? all.where((item) =>
                        item['userId']?.toString() == currentUid ||
                        item['senderUid']?.toString() == currentUid ||
                        item['receiverUid']?.toString() == currentUid).toList()
                    : all;
                final periodAccountLedger = accountLedger
                    .where(matchesPeriod).toList()
                  ..sort((a, b) => transactionDate(a).compareTo(transactionDate(b)));
                if (!AppStore.instance.isOwner) {
                  if (periodStart != null) {
                    final prior = accountLedger.where((item) =>
                      transactionDate(item).isBefore(periodStart)).toList()
                      ..sort((a, b) => transactionDate(b).compareTo(transactionDate(a)));
                    if (prior.isNotEmpty) {
                      openingBalance = balanceAfterFor(prior.first);
                    } else if (periodAccountLedger.isNotEmpty) {
                      openingBalance = balanceBeforeFor(periodAccountLedger.first);
                    }
                  } else if (periodAccountLedger.isNotEmpty) {
                    openingBalance = balanceBeforeFor(periodAccountLedger.first);
                  }
                }
                // Agent summary tiles show only the Agent account's own ledger.
                // Assigned Users' bets/transfers remain visible in the activity list,
                // but must not inflate the Agent's personal totals.
                final summaryItems = viewingAgentHistory
                    ? periodAccountLedger
                    : filtered;
                final recharge = totalFor(summaryItems, (type) =>
                    type == 'credit' || type == 'transferIn' || type == 'refund' || type == 'win' || type == 'ownerCredit' || type == '3dPayout')
                    + summaryItems.where((item) =>
                        (item['type'] == 'transfer' && item['receiverUid']?.toString() == currentUid) ||
                        (item['type'] == 'agentDebit' && item['receiverUid']?.toString() == currentUid))
                        .fold<int>(0, (sum, item) => sum + ((item['amount'] as num?)?.toInt() ?? 0));
                final withdraw = totalFor(summaryItems, (type) =>
                    type == 'debit' || type == 'transferOut')
                    + summaryItems.where((item) =>
                        (item['type'] == 'transfer' && item['senderUid']?.toString() == currentUid) ||
                        (item['type'] == 'agentDebit' && item['senderUid']?.toString() == currentUid) ||
                        (item['type'] == 'ownerDebit' && item['receiverUid']?.toString() == currentUid))
                        .fold<int>(0, (sum, item) => sum + ((item['amount'] as num?)?.toInt() ?? 0));
                final betPoints = totalFor(summaryItems, (type) =>
                    type == 'bet' || type == '3dBet');
                final closingBalance = firestoreClosingBalance?.round();

                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(child: _summaryTile(
                                AppStore.instance.isOwner
                                    ? 'Owner ကိုယ်ပိုင်လက်ကျန်'
                                    : (period == 'Today' ? 'ယခင်လက်ကျန်*' :
                                        (period == 'Monthly' ? 'လအစ လက်ကျန်*' : 'အစလက်ကျန်*')),
                                openingBalance == null
                                    ? (AppStore.instance.isOwner ? 'မသက်ဆိုင်ပါ' : '—')
                                    : '$openingBalance Pts',
                                pale,
                              )),
                              const SizedBox(width: 8),
                              Expanded(child: _summaryTile(
                                'လက်ရှိလက်ကျန်',
                                closingBalance == null
                                    ? (AppStore.instance.isOwner ? 'Owner ကိုယ်ပိုင် Points Account မရှိပါ' : 'Points Account မရှိသေးပါ')
                                    : '$closingBalance Pts',
                                green,
                              )),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(child: _summaryTile('Recharge / ဝင်', '$recharge Pts', green)),
                              const SizedBox(width: 8),
                              Expanded(child: _summaryTile('Withdraw / ထုတ်', '$withdraw Pts', Colors.orangeAccent)),
                            ],
                          ),
                          const SizedBox(height: 8),
                          _summaryTile('Bet Points / လောင်းကြေး', '$betPoints Pts', pale),
                          if (openingBalance == null && !AppStore.instance.isOwner)
                            const Padding(
                              padding: EdgeInsets.only(top: 5),
                              child: Text('မှတ်တမ်းမရှိသေးသဖြင့် ကာလအစလက်ကျန်ကို မတွက်နိုင်ပါ။',
                                style: TextStyle(color: Colors.white54, fontSize: 10)),
                            )
                          else if (openingBalance != null)
                            const Padding(
                              padding: EdgeInsets.only(top: 5),
                              child: Text('* Transaction မှတ်တမ်းအပြည့်အစုံရှိမှသာ ကာလအစလက်ကျန် တိကျပါမည်။',
                                style: TextStyle(color: Colors.white54, fontSize: 10)),
                            ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: filtered.isEmpty
                          ? Center(
                              child: Text(
                                all.isEmpty
                                    ? 'Points Transaction မှတ်တမ်း မရှိသေးပါ။'
                                    : '$period အတွင်း မှတ်တမ်းမရှိပါ။',
                                style: const TextStyle(color: Colors.white60),
                              ),
                            )
                          : ListView.builder(
                        padding: const EdgeInsets.all(12),
                        itemCount: filtered.length,
                        itemBuilder: (context, index) {
                          final item = filtered[index];
                    final type = item['type']?.toString() ?? '';
                    final amount = (item['amount'] as num?)?.toInt() ?? 0;
                    final isSenderTransfer = (type == 'transfer' || type == 'agentDebit') &&
                        item['senderUid']?.toString() == currentUid;
                    final isAgentDebitReceiver = type == 'agentDebit' && item['receiverUid']?.toString() == currentUid;
                    final balanceAfter = ((isSenderTransfer ? item['senderAfter'] :
                        (isAgentDebitReceiver ? item['receiverAfter'] : item['balanceAfter'])) as num?)?.toInt() ?? 0;
                    final date = transactionDate(item);
                    final outgoing = (type == 'transfer' || type == 'agentDebit')
                        ? item['senderUid']?.toString() == currentUid
                        : isOutgoing(type);
                    final relatedName = item['relatedUserName']?.toString() ??
                        ((type == 'transfer' || type == 'agentDebit')
                            ? (isSenderTransfer
                                ? item['receiverName']?.toString()
                                : item['senderName']?.toString()) ?? ''
                            : ((type == 'ownerCredit' || type == 'ownerDebit')
                            ? (AppStore.instance.isOwner
                                ? (item['receiverName']?.toString() ?? '')
                                : 'Owner')
                            : ''));
                    final activityUserName = item['userName']?.toString().isNotEmpty == true
                        ? item['userName'].toString()
                        : (type == '3dPayout' ? '' : (item['senderName']?.toString() ?? ''));

                    return Card(
                      color: panel,
                      margin: const EdgeInsets.only(bottom: 9),
                      child: Padding(
                        padding: const EdgeInsets.all(13),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  outgoing
                                      ? Icons.south_west
                                      : Icons.north_east,
                                  color: outgoing
                                      ? Colors.orangeAccent
                                      : green,
                                  size: 19,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    transactionLabel(type),
                                    style: const TextStyle(
                                      color: pale,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                Text(
                                  '${outgoing ? '-' : '+'}$amount Pts',
                                  style: TextStyle(
                                    color: outgoing
                                        ? Colors.orangeAccent
                                        : green,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 7),
                            if ((item['description']?.toString() ?? '').isNotEmpty)
                              Text(
                                item['description'].toString(),
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                            if (relatedName.isNotEmpty)
                              Text(
                                'Related: $relatedName',
                                style: const TextStyle(
                                  color: Colors.white54,
                                  fontSize: 11,
                                ),
                              ),
                            if (viewingAgentHistory &&
                                item['userId']?.toString() != currentUid &&
                                type != 'transfer' &&
                                type != 'agentDebit' &&
                                activityUserName.isNotEmpty)
                              Text(
                                'User: $activityUserName',
                                style: const TextStyle(
                                  color: Colors.white54,
                                  fontSize: 11,
                                ),
                              ),
                            const SizedBox(height: 7),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  '${date.day}/${date.month}/${date.year}  '
                                  '${date.hour.toString().padLeft(2, '0')}:'
                                  '${date.minute.toString().padLeft(2, '0')}',
                                  style: const TextStyle(
                                    color: Colors.white54,
                                    fontSize: 10,
                                  ),
                                ),
                                Text(
                                  '${viewingAgentHistory && item['userId']?.toString() != currentUid && type != 'transfer' ? 'User Balance' : 'Balance'}: $balanceAfter Pts',
                                  style: const TextStyle(
                                    color: green,
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                          );
                        },
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// HISTORY
class BetHistoryPage extends StatefulWidget {
  const BetHistoryPage({super.key});

  @override
  State<BetHistoryPage> createState() => _BetHistoryPageState();
}

class _BetHistoryPageState extends State<BetHistoryPage> {
  late Future<List<Map<String, dynamic>>> historyFuture;

  @override
  void initState() {
    super.initState();
    historyFuture = loadHistory();
  }

  Future<List<Map<String, dynamic>>> loadHistory() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return [];
    final db = FirebaseFirestore.instance;
    Query<Map<String, dynamic>> query = db.collection('betRecords');
    final store = AppStore.instance;
    if (store.isOwner) {
      // Owner may review all users' records.
    } else if (store.currentAgent != null) {
      query = query.where('agentIdAtPlacement', isEqualTo: user.uid);
    } else {
      query = query.where('userId', isEqualTo: user.uid);
    }
    final snapshot = await query.get();
    final records = snapshot.docs.map((doc) {
      return <String, dynamic>{...doc.data(), 'id': doc.id};
    }).toList();
    DateTime dateOf(Map<String, dynamic> item) {
      final value = item['createdAt'];
      if (value is Timestamp) return value.toDate();
      if (value is DateTime) return value;
      return DateTime.tryParse(value?.toString() ?? '') ?? DateTime(2000);
    }
    records.sort((a, b) => dateOf(b).compareTo(dateOf(a)));
    return records;
  }

  DateTime dateOf(Map<String, dynamic> item) {
    final value = item['createdAt'];
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;
    return DateTime.tryParse(value?.toString() ?? '') ?? DateTime(2000);
  }

  @override
  Widget build(BuildContext context) {
    final store = AppStore.instance;
    return Scaffold(
      appBar: AppBar(
        title: const Text('My Bet History'),
        actions: [
          IconButton(
            onPressed: () => setState(() => historyFuture = loadHistory()),
            icon: const Icon(Icons.refresh, color: green),
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: historyFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator(color: green));
          }
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  'Bet History ဖတ်မရပါ။ Firestore Rules နှင့် Internet ကို စစ်ဆေးပါ။\n${snapshot.error}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.orangeAccent),
                ),
              ),
            );
          }
          final records = snapshot.data ?? [];
          if (records.isEmpty) {
            return const Center(
              child: Text('Bet History မရှိသေးပါ။',
                style: TextStyle(color: Colors.white60)),
            );
          }
          return ListView.builder(
            padding: const EdgeInsets.all(12),
            itemCount: records.length,
            itemBuilder: (context, index) {
              final r = records[index];
              final selections = (r['selections'] as List?) ?? [];
              final date = dateOf(r);
              return Card(
                color: panel,
                margin: const EdgeInsets.only(bottom: 12),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(r['betType']?.toString() ?? r['type']?.toString() ?? '',
                            style: const TextStyle(color: green,
                              fontWeight: FontWeight.bold, fontSize: 16)),
                          Text(r['status']?.toString() ?? 'pending',
                            style: const TextStyle(color: Colors.orangeAccent, fontSize: 10)),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        '${date.day}/${date.month}/${date.year} '
                        '${date.hour.toString().padLeft(2, '0')}:'
                        '${date.minute.toString().padLeft(2, '0')}',
                        style: const TextStyle(color: Colors.white54, fontSize: 11),
                      ),
                      if (store.isOwner || store.currentAgent != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            'User: ${r['userName']?.toString() ?? r['userId']?.toString() ?? '—'}',
                            style: const TextStyle(color: Colors.white54, fontSize: 11),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          'Agent: ${(r['agentNameAtPlacement']?.toString() ?? '').isNotEmpty ? r['agentNameAtPlacement'] : '—'}',
                          style: const TextStyle(color: Colors.white54, fontSize: 11),
                        ),
                      ),
                      const Divider(color: Colors.white24),
                      ...selections.map((selection) {
                        final item = Map<String, dynamic>.from(selection as Map);
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(item['match']?.toString() ?? '',
                                style: const TextStyle(color: Colors.white60, fontSize: 11)),
                              const SizedBox(height: 3),
                              Text(item['team']?.toString() ?? '',
                                style: const TextStyle(color: pale, fontWeight: FontWeight.bold)),
                              Text('ကြေး ${item['odds']} • ${item['type']}',
                                style: const TextStyle(color: green, fontSize: 11)),
                            ],
                          ),
                        );
                      }),
                      const Divider(color: Colors.white24),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('BET AMT', style: TextStyle(color: pale)),
                          Text('${((r['stake'] ?? 0) as num).toStringAsFixed(0)} PTS',
                            style: const TextStyle(color: green,
                              fontWeight: FontWeight.bold, fontSize: 16)),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

// ADMIN LOGIN
class AdminLoginPage extends StatefulWidget {
  const AdminLoginPage({super.key});

  @override
  State<AdminLoginPage> createState() => _AdminLoginPageState();
}

class _AdminLoginPageState extends State<AdminLoginPage> {
  final emailController = TextEditingController();
  final passwordController = TextEditingController();
  bool loading = false;

  @override
  void dispose() {
    emailController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  Future<void> login() async {
    setState(() => loading = true);
    try {
      final credential =
          await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: emailController.text.trim(),
        password: passwordController.text,
      );

      if (!mounted) return;

      if (credential.user?.uid != adminUid) {
        await FirebaseAuth.instance.signOut();
        throw Exception('Owner account မဟုတ်ပါ။');
      }

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const AdminPage()),
      );
    } catch (e) {
      if (mounted) showMessage(context, 'Login မအောင်မြင်ပါ: $e');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Owner Login')),
    body: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(
            Icons.admin_panel_settings,
            color: green,
            size: 65,
          ),
          const SizedBox(height: 20),
          TextField(
            controller: emailController,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(
              labelText: 'Email',
              filled: true,
              fillColor: panel,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: passwordController,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Password',
              filled: true,
              fillColor: panel,
            ),
          ),
          const SizedBox(height: 20),
          ElevatedButton(
            onPressed: loading ? null : login,
            style: ElevatedButton.styleFrom(
              backgroundColor: green,
              foregroundColor: navy,
              minimumSize: const Size(double.infinity, 48),
            ),
            child: Text(loading ? 'Please wait...' : 'LOGIN'),
          ),
        ],
      ),
    ),
  );
}

// ADMIN PAGE
class AdminPage extends StatefulWidget {
  const AdminPage({super.key});

  @override
  State<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> {
  final titleController = TextEditingController();
  final messageController = TextEditingController();
  final imageUrlController = TextEditingController();
  bool saving = false;

  @override
  void initState() {
    super.initState();
    loadAdminAgents();
  }

  Future<void> loadAdminAgents() async {
    final store = AppStore.instance;
    if (!store.isOwner) return;
    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('app_config')
          .doc('main')
          .get();
      final data = snapshot.data() ?? {};
      if (data['agents'] is List) {
        await store.migrateLegacyAgents(data['agents'] as List);
      }
      await store.loadPrivateAgents();
    } catch (e) {
      debugPrint('Admin Agent migration/load: $e');
      if (mounted) {
        showMessage(
          context,
          'Agent Data ဖတ်/ပြောင်းမရပါ။ Firestore Rules ကို အရင် Deploy လုပ်ထားကြောင်း စစ်ဆေးပါ။',
        );
      }
    }
  }

  Future<void> deleteAnnouncement() async {
    if (!AppStore.instance.isOwner) return;
    setState(() => saving = true);
    try {
      await FirebaseFirestore.instance.collection('app_config').doc('main').set(
        {'announcements': <Map<String, dynamic>>[]},
        SetOptions(merge: true),
      );
      if (mounted) showMessage(context, 'Announcement ဖျက်ပြီးပါပြီ။');
    } catch (e) {
      if (mounted) showMessage(context, 'ဖျက်မရပါ: $e');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  void loadAnnouncementForEdit() {
    final list = AppStore.instance.announcements;
    if (list.isEmpty) return;
    final item = list.first;
    titleController.text = item['title']?.toString() ?? '';
    messageController.text = item['message']?.toString() ?? '';
    imageUrlController.text = item['imageUrl']?.toString() ?? '';
  }

  // Announcement အသစ်သိမ်းတိုင်း အဟောင်းကို အစားထိုးမည်။
  Future<void> saveAnnouncement() async {
    final title = titleController.text.trim();
    final message = messageController.text.trim();
    final imageUrl = imageUrlController.text.trim();

    if (title.isEmpty || message.isEmpty) {
      showMessage(context, 'ခေါင်းစဉ်နဲ့ စာသား ဖြည့်ပါ။');
      return;
    }

    setState(() => saving = true);

    try {
      final ref = FirebaseFirestore.instance
          .collection('app_config')
          .doc('main');

      final announcement = {
        'title': title,
        'message': message,
        if (imageUrl.isNotEmpty) 'imageUrl': imageUrl,
        'createdAt': DateTime.now().toIso8601String(),
      };

      await ref.set(
        {
          'announcements': [announcement],
        },
        SetOptions(merge: true),
      );

      titleController.clear();
      messageController.clear();
      imageUrlController.clear();

      if (mounted) {
        showMessage(
          context,
          'Announcement အသစ် အစားထိုးသိမ်းပြီးပါပြီ။',
        );
      }
    } catch (e) {
      if (mounted) {
        showMessage(context, 'သိမ်းမရပါ: $e');
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  void dispose() {
    titleController.dispose();
    messageController.dispose();
    imageUrlController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Owner Dashboard'),
      actions: [
        IconButton(
          icon: const Icon(Icons.logout),
          onPressed: () async {
            await FirebaseAuth.instance.signOut();
            if (context.mounted) {
              Navigator.of(context).popUntil((route) => route.isFirst);
            }
          },
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Announcement Management',
          style: TextStyle(
            color: green,
            fontWeight: FontWeight.bold,
            fontSize: 18,
          ),
        ),
        const SizedBox(height: 15),
        TextField(
          controller: titleController,
          decoration: const InputDecoration(
            labelText: 'Announcement Title',
            filled: true,
            fillColor: panel,
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: messageController,
          maxLines: 4,
          decoration: const InputDecoration(
            labelText: 'Announcement Message',
            filled: true,
            fillColor: panel,
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: imageUrlController,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            labelText: 'Announcement Image URL (Optional)',
            hintText: 'https://...',
            filled: true,
            fillColor: panel,
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: saving ? null : loadAnnouncementForEdit,
                icon: const Icon(Icons.edit),
                label: const Text('LOAD CURRENT'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: saving ? null : deleteAnnouncement,
                icon: const Icon(Icons.delete_outline),
                label: const Text('DELETE'),
                style: OutlinedButton.styleFrom(foregroundColor: Colors.redAccent),
              ),
            ),
          ],
        ),
        const SizedBox(height: 25),
        const Divider(color: Colors.white24),
        const Text(
          'Owner Management',
          style: TextStyle(
            color: green,
            fontSize: 17,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 10),
        _adminTile(
          'Competition Management',
          Icons.emoji_events,
          () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const CompetitionManagementPage(),
              ),
            );
          },
        ),
        _adminTile(
          'Agent Management',
          Icons.support_agent,
          () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const AgentManagementPage(),
              ),
            );
          },
        ),
        _adminTile(
          'User Management',
          Icons.people_outline,
          () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const UserManagementPage(),
              ),
            );
          },
        ),
        _adminTile(
          '3D Draw Management',
          Icons.confirmation_number,
          () => Navigator.push(context, MaterialPageRoute(
            builder: (_) => const ThreeDDrawManagementPage(),
          )),
        ),
        _adminTile(
          'Activity History',
          Icons.history,
          () => Navigator.push(context, MaterialPageRoute(
            builder: (_) => const PointsHistoryPage(),
          )),
        ),
        _adminTile(
          'Demo Points Management',
          Icons.account_balance_wallet,
          () => Navigator.push(context, MaterialPageRoute(
            builder: (_) => const PointsManagementPage(),
          )),
        ),
      ],
    ),
  );

  Widget _adminTile(String title, IconData icon, VoidCallback tap) =>
      Card(
        color: panel,
        child: ListTile(
          leading: Icon(icon, color: green),
          title: Text(title, style: const TextStyle(color: pale)),
          trailing: const Icon(Icons.chevron_right, color: green),
          onTap: tap,
        ),
      );
}

// 3D DEMO — Firestore-backed demo stakes and Owner-published results.
class ThreeDDemoPage extends StatefulWidget {
  const ThreeDDemoPage({super.key});
  @override
  State<ThreeDDemoPage> createState() => _ThreeDDemoPageState();
}

class _ThreeDDemoPageState extends State<ThreeDDemoPage> {
  final numberController = TextEditingController();
  final amountController = TextEditingController();
  List<Map<String, dynamic>> bets = [];
  bool loading = true;
  bool saving = false;
  bool settling = false;
  bool checkingPendingDraws = false;
  bool viewingAllBets = false;
  bool viewingAgentBets = false;

  CollectionReference<Map<String, dynamic>> get betsRef =>
      FirebaseFirestore.instance.collection('threeDBets');

  @override
  void initState() {
    super.initState();
    loadBets();
  }

  Future<void> loadBets() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      if (mounted) setState(() => loading = false);
      return;
    }
    try {
      Query<Map<String, dynamic>> query = betsRef;
      viewingAllBets = AppStore.instance.isOwner;
      viewingAgentBets = false;
      if (viewingAllBets) {
        // Owner can review every 3D bet record.
      } else {
        // Read the account role as well as AppStore state because the Agent
        // list may still be loading when this page first opens.
        final accountSnapshot = await FirebaseFirestore.instance
            .collection('pointsAccounts').doc(user.uid).get();
        final isAgentAccount = AppStore.instance.currentAgent != null ||
            accountSnapshot.data()?['role'] == 'agent';
        if (isAgentAccount) {
          viewingAgentBets = true;
          query = query.where('agentIdAtPlacement', isEqualTo: user.uid);
        } else {
          query = query.where('userId', isEqualTo: user.uid);
        }
      }
      final snapshot = await query.get();
      bets = snapshot.docs.map((doc) => {
        ...doc.data(),
        'id': doc.id,
        'settled': doc.data()['settled'] == true,
      }).toList();
      bets.sort((a, b) {
        final left = a['createdAt'];
        final right = b['createdAt'];
        if (left is Timestamp && right is Timestamp) {
          return right.compareTo(left);
        }
        return 0;
      });
    } catch (e) {
      debugPrint('3D bets load: $e');
      if (mounted) showMessage(context, '3D မှတ်တမ်း ဖတ်မရပါ။ Firestore Rules / Index စစ်ဆေးပါ။');
    } finally {
      if (mounted) setState(() => loading = false);
    }
    await settlePublishedPendingDraws();
  }

  // Recheck archived draws when a user returns after being offline.
  Future<void> settlePublishedPendingDraws() async {
    if (checkingPendingDraws || settling || !mounted) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    // Only the signed-in account's own bets may be settled from this screen.
    final pendingDrawIds = bets
        .where((bet) => bet['userId']?.toString() == user.uid &&
            bet['settled'] != true)
        .map((bet) => bet['drawId']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toSet();
    if (pendingDrawIds.isEmpty) return;

    checkingPendingDraws = true;
    try {
      for (final drawId in pendingDrawIds) {
        final snapshot = await FirebaseFirestore.instance
            .collection('threeDDraws').doc(drawId).get();
        final archivedDraw = snapshot.data();
        if (archivedDraw == null) continue;
        final winner = archivedDraw['winningNumber']?.toString() ?? '';
        if (archivedDraw['isOpen'] == false &&
            RegExp(r'^\d{3}$').hasMatch(winner)) {
          await settle({...archivedDraw, 'id': drawId});
        }
      }
    } catch (e) {
      debugPrint('3D pending draw settlement check: $e');
    } finally {
      checkingPendingDraws = false;
    }
  }

  Future<void> placeBet(Map<String, dynamic> draw) async {
    if (saving) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || AppStore.instance.isOwner) {
      showMessage(context, 'User သို့မဟုတ် Agent အကောင့်ဖြင့် Login ဝင်ပါ။');
      return;
    }
    final number = numberController.text.trim();
    final amount = int.tryParse(amountController.text.trim());
    if (!RegExp(r'^\d{3}$').hasMatch(number)) {
      showMessage(context, 'နံပါတ်ကို 000 မှ 999 အတွင်း သုံးလုံးတိတိ ထည့်ပါ။');
      return;
    }
    if (amount == null || amount < 1 || amount > 5000) {
      showMessage(context, 'တစ်နံပါတ်လျှင် အများဆုံး 5,000 Demo Points အထိသာ ထိုးနိုင်ပါတယ်။');
      return;
    }
    final drawId = draw['id']?.toString() ?? '';
    if (drawId.isEmpty || draw['isOpen'] != true ||
        (draw['winningNumber']?.toString() ?? '').isNotEmpty) {
      showMessage(context, 'လက်ရှိ 3D ထိုးကြေး လက်ခံနေခြင်း မရှိပါ။');
      return;
    }

    setState(() => saving = true);
    final db = FirebaseFirestore.instance;
    final accountRef = db.collection('pointsAccounts').doc(user.uid);
    final drawRef = db.collection('threeDDraws').doc(drawId);
    final profileRef = db.collection('userProfiles').doc(user.uid);
    try {
      final profileSnapshot = await profileRef.get();
      final profile = profileSnapshot.data() ?? {};
      if (AppStore.instance.currentAgent != null) {
        final agentSnapshot = await db.collection('agents').doc(user.uid).get();
        final agentData = agentSnapshot.data();
        if (!agentSnapshot.exists || agentData == null || agentData['active'] != true || agentData['bettingEnabled'] == false) {
          throw StateError('Owner က Agent Betting ခွင့်ကို ပိတ်ထားပါသည်။');
        }
      } else {
        if (!profileSnapshot.exists || profile['role'] != 'user' || profile['isActive'] == false || profile['bettingEnabled'] == false) {
          throw StateError('သင့် Agent က Betting ခွင့်ကို ပိတ်ထားပါသည်။');
        }
      }
      final assignedAgentId = profile['agentId']?.toString() ?? '';
      if (assignedAgentId.isNotEmpty) {
        final agentCode = profile['agentCode']?.toString() ?? '';
        final linkedAgentSnapshot = agentCode.isEmpty
            ? null
            : await db.collection('agentCodes').doc(agentCode).get();
        final linkedAgent = linkedAgentSnapshot?.data();
        if (linkedAgentSnapshot == null || !linkedAgentSnapshot.exists ||
            linkedAgent == null || linkedAgent['uid'] != assignedAgentId ||
            linkedAgent['active'] != true || linkedAgent['bettingEnabled'] == false) {
          throw StateError('သင့် Agent က Betting ခွင့်ကို ပိတ်ထားပါသည်။');
        }
      }
      final agentIdAtPlacement = assignedAgentId.isNotEmpty
          ? assignedAgentId
          : (AppStore.instance.currentAgent != null ? user.uid : '');
      final agentNameAtPlacement = assignedAgentId.isNotEmpty
          ? (profile['agentName']?.toString() ?? '')
          : (AppStore.instance.currentAgent?['name']?.toString() ?? '');
      final counterId = user.uid + '_' + drawId + '_' + number;
      final counterRef = db.collection('threeDUserCounters').doc(counterId);
      final betRef = betsRef.doc();
      final txRef = db.collection('pointsTransactions').doc();

      await db.runTransaction((transaction) async {
        final accountSnapshot = await transaction.get(accountRef);
        final counterSnapshot = await transaction.get(counterRef);
        final drawSnapshot = await transaction.get(drawRef);
        if (!accountSnapshot.exists) {
          throw StateError('Demo Points Account မရှိသေးပါ။ Agent ထံမှ Points လက်ခံပါ။');
        }
        final account = accountSnapshot.data()!;
        final liveDraw = drawSnapshot.data() ?? <String, dynamic>{};
        if (liveDraw['id']?.toString() != drawId ||
            liveDraw['isOpen'] != true ||
            (liveDraw['winningNumber']?.toString() ?? '').isNotEmpty) {
          throw StateError('Draw ပိတ်သွားပါပြီ။ ပြန်စစ်ဆေးပါ။');
        }
        final before = (account['balance'] as num?)?.toDouble() ?? 0;
        if (before < amount) throw StateError('Demo Points မလုံလောက်ပါ။');
        final previousStake = counterSnapshot.exists
            ? ((counterSnapshot.data()?['totalStake'] as num?)?.toInt() ?? 0)
            : 0;
        if (previousStake + amount > 5000) {
          throw StateError('ရွေးထားသောနံပါတ်အတွက် တစ်ဦးလျှင် စုစုပေါင်း 5,000 ထက် မကျော်ရပါ။');
        }
        final after = before - amount;
        transaction.update(accountRef, {
          'balance': after,
          'updatedAt': FieldValue.serverTimestamp(),
          'lastTransactionId': txRef.id,
        });
        transaction.set(counterRef, {
          'uid': user.uid,
          'userId': user.uid,
          'drawId': drawId,
          'number': number,
          'totalStake': previousStake + amount,
          'lastBetId': betRef.id,
          'updatedAt': FieldValue.serverTimestamp(),
        });
        transaction.set(betRef, {
          'userId': user.uid,
          'userName': profile['displayName']?.toString()
              ?? profile['name']?.toString()
              ?? AppStore.instance.currentAgent?['name']?.toString()
              ?? '',
          'agentIdAtPlacement': agentIdAtPlacement,
          'agentNameAtPlacement': agentNameAtPlacement,
          'drawId': drawId,
          'drawDate': liveDraw['drawDate']?.toString() ?? '',
          'number': number,
          'amount': amount,
          'settled': false,
          'won': false,
          'payout': 0,
          'counterId': counterId,
          'pointsTransactionId': txRef.id,
          'createdAt': FieldValue.serverTimestamp(),
        });
        transaction.set(txRef, {
          'type': '3dBet',
          'actorUid': user.uid,
          'senderUid': user.uid,
          'receiverUid': '',
          'senderName': profile['displayName']?.toString()
              ?? AppStore.instance.currentAgent?['name']?.toString()
              ?? 'Account',
          'receiverName': '',
          'userId': user.uid,
          'agentId': agentIdAtPlacement,
          'amount': amount,
          'senderBefore': before,
          'senderAfter': after,
          'receiverBefore': 0,
          'receiverAfter': 0,
          'balanceBefore': before,
          'balanceAfter': after,
          'drawId': drawId,
          'threeDBetId': betRef.id,
          'counterId': counterId,
          'number': number,
          'createdAt': FieldValue.serverTimestamp(),
        });
      });
      numberController.clear();
      amountController.clear();
      try {
        await AppStore.instance.loadPointsAccount();
      } catch (refreshError) {
        debugPrint('3D bet balance refresh: $refreshError');
      }
      await loadBets();
      if (mounted) showMessage(context, '3D Demo ထိုးကြေး လက်ခံပြီးပါပြီ။');
    } catch (e) {
      debugPrint('3D bet transaction: $e');
      if (mounted) showMessage(context, e is StateError
          ? e.message.toString()
          : 'ထိုးကြေးသိမ်းမရပါ။ Internet / Firestore Rules စစ်ဆေးပါ။');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> settle(Map<String, dynamic> draw) async {
    final user = FirebaseAuth.instance.currentUser;
    final drawId = draw['id']?.toString() ?? '';
    final winner = draw['winningNumber']?.toString() ?? '';
    if (user == null || drawId.isEmpty ||
        !RegExp(r'^\d{3}$').hasMatch(winner) || settling) return;

    settling = true;
    var totalPayout = 0;
    try {
      final userBets = await betsRef
          .where('userId', isEqualTo: user.uid)
          .get();
      final pending = userBets.docs.where((doc) =>
          doc.data()['drawId']?.toString() == drawId &&
          doc.data()['settled'] != true);
      for (final betDoc in pending) {
        final db = FirebaseFirestore.instance;
        final betRef = betDoc.reference;
        final accountRef = db.collection('pointsAccounts').doc(user.uid);
        final drawRef = db.collection('threeDDraws').doc(drawId);
        final txRef = db.collection('pointsTransactions').doc();
        var credited = 0;
        await db.runTransaction((transaction) async {
          final betSnapshot = await transaction.get(betRef);
          final accountSnapshot = await transaction.get(accountRef);
          final drawSnapshot = await transaction.get(drawRef);
          if (!betSnapshot.exists || !accountSnapshot.exists) return;
          final bet = betSnapshot.data()!;
          if (bet['settled'] == true) return;
          final liveDraw = drawSnapshot.data() ?? <String, dynamic>{};
          if (liveDraw['id']?.toString() != drawId ||
              liveDraw['isOpen'] == true ||
              liveDraw['winningNumber']?.toString() != winner) {
            throw StateError('Owner ထုတ်ပြန်ထားသော Draw Result နှင့် မကိုက်ညီပါ။');
          }
          final stake = (bet['amount'] as num?)?.toInt() ?? 0;
          final won = bet['number']?.toString() == winner;
          final payout = won ? stake * 550 : 0;
          final account = accountSnapshot.data()!;
          final before = (account['balance'] as num?)?.toDouble() ?? 0;
          final after = before + payout;
          transaction.update(betRef, {
            'settled': true,
            'won': won,
            'winningNumber': winner,
            'payout': payout,
            'settledAt': FieldValue.serverTimestamp(),
            if (payout > 0) 'settlementTransactionId': txRef.id,
          });
          if (payout > 0) {
            transaction.update(accountRef, {
              'balance': after,
              'updatedAt': FieldValue.serverTimestamp(),
              'lastTransactionId': txRef.id,
            });
            transaction.set(txRef, {
              'type': '3dPayout',
              'actorUid': user.uid,
              'senderUid': '',
              'receiverUid': user.uid,
              'senderName': '3D Demo',
              'receiverName': 'Account',
              'userName': bet['userName']?.toString() ?? '',
              'userId': user.uid,
              'agentId': bet['agentIdAtPlacement']?.toString() ?? '',
              'amount': payout,
              'senderBefore': 0,
              'senderAfter': 0,
              'receiverBefore': before,
              'receiverAfter': after,
              'balanceBefore': before,
              'balanceAfter': after,
              'drawId': drawId,
              'threeDBetId': betRef.id,
              'number': bet['number']?.toString() ?? '',
              'createdAt': FieldValue.serverTimestamp(),
            });
          }
          credited = payout;
        });
        totalPayout += credited;
      }
      try {
        await AppStore.instance.loadPointsAccount();
      } catch (refreshError) {
        debugPrint('3D payout balance refresh: $refreshError');
      }
      await loadBets();
      if (mounted && totalPayout > 0) {
        showMessage(context, 'အနိုင်ရ Demo Points ' + totalPayout.toString() + ' ပြန်ပေးပြီးပါပြီ။');
      }
    } catch (e) {
      debugPrint('3D settlement: $e');
      if (mounted) showMessage(context, '3D ဆုကြေးရှင်းတမ်း မပြီးသေးပါ။ နောက်တစ်ကြိမ် ပြန်စမ်းပါ။');
    } finally {
      settling = false;
    }
  }

  @override
  void dispose() {
    numberController.dispose();
    amountController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return const Scaffold(body: Center(child: Text('အရင် Login ဝင်ပါ။')));
    }
    return Scaffold(
      appBar: AppBar(title: const Text('3D DEMO')),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance.collection('app_config').doc('main').snapshots(),
        builder: (context, snapshot) {
          final config = snapshot.data?.data() ?? {};
          final draw = config['threeDDraw'] is Map
            ? Map<String, dynamic>.from(config['threeDDraw'] as Map)
            : <String, dynamic>{};
          if (draw.isNotEmpty &&
              (draw['winningNumber']?.toString() ?? '').isNotEmpty &&
              !settling &&
              bets.any((bet) =>
                bet['userId']?.toString() == user.uid &&
                bet['drawId']?.toString() == draw['id']?.toString() &&
                bet['settled'] != true)) {
            WidgetsBinding.instance.addPostFrameCallback((_) => settle(draw));
          }
          final isOpen = draw['isOpen'] == true &&
            (draw['winningNumber']?.toString() ?? '').isEmpty;
          final drawId = draw['id']?.toString() ?? '';
          final chosen = numberController.text.trim();
          final used = bets.where((b) =>
            b['userId']?.toString() == user.uid &&
            b['drawId']?.toString() == drawId &&
            b['number']?.toString() == chosen
          ).fold<int>(0, (sum, b) => sum + ((b['amount'] as num?)?.toInt() ?? 0));
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                color: panel,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('လက်ကျန် Demo Points', style: TextStyle(color: pale)),
                      const SizedBox(height: 5),
                      AnimatedBuilder(
                        animation: AppStore.instance,
                        builder: (context, _) => Text(
                          AppStore.instance.balance.toStringAsFixed(0),
                          style: const TextStyle(color: green, fontSize: 26, fontWeight: FontWeight.bold),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text('Draw ရက်စွဲ: ' + (draw['drawDate']?.toString() ?? 'မရှိသေးပါ'),
                        style: const TextStyle(color: pale)),
                      Text(isOpen ? 'ထိုးကြေး လက်ခံနေသည်' :
                        (draw.isEmpty ? 'Draw မရှိသေးပါ' : 'ထိုးကြေး ပိတ်ထားသည်'),
                        style: TextStyle(color: isOpen ? green : Colors.orangeAccent)),
                    ],
                  ),
                ),
              ),
              if (isOpen && !AppStore.instance.isOwner) ...[
                TextField(controller: numberController, keyboardType: TextInputType.number,
                  maxLength: 3, onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(labelText: 'နံပါတ် (000–999)', counterText: '')),
                TextField(controller: amountController, keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'ထိုးမည့် Demo Points (အများဆုံး 5,000)')),
                const SizedBox(height: 6),
                Text('ရွေးထားသောနံပါတ် ထိုးပြီး: ' + used.toString() + ' / 5,000',
                  style: const TextStyle(color: pale)),
                const SizedBox(height: 10),
                SizedBox(width: double.infinity, child: ElevatedButton(
                  onPressed: saving ? null : () => placeBet(draw),
                  child: Text(saving ? 'သိမ်းဆည်းနေသည်...' : 'ထိုးမည်'),
                )),
              ] else if (isOpen && AppStore.instance.isOwner) ...[
                const Card(
                  color: panel,
                  child: Padding(
                    padding: EdgeInsets.all(14),
                    child: Text(
                      'Owner App မှ ပွဲစဉ်နှင့် 3D ရလဒ်များကို ကြည့်ရှုနိုင်သော်လည်း Betting လုပ်ခွင့်မရှိပါ။',
                      style: TextStyle(color: pale),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ] else if ((draw['winningNumber']?.toString() ?? '').isNotEmpty) ...[
                Card(color: panel, child: ListTile(
                  title: const Text('ထွက်ဂဏန်း', style: TextStyle(color: pale)),
                  trailing: Text(draw['winningNumber'].toString(),
                    style: const TextStyle(color: green, fontSize: 28, fontWeight: FontWeight.bold)),
                )),
                const Text('နံပါတ်မှန်လျှင် ထိုးကြေး × 550 ဆ ပြန်ပေးပါသည်။',
                  style: TextStyle(color: pale)),
              ],
              const SizedBox(height: 18),
              Text(
                viewingAllBets
                    ? 'အသုံးပြုသူအားလုံး၏ 3D မှတ်တမ်း'
                    : (viewingAgentBets
                        ? 'မိမိ Agent အောက်ရှိ User များ၏ 3D မှတ်တမ်း'
                        : 'ကျွန်ုပ်၏ 3D မှတ်တမ်း'),
                style: const TextStyle(color: green, fontSize: 17, fontWeight: FontWeight.bold),
              ),
              if (loading) const Center(child: CircularProgressIndicator())
              else if (bets.isEmpty) const Text('မှတ်တမ်း မရှိသေးပါ။', style: TextStyle(color: pale))
              else ...bets.take(30).map((bet) {
                final won = bet['won'] == true;
                return Card(color: panel, child: ListTile(
                  title: Text(bet['number'].toString() + ' • ' + bet['amount'].toString() + ' pts',
                    style: const TextStyle(color: pale, fontWeight: FontWeight.bold)),
                  subtitle: Text(
                    ((viewingAllBets || viewingAgentBets)
                        ? ((bet['userName']?.toString().isNotEmpty == true)
                            ? bet['userName'].toString()
                            : (bet['userId']?.toString() ?? 'User'))
                        : (bet['drawDate'] ?? '').toString()) +
                    ((viewingAllBets || viewingAgentBets)
                        ? ' • ' + (bet['drawDate'] ?? '').toString()
                        : '') +
                    ' • ' +
                    (bet['settled'] == true ? (won ? 'အနိုင်' : 'ရှုံး') : 'စောင့်ဆိုင်းဆဲ'),
                    style: const TextStyle(color: pale),
                  ),
                  trailing: Text(won ? '+' + (bet['payout'] ?? 0).toString() : '—',
                    style: TextStyle(color: won ? green : pale)),
                ));
              }),
              const SizedBox(height: 12),
              const Text('Demo Points သီးသန့်ဖြစ်ပြီး ထိုးကြေး၊ ဆုကြေးနှင့် မှတ်တမ်းများကို Firestore တွင် သိမ်းဆည်းထားပါသည်။',
                style: TextStyle(color: Colors.orangeAccent, fontSize: 12)),
            ],
          );
        },
      ),
    );
  }
}
class ThreeDDrawManagementPage extends StatefulWidget {
  const ThreeDDrawManagementPage({super.key});
  @override
  State<ThreeDDrawManagementPage> createState() => _ThreeDDrawManagementPageState();
}

class _ThreeDDrawManagementPageState extends State<ThreeDDrawManagementPage> {
  @override
  void initState() {
    super.initState();
    syncCurrentDrawArchive();
  }

  Future<void> syncCurrentDrawArchive() async {
    if (!AppStore.instance.isOwner) return;
    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('app_config').doc('main').get();
      final raw = snapshot.data()?['threeDDraw'];
      if (raw is! Map) return;
      final draw = Map<String, dynamic>.from(raw);
      final id = draw['id']?.toString() ?? '';
      if (id.isEmpty) return;
      final archiveRef = FirebaseFirestore.instance
          .collection('threeDDraws').doc(id);
      final archive = await archiveRef.get();
      if (!archive.exists) await archiveRef.set(draw);
    } catch (e) {
      debugPrint('3D draw archive migration: $e');
    }
  }

  final dateController = TextEditingController(
    text: DateTime.now().toIso8601String().substring(0, 10),
  );
  final winnerController = TextEditingController();
  bool saving = false;

  DocumentReference<Map<String, dynamic>> get drawRef =>
    FirebaseFirestore.instance.collection('app_config').doc('main');

  Future<void> updateDraw(Map<String, dynamic> current, Map<String, dynamic> changes) async {
    if (!AppStore.instance.isOwner) {
      showMessage(context, 'Owner သာ 3D Draw ကို စီမံနိုင်ပါသည်။');
      return;
    }
    setState(() => saving = true);
    try {
      final updated = Map<String, dynamic>.from(current)..addAll(changes);
      updated['updatedAt'] = DateTime.now().toIso8601String();
      final batch = FirebaseFirestore.instance.batch();
      batch.set(drawRef, {'threeDDraw': updated}, SetOptions(merge: true));
      final drawId = updated['id']?.toString() ?? '';
      if (drawId.isNotEmpty) {
        batch.set(
          FirebaseFirestore.instance.collection('threeDDraws').doc(drawId),
          updated,
          SetOptions(merge: true),
        );
      }
      await batch.commit();
      if (mounted) showMessage(context, '3D Draw ပြင်ဆင်ပြီးပါပြီ။');
    } catch (e) {
      if (mounted) showMessage(context, 'သိမ်းမရပါ: ' + e.toString());
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> createDraw() async {
    if (!AppStore.instance.isOwner) return;
    final date = dateController.text.trim();
    if (date.isEmpty) {
      showMessage(context, 'Draw ရက်စွဲ ထည့်ပါ။');
      return;
    }
    try {
      final snapshot = await drawRef.get();
      final previous = snapshot.data()?['threeDDraw'];
      if (previous is Map && (previous['winningNumber']?.toString() ?? '').isEmpty) {
        showMessage(context, 'လက်ရှိ Draw Result မထုတ်ရသေးပါ။ Result ထုတ်ပြီးမှ Draw အသစ်ဖွင့်ပါ။');
        return;
      }
    } catch (e) {
      showMessage(context, 'Draw စစ်ဆေးမရပါ: ' + e.toString());
      return;
    }
    winnerController.clear();
    await updateDraw({}, {
      'id': DateTime.now().microsecondsSinceEpoch.toString(),
      'drawDate': date,
      'winningNumber': '',
      'isOpen': true,
      'createdAt': DateTime.now().toIso8601String(),
    });
  }

  Future<void> publishResult(Map<String, dynamic> current) async {
    final winner = winnerController.text.trim();
    if (!RegExp(r'^\d{3}$').hasMatch(winner)) {
      showMessage(context, 'အနိုင်ရနံပါတ်ကို 000–999 အတွင်း သုံးလုံးတိတိ ထည့်ပါ။');
      return;
    }
    if (current['isOpen'] == true) {
      showMessage(context, 'အရင်ဆုံး ထိုးကြေးပိတ်ပြီးမှ Result ထုတ်ပါ။');
      return;
    }
    await updateDraw(current, {
      'winningNumber': winner,
      'isOpen': false,
      'resultConfirmedAt': DateTime.now().toIso8601String(),
    });
    winnerController.clear();
  }

  @override
  void dispose() {
    dateController.dispose();
    winnerController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!AppStore.instance.isOwner) {
      return const Scaffold(body: Center(child: Text('Owner သာ အသုံးပြုနိုင်ပါသည်။')));
    }
    return Scaffold(
      appBar: AppBar(title: const Text('3D DRAW MANAGEMENT')),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: drawRef.snapshots(),
        builder: (context, snapshot) {
          final config = snapshot.data?.data() ?? {};
          final draw = config['threeDDraw'] is Map
            ? Map<String, dynamic>.from(config['threeDDraw'] as Map)
            : <String, dynamic>{};
          final exists = draw.isNotEmpty;
          final isOpen = draw['isOpen'] == true;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text('Draw အသစ်ဖန်တီးရန်',
                style: TextStyle(color: green, fontSize: 17, fontWeight: FontWeight.bold)),
              TextField(controller: dateController,
                decoration: const InputDecoration(labelText: 'Draw Date (YYYY-MM-DD)')),
              const SizedBox(height: 10),
              SizedBox(width: double.infinity, child: ElevatedButton(
                onPressed: saving ? null : createDraw,
                child: const Text('DRAW အသစ်ဖွင့်မည်'),
              )),
              const Divider(color: Colors.white24),
              const Text('လက်ရှိ Draw',
                style: TextStyle(color: green, fontSize: 17, fontWeight: FontWeight.bold)),
              if (!exists)
                const Text('Draw မရှိသေးပါ။', style: TextStyle(color: pale))
              else ...[
                Card(color: panel, child: ListTile(
                  title: Text(draw['drawDate']?.toString() ?? '', style: const TextStyle(color: pale)),
                  subtitle: Text(isOpen ? 'ထိုးကြေးဖွင့်ထားသည်' : 'ထိုးကြေးပိတ်ထားသည်',
                    style: TextStyle(color: isOpen ? green : Colors.orangeAccent)),
                  trailing: Text((draw['winningNumber']?.toString() ?? '').isNotEmpty
                    ? draw['winningNumber'].toString() : '---',
                    style: const TextStyle(color: green, fontSize: 24, fontWeight: FontWeight.bold)),
                )),
                if (isOpen) SizedBox(width: double.infinity, child: OutlinedButton(
                  onPressed: saving ? null : () => updateDraw(draw, {'isOpen': false}),
                  child: const Text('ထိုးကြေးပိတ်မည်'),
                )),
                if (!isOpen && (draw['winningNumber']?.toString() ?? '').isEmpty) ...[
                  TextField(controller: winnerController, keyboardType: TextInputType.number,
                    maxLength: 3, decoration: const InputDecoration(labelText: 'အနိုင်ရနံပါတ် (000–999)', counterText: '')),
                  SizedBox(width: double.infinity, child: ElevatedButton(
                    onPressed: saving ? null : () => publishResult(draw),
                    child: const Text('RESULT ထုတ်ပြန်မည်'),
                  )),
                ],
              ],
              const SizedBox(height: 12),
              const Text('နံပါတ်မှန်လျှင် ထိုးကြေး × 550 ဆ ပြန်ပေးမည်။',
                style: TextStyle(color: pale)),
            ],
          );
        },
      ),
    );
  }
}

// AGENT MANAGEMENT
class AgentManagementPage extends StatefulWidget {
  const AgentManagementPage({super.key});

  @override
  State<AgentManagementPage> createState() =>
      _AgentManagementPageState();
}

class _AgentManagementPageState extends State<AgentManagementPage> {
  bool saving = false;

  Future<void> createAgent() async {
    if (!AppStore.instance.isOwner) {
      showMessage(context, 'Owner သာ Agent ဖန်တီးနိုင်ပါသည်။');
      return;
    }

    final name = TextEditingController();
    final phone = TextEditingController();
    final password = TextEditingController();
    final minLimit = TextEditingController(text: '0');
    final maxLimit = TextEditingController(text: '100000');

    final result = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: panel,
        title: const Text(
          'CREATE AGENT',
          style: TextStyle(color: green),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                decoration: const InputDecoration(
                  labelText: 'Agent Name',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Phone Number',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: password,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Password (အနည်းဆုံး ၆ လုံး)',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: minLimit,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Agent Minimum Limit',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: maxLimit,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Agent Maximum Limit',
                  filled: true,
                  fillColor: navy,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: green,
              foregroundColor: navy,
            ),
            onPressed: () => Navigator.pop(d, true),
            child: const Text('CREATE'),
          ),
        ],
      ),
    );

    if (result != true) {
      name.dispose();
      phone.dispose();
      password.dispose();
      minLimit.dispose();
      maxLimit.dispose();
      return;
    }

    final agentName = name.text.trim();
    final number = normalizePhone(phone.text);
    final pass = password.text;
    final minimum = double.tryParse(minLimit.text.trim()) ?? -1;
    final limit = double.tryParse(maxLimit.text.trim()) ?? 0;

    name.dispose();
    phone.dispose();
    password.dispose();
    minLimit.dispose();
    maxLimit.dispose();

    if (agentName.isEmpty) {
      showMessage(context, 'Agent Name ထည့်ပါ။');
      return;
    }
    if (number.length < 7 || number.length > 15) {
      showMessage(context, 'မှန်ကန်တဲ့ ဖုန်းနံပါတ် ထည့်ပါ။');
      return;
    }
    if (pass.length < 6) {
      showMessage(context, 'Password အနည်းဆုံး ၆ လုံး ထည့်ပါ။');
      return;
    }
    if (minimum < 0 || limit <= 0 || minimum > limit) {
      showMessage(context, 'Minimum / Maximum Limit တန်ဖိုး မှန်ကန်စွာ ထည့်ပါ။');
      return;
    }

    final email = phoneToEmail(number);
    FirebaseApp? secondaryApp;
    FirebaseAuth? secondaryAuth;
    UserCredential? credential;
    bool metadataSaved = false;
    bool createdAuthAccount = false;

    setState(() => saving = true);

    try {
      try {
        secondaryApp = Firebase.app('agentCreator');
      } catch (_) {
        secondaryApp = await Firebase.initializeApp(
          name: 'agentCreator',
          options: Firebase.app().options,
        );
      }

      secondaryAuth = FirebaseAuth.instanceFor(app: secondaryApp);

      // Reuse an existing Firebase Auth account when its phone number was
      // created by an earlier app version. This restores the missing Agent
      // profile without creating a second account or changing its password.
      try {
        credential = await secondaryAuth.createUserWithEmailAndPassword(
          email: email,
          password: pass,
        );
        createdAuthAccount = true;
      } on FirebaseAuthException catch (authError) {
        if (authError.code != 'email-already-in-use') rethrow;
        try {
          credential = await secondaryAuth.signInWithEmailAndPassword(
            email: email,
            password: pass,
          );
        } on FirebaseAuthException catch (signInError) {
          if (mounted) {
            final message = signInError.code == 'wrong-password' ||
                    signInError.code == 'invalid-credential'
                ? 'ဒီဖုန်းနံပါတ်အကောင့် ရှိပြီးသားပါ။ အရင် Agent Password အဟောင်းကို မှန်ကန်စွာ ထည့်ပါ။'
                : 'ရှိပြီးသားအကောင့်သို့ ဝင်မရပါ: ${signInError.message ?? signInError.code}';
            showMessage(context, message);
          }
          return;
        }
      }

      final agentUid = credential?.user?.uid;
      if (agentUid == null || agentUid.isEmpty) {
        throw StateError('Agent အကောင့် UID မရရှိပါ။');
      }

      final usedCodes = AppStore.instance.agents
          .map((a) => a['agentCode']?.toString())
          .whereType<String>()
          .toSet();
      final random = Random.secure();
      String agentCode;
      do {
        agentCode = (100000 + random.nextInt(900000)).toString();
      } while (usedCodes.contains(agentCode));

      final agent = <String, dynamic>{
        'uid': agentUid,
        'agentCode': agentCode,
        'name': agentName,
        'phone': number,
        'email': email,
        'minLimit': minimum,
        'maxLimit': limit,
        'active': true,
        'bettingEnabled': true,
        'createdAt': DateTime.now().toIso8601String(),
      };

      AppStore.instance.agents.removeWhere(
        (a) => a['uid']?.toString() == agentUid ||
            normalizePhone(a['phone']?.toString() ?? '') == number,
      );
      AppStore.instance.agents.add(agent);
      await AppStore.instance.saveAgents();
      metadataSaved = true;

      if (mounted) {
        showMessage(
          context,
          'Agent အကောင့်ကို ${createdAuthAccount ? 'ဖန်တီး' : 'ပြန်လည်ချိတ်ဆက်'}ပြီး စာရင်းသိမ်းပြီးပါပြီ။',
        );
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        showMessage(context, 'Agent ဖန်တီးမရပါ: ${e.message ?? e.code}');
      }
    } catch (e) {
      if (!metadataSaved && createdAuthAccount && credential?.user != null) {
        try {
          await credential!.user!.delete();
        } catch (_) {}
      }
      if (mounted) showMessage(context, 'Agent သိမ်းမရပါ: $e');
    } finally {
      try {
        await secondaryAuth?.signOut();
      } catch (_) {}
      try {
        await secondaryApp?.delete();
      } catch (_) {}
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> editAgent(Map<String, dynamic> agent) async {
    if (!AppStore.instance.isOwner) {
      showMessage(context, 'Owner သာ ပြင်ဆင်နိုင်ပါသည်။');
      return;
    }

    final min = TextEditingController(
      text: (agent['minLimit'] ?? 0).toString(),
    );
    final max = TextEditingController(
      text: (agent['maxLimit'] ?? 0).toString(),
    );
    bool active = agent['active'] != false;
    bool bettingEnabled = agent['bettingEnabled'] != false;

    final result = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setDialog) => AlertDialog(
          backgroundColor: panel,
          title: const Text(
            'EDIT AGENT SETTINGS',
            style: TextStyle(color: green),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                agent['name']?.toString() ?? '',
                style: const TextStyle(
                  color: pale,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: min,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Minimum Limit',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: max,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Maximum Limit (Owner Ceiling)',
                  filled: true,
                  fillColor: navy,
                ),
              ),
              SwitchListTile(value: bettingEnabled, activeColor: green, title: const Text('Agent Betting ခွင့်ပြု', style: TextStyle(color: pale)), subtitle: const Text('ပိတ်ပါက Agent ကိုယ်တိုင် Betting မလုပ်နိုင်ပါ', style: TextStyle(color: Colors.white54, fontSize: 11)), onChanged: (v) => setDialog(() => bettingEnabled = v)),
              SwitchListTile(
                value: active,
                activeColor: green,
                title: const Text(
                  'Active',
                  style: TextStyle(color: pale),
                ),
                onChanged: (v) => setDialog(() => active = v),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d, false),
              child: const Text('CANCEL'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: green,
                foregroundColor: navy,
              ),
              onPressed: () => Navigator.pop(d, true),
              child: const Text('SAVE'),
            ),
          ],
        ),
      ),
    );

    if (result == true) {
      final minValue = double.tryParse(min.text.trim());
      final maxValue = double.tryParse(max.text.trim());

      if (minValue == null ||
          maxValue == null ||
          minValue < 0 ||
          maxValue <= 0 ||
          minValue > maxValue) {
        showMessage(context, 'Limit တန်ဖိုးများ မှန်ကန်စွာ ထည့်ပါ။');
      } else {
        setState(() => saving = true);
        try {
          final index = AppStore.instance.agents.indexWhere(
            (a) => a['uid'] == agent['uid'],
          );

          if (index >= 0) {
            AppStore.instance.agents[index]['minLimit'] = minValue;
            AppStore.instance.agents[index]['maxLimit'] = maxValue;
            AppStore.instance.agents[index]['active'] = active;
            AppStore.instance.agents[index]['bettingEnabled'] = bettingEnabled;
            await AppStore.instance.saveAgents();
          }

          if (mounted) {
            showMessage(context, 'Agent Limit ပြင်ဆင်ပြီးပါပြီ။');
          }
        } catch (e) {
          if (mounted) showMessage(context, 'ပြင်ဆင်မရပါ: $e');
        } finally {
          if (mounted) setState(() => saving = false);
        }
      }
    }

    min.dispose();
    max.dispose();
  }

  Future<void> removeAgent(Map<String, dynamic> agent) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: panel,
        title: const Text('REMOVE AGENT?'),
        content: Text(
          '${agent['name']} ကို Agent စာရင်းမှ ဖယ်ရှားမှာ သေချာပါသလား?',
          style: const TextStyle(color: pale),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
            ),
            onPressed: () => Navigator.pop(d, true),
            child: const Text('REMOVE'),
          ),
        ],
      ),
    );

    if (yes != true) return;

    setState(() => saving = true);
    try {
      final uid = agent['uid']?.toString() ?? '';
      final code = agent['agentCode']?.toString() ?? '';
      final db = FirebaseFirestore.instance;
      final batch = db.batch();
      if (uid.isNotEmpty) batch.delete(db.collection('agents').doc(uid));
      if (code.isNotEmpty) batch.delete(db.collection('agentCodes').doc(code));
      AppStore.instance.agents.removeWhere((a) => a['uid'] == uid);
      batch.set(
        db.collection('app_config').doc('main'),
        {'agents': FieldValue.delete()},
        SetOptions(merge: true),
      );
      await batch.commit();
      AppStore.instance.notifyListeners();

      if (mounted) {
        showMessage(
          context,
          'Agent ကို စာရင်းမှ ဖယ်ရှားပြီးပါပြီ။',
        );
      }
    } catch (e) {
      if (mounted) showMessage(context, 'ဖယ်ရှားမရပါ: $e');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = AppStore.instance;

    if (!store.isOwner) {
      return Scaffold(
        appBar: AppBar(title: const Text('Agent Management')),
        body: const Center(
          child: Text(
            'Owner သာ Agent Management ကို အသုံးပြုနိုင်ပါသည်။',
            style: TextStyle(color: Colors.redAccent),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Agent Management'),
        actions: [
          IconButton(
            onPressed: saving ? null : createAgent,
            icon: const Icon(Icons.person_add, color: green),
            tooltip: 'Create Agent',
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: green,
        foregroundColor: navy,
        onPressed: saving ? null : createAgent,
        icon: const Icon(Icons.add),
        label: const Text('CREATE AGENT'),
      ),
      body: AnimatedBuilder(
        animation: store,
        builder: (context, _) {
          if (store.agents.isEmpty) {
            return const Center(
              child: Text(
                'Agent မရှိသေးပါ။ + ကိုနှိပ်ပြီး Agent အသစ်ဖန်တီးပါ။',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white60),
              ),
            );
          }

          return ListView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 90),
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: panel,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'Total Agents: ${store.agents.length}',
                  style: const TextStyle(
                    color: green,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              ...store.agents.map((agent) {
                final active = agent['active'] != false;
                return Card(
                  color: panel,
                  margin: const EdgeInsets.only(bottom: 10),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const CircleAvatar(
                              backgroundColor: navy,
                              child: Icon(
                                Icons.support_agent,
                                color: green,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    agent['name']?.toString() ?? '',
                                    style: const TextStyle(
                                      color: pale,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16,
                                    ),
                                  ),
                                  Text(
                                    agent['phone']?.toString() ?? '',
                                    style: const TextStyle(
                                      color: Colors.white60,
                                      fontSize: 12,
                                    ),
                                  ),
                                  Text(
                                    agent['bettingEnabled'] == false ? 'BETTING DISABLED' : 'BETTING ENABLED',
                                    style: TextStyle(
                                      color: agent['bettingEnabled'] == false ? Colors.redAccent : Colors.lightGreenAccent,
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  if ((agent['agentCode']?.toString() ?? '').isNotEmpty)
                                    SelectableText(
                                      'Agent Code: ${agent['agentCode']}',
                                      style: const TextStyle(
                                        color: green,
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: active
                                    ? green.withOpacity(.15)
                                    : Colors.red.withOpacity(.15),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                active ? 'ACTIVE' : 'INACTIVE',
                                style: TextStyle(
                                  color: active
                                      ? green
                                      : Colors.redAccent,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const Divider(color: Colors.white24),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Minimum Limit',
                              style: TextStyle(color: Colors.white60),
                            ),
                            Text(
                              '${agent['minLimit'] ?? 0}',
                              style: const TextStyle(color: pale),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Owner Maximum Limit',
                              style: TextStyle(color: Colors.white60),
                            ),
                            Text(
                              '${agent['maxLimit'] ?? 0}',
                              style: const TextStyle(
                                color: green,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: saving
                                    ? null
                                    : () => editAgent(agent),
                                icon: const Icon(Icons.edit, size: 17),
                                label: const Text('EDIT SETTINGS'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: green,
                                  side: const BorderSide(color: green),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            IconButton(
                              onPressed: saving
                                  ? null
                                  : () => removeAgent(agent),
                              icon: const Icon(
                                Icons.delete_outline,
                                color: Colors.redAccent,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }),
              const SizedBox(height: 12),
              const Text(
                'မှတ်ချက် - Agent ကို ဖယ်ရှားခြင်းသည် Agent စာရင်းထဲမှ Metadata ကိုသာ ဖယ်ရှားခြင်းဖြစ်ပြီး Firebase Authentication အကောင့်ကို မဖျက်ပါ။ Active/Inactive သည် လက်ရှိတွင် စာရင်းအခြေအနေကိုသာ ပြသပါသည်။',
                style: TextStyle(
                  color: Colors.orangeAccent,
                  fontSize: 11,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// COMPETITION MANAGEMENT
class CompetitionManagementPage extends StatefulWidget {
  const CompetitionManagementPage({super.key});

  @override
  State<CompetitionManagementPage> createState() =>
      _CompetitionManagementPageState();
}

class _CompetitionManagementPageState
    extends State<CompetitionManagementPage> {
  bool saving = false;

  Future<void> editCompetition({Map<String, dynamic>? old}) async {
    final name = TextEditingController(
      text: old?['name']?.toString() ?? '',
    );
    final country = TextEditingController(
      text: old?['country']?.toString() ?? '',
    );
    final category = TextEditingController(
      text: old?['category']?.toString() ?? 'League',
    );
    final rank = TextEditingController(
      text: old?['rank']?.toString() ?? '99',
    );

    bool topFive = old?['topFive'] == true;
    bool active = old?['active'] != false;

    final result = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setDialog) => AlertDialog(
          backgroundColor: panel,
          title: Text(
            old == null ? 'ADD COMPETITION' : 'EDIT COMPETITION',
            style: const TextStyle(color: green),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: name,
                  decoration: const InputDecoration(
                    labelText: 'League / Competition Name',
                    filled: true,
                    fillColor: navy,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: country,
                  decoration: const InputDecoration(
                    labelText: 'Country / Region',
                    filled: true,
                    fillColor: navy,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: category,
                  decoration: const InputDecoration(
                    labelText: 'Category (League / Cup / International)',
                    filled: true,
                    fillColor: navy,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: rank,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'League Rank (1 = highest)',
                    filled: true,
                    fillColor: navy,
                  ),
                ),
                CheckboxListTile(
                  value: topFive,
                  activeColor: green,
                  title: const Text(
                    'Top 5 League',
                    style: TextStyle(color: pale),
                  ),
                  onChanged: (v) => setDialog(
                    () => topFive = v ?? false,
                  ),
                ),
                CheckboxListTile(
                  value: active,
                  activeColor: green,
                  title: const Text(
                    'Active / Show in App',
                    style: TextStyle(color: pale),
                  ),
                  onChanged: (v) => setDialog(
                    () => active = v ?? true,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d, false),
              child: const Text('CANCEL'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: green,
                foregroundColor: navy,
              ),
              onPressed: () => Navigator.pop(d, true),
              child: const Text('SAVE'),
            ),
          ],
        ),
      ),
    );

    if (result != true) {
      name.dispose();
      country.dispose();
      category.dispose();
      rank.dispose();
      return;
    }

    if (name.text.trim().isEmpty) {
      showMessage(context, 'Competition Name ထည့်ပါ။');
      name.dispose();
      country.dispose();
      category.dispose();
      rank.dispose();
      return;
    }

    final store = AppStore.instance;
    final item = <String, dynamic>{
      'id': old?['id'] ?? DateTime.now().microsecondsSinceEpoch.toString(),
      'name': name.text.trim(),
      'country': country.text.trim(),
      'category': category.text.trim().isEmpty
          ? 'League'
          : category.text.trim(),
      'rank': int.tryParse(rank.text.trim()) ?? 99,
      'topFive': topFive,
      'active': active,
    };

    name.dispose();
    country.dispose();
    category.dispose();
    rank.dispose();

    setState(() => saving = true);
    try {
      if (old == null) {
        store.competitions.add(item);
      } else {
        final index = store.competitions.indexWhere(
          (e) => e['id'] == old['id'],
        );
        if (index >= 0) store.competitions[index] = item;
      }

      await store.saveCompetitions();
      if (mounted) showMessage(context, 'Competition သိမ်းပြီးပါပြီ။');
    } catch (e) {
      if (mounted) showMessage(context, 'သိမ်းမရပါ: $e');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> deleteCompetition(Map<String, dynamic> item) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: panel,
        title: const Text('DELETE COMPETITION?'),
        content: Text(
          '${item['name']} ကို ဖျက်မှာ သေချာပါသလား?',
          style: const TextStyle(color: pale),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(d, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
            ),
            child: const Text('DELETE'),
          ),
        ],
      ),
    );

    if (yes != true) return;

    final store = AppStore.instance;
    setState(() => saving = true);
    try {
      store.competitions.removeWhere((e) => e['id'] == item['id']);
      await store.saveCompetitions();
      if (mounted) showMessage(context, 'ဖျက်ပြီးပါပြီ။');
    } catch (e) {
      if (mounted) showMessage(context, 'ဖျက်မရပါ: $e');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = AppStore.instance;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Competition Management'),
        actions: [
          IconButton(
            onPressed: saving ? null : () => editCompetition(),
            icon: const Icon(Icons.add_circle, color: green),
            tooltip: 'Add Competition',
          ),
        ],
      ),
      body: AnimatedBuilder(
        animation: store,
        builder: (context, _) {
          final list = [...store.competitions];
          list.sort((a, b) {
            final ar = (a['rank'] as num?)?.toInt() ?? 999;
            final br = (b['rank'] as num?)?.toInt() ?? 999;
            return ar.compareTo(br);
          });

          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              const Text(
                'League / Cup / International ပြိုင်ပွဲများကို စီမံပါ။',
                style: TextStyle(color: Colors.white60),
              ),
              const SizedBox(height: 12),
              if (list.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(25),
                  child: Text(
                    'Competition မရှိသေးပါ။ + ကိုနှိပ်ပြီး ထည့်ပါ။',
                    textAlign: TextAlign.center,
                  ),
                ),
              ...list.map((item) => Card(
                color: panel,
                child: ListTile(
                  title: Text(
                    item['name']?.toString() ?? '',
                    style: const TextStyle(
                      color: pale,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  subtitle: Text(
                    '${item['country'] ?? ''} • '
                    '${item['category'] ?? 'League'} • '
                    'Rank ${item['rank'] ?? 99}\n'
                    '${item['active'] == false ? 'Hidden' : 'Active'}'
                    '${item['topFive'] == true ? ' • Top 5' : ''}',
                    style: const TextStyle(
                      color: Colors.white60,
                      fontSize: 11,
                    ),
                  ),
                  isThreeLine: true,
                  trailing: PopupMenuButton<String>(
                    onSelected: (v) {
                      if (v == 'edit') {
                        editCompetition(old: item);
                      } else if (v == 'delete') {
                        deleteCompetition(item);
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'edit',
                        child: Text('Edit'),
                      ),
                      PopupMenuItem(
                        value: 'delete',
                        child: Text('Delete'),
                      ),
                    ],
                  ),
                ),
              )),
              const SizedBox(height: 12),
              const Text(
                'မှတ်ချက် - ဒီစာရင်းက Competition အမည်နှင့် စီစဉ်ပုံအတွက်ဖြစ်ပြီး ပွဲစဉ်အသစ်များကို API သို့မဟုတ် Top Match Management မှ နောက်အဆင့်တွင် ချိတ်ဆက်ပါမည်။',
                style: TextStyle(
                  color: Colors.orangeAccent,
                  fontSize: 11,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
