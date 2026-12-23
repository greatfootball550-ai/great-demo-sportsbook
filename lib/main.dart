import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

const navy = Color(0xFF07152F);
const panel = Color(0xFF10264D);
const green = Color(0xFF08C66A);
const pale = Color(0xFFEAF0FA);
const adminUid = 'hdUBFrU7loZ6Xm9tqven5xq11WD2';
const phoneDomain = '@greatsportsbook.app';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Firebase.initializeApp();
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

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    balance = p.getDouble('balance') ?? 1000;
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
    await p.setDouble('balance', balance);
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
        'minLimit': agent['minLimit'] ?? 0,
        'maxLimit': agent['maxLimit'] ?? 0,
        'active': agent['active'] != false,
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

    try {
      QuerySnapshot<Map<String, dynamic>>? result;
      if (isOwner) {
        final configSnapshot =
            await db.collection('app_config').doc('main').get();
        final legacyAgents = configSnapshot.data()?['agents'];
        if (legacyAgents is List && legacyAgents.isNotEmpty) {
          await migrateLegacyAgents(legacyAgents);
        }
        result = await db.collection('agents').get();
      } else {
        final own = await db.collection('agents').doc(user.uid).get();
        agents = own.exists ? [own.data()!] : [];
        notifyListeners();
      }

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
          });
          codeUpdates++;
        }
        if (codeUpdates > 0) await codeBatch.commit();
        notifyListeners();
      }

      if (isOwner) {
        db.collection('agents').snapshots().listen((snapshot) {
          agents = snapshot.docs.map((doc) => doc.data()).toList();
          agents.sort((a, b) =>
              (a['name'] ?? '').toString().compareTo((b['name'] ?? '').toString()));
          notifyListeners();
        });
      } else {
        db.collection('agents').doc(user.uid).snapshots().listen((snapshot) {
          agents = snapshot.exists ? [snapshot.data()!] : [];
          notifyListeners();
        });
      }
    } catch (e) {
      debugPrint('Private Agent load: $e');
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
        'minLimit': agent['minLimit'] ?? 0,
        'maxLimit': agent['maxLimit'] ?? 0,
        'active': agent['active'] != false,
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

  Future<bool> confirmBet(double stake) async {
    lastBetError = null;
    if (slip.isEmpty || stake <= 0 || stake > balance) {
      lastBetError = 'Bet ပမာဏ သို့မဟုတ် Points လက်ကျန်ကို စစ်ဆေးပါ။';
      return false;
    }

    final signedInUser = FirebaseAuth.instance.currentUser;
    Map<String, dynamic>? agent = currentAgent;

    // Agent account များအတွက် local cache မရသေးလျှင် Firestore မှ တိုက်ရိုက်စစ်ဆေးသည်။
    if (signedInUser != null && !isOwner && agent == null) {
      try {
        final agentSnapshot = await FirebaseFirestore.instance
            .collection('agents')
            .doc(signedInUser.uid)
            .get();
        if (agentSnapshot.exists) agent = agentSnapshot.data();
      } catch (e) {
        lastBetError = 'Agent Limit စစ်ဆေးမရပါ။ အင်တာနက်နှင့် Firestore Rules ကို စစ်ဆေးပါ။';
        return false;
      }
    }

    // Agent ကိုယ်တိုင်လောင်းသည့် Slip ကို Owner သတ်မှတ်ထားသော
    // Agent Min/Max Limit အတွင်းသာ ခွင့်ပြုသည်။
    if (agent != null) {
      if (agent['active'] != true) {
        lastBetError = 'Agent အကောင့်သည် Active မဖြစ်ပါ။';
        return false;
      }
      final minLimit = (agent['minLimit'] as num?)?.toDouble() ?? 0;
      final maxLimit = (agent['maxLimit'] as num?)?.toDouble() ?? 0;
      if (stake < minLimit || stake > maxLimit) {
        lastBetError = 'Agent Bet Limit သည် $minLimit မှ $maxLimit အတွင်း ဖြစ်ရပါမည်။';
        return false;
      }
    }

    String agentIdAtPlacement = '';
    String agentNameAtPlacement = '';
    if (signedInUser != null && !isOwner) {
      try {
        final profileSnapshot = await FirebaseFirestore.instance
            .collection('userProfiles')
            .doc(signedInUser.uid)
            .get();
        final profile = profileSnapshot.data();
        final assignedAgentId = profile?['agentId']?.toString() ?? '';
        if (assignedAgentId.isNotEmpty) {
          final assignedAgentCode = profile?['agentCode']?.toString() ?? '';
          final agentCodeSnapshot = assignedAgentCode.isEmpty
              ? null
              : await FirebaseFirestore.instance
                  .collection('agentCodes')
                  .doc(assignedAgentCode)
                  .get();
          final linkedAgentCode = agentCodeSnapshot?.data();
          if (agentCodeSnapshot == null ||
              !agentCodeSnapshot.exists ||
              linkedAgentCode?['uid'] != assignedAgentId ||
              linkedAgentCode?['active'] != true) {
            lastBetError = 'ချိတ်ဆက်ထားသော Agent သည် Active မဖြစ်တော့ပါ။';
            return false;
          }
          final minLimit = (profile?['minBetLimit'] as num?)?.toDouble() ?? 0;
          final maxLimit = (profile?['maxBetLimit'] as num?)?.toDouble() ?? 0;
          final agentMin = (linkedAgentCode?['minLimit'] as num?)?.toDouble() ?? 0;
          final agentMax = (linkedAgentCode?['maxLimit'] as num?)?.toDouble() ?? 0;
          if (maxLimit <= 0 ||
              stake < minLimit ||
              stake > maxLimit ||
              stake < agentMin ||
              stake > agentMax) {
            lastBetError = maxLimit <= 0
                ? 'Agent မှ User Bet Limit မသတ်မှတ်ရသေးပါ။'
                : 'User Bet Limit သည် $minLimit မှ $maxLimit အတွင်း ဖြစ်ရပါမည်။';
            return false;
          }
        }
        agentIdAtPlacement = assignedAgentId;
        agentNameAtPlacement = profile?['agentName']?.toString() ?? '';

        // Agent ကိုယ်တိုင် လောင်းသော Bet ဖြစ်ပါက မိမိ Agent အချက်အလက်ကို
        // အဲဒီ Bet မှတ်တမ်းထဲမှာ snapshot အဖြစ် သိမ်းထားသည်။
        if (agent != null && agentIdAtPlacement.isEmpty) {
          agentIdAtPlacement = signedInUser.uid;
          agentNameAtPlacement = agent['name']?.toString() ?? '';
        }
      } catch (e) {
        debugPrint('Bet Agent attribution read: $e');
        lastBetError = 'User / Agent Limit စစ်ဆေးမရပါ။ အင်တာနက်နှင့် Firestore Rules ကို စစ်ဆေးပါ။';
        return false;
      }
    }

    final selections = slip.map((p) => <String, dynamic>{
      'matchId': p['matchId'],
      'match': p['match'],
      'team': p['team'],
      'odds': p['odds'],
      'type': p['type'],
      'amount': slipType == 'Single' ? p['amount'] : stake,
    }).toList();

    final record = <String, dynamic>{
      'betType': slipType,
      'stake': stake,
      'agentIdAtPlacement': agentIdAtPlacement,
      'agentNameAtPlacement': agentNameAtPlacement,
      'selections': selections,
      'status': 'Demo / Pending',
      'createdAt': DateTime.now().toIso8601String(),
    };

    balance -= stake;
    betHistory.insert(0, record);

    try {
      await save();
    } catch (e) {
      balance += stake;
      betHistory.remove(record);
      lastBetError = 'Bet မှတ်တမ်း သိမ်းဆည်းမရပါ။';
      notifyListeners();
      return false;
    }

    slip.clear();
    notifyListeners();
    return true;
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
      title: 'Great SPORTSBOOK',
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
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            body: Center(
              child: CircularProgressIndicator(color: green),
            ),
          );
        }

        if (snapshot.hasData) return const MainShell();
        return const UserLoginPage();
      },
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
                  'GREAT SPORTSBOOK',
                  style: TextStyle(
                    color: pale,
                    fontSize: 21,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.5,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'WELCOME TO GREAT SPORTSBOOK',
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
                        registerMode ? 'CREATE ACCOUNT' : 'USER LOGIN',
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
                        keyboardType: registerMode
                            ? TextInputType.phone
                            : TextInputType.emailAddress,
                        decoration: InputDecoration(
                          labelText: registerMode
                              ? 'Phone Number'
                              : 'Phone Number / Owner Email',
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
                      OutlinedButton(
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

  @override
  void initState() {
    super.initState();
    AppStore.instance.loadPrivateAgents();
  }

  final pages = const [
    HomePage(),
    FootballPage(),
    BetSlipPage(),
    AccountPage(),
  ];

  @override
  Widget build(BuildContext context) {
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
      colors: [Color(0xFF123C61), Color(0xFF087C58)],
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
    final ok = await store.confirmBet(stake);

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
        _accountItem(Icons.person, 'My Profile', user?.email ?? 'User', () {}),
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
        _accountItem(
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
        AnimatedBuilder(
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
        _accountItem(
          Icons.admin_panel_settings,
          'Admin Panel',
          'Owner Login',
          () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const AdminLoginPage(),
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
                        '${data['phone'] ?? ''}\nBet Limit: $minimum - $maximum\n${active ? 'ACTIVE' : 'INACTIVE'}',
                        style: const TextStyle(
                          color: Colors.white60,
                          height: 1.5,
                        ),
                      ),
                    ),
                    isThreeLine: true,
                    trailing: !owner
                        ? IconButton(
                            onPressed: saving
                                ? null
                                : () => editUserLimits(data, agent!),
                            icon: const Icon(Icons.tune, color: green),
                            tooltip: 'Set User Limits',
                          )
                        : const Icon(Icons.visibility_outlined, color: green),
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

// POINTS HISTORY
class PointsHistoryPage extends StatefulWidget {
  const PointsHistoryPage({super.key});

  @override
  State<PointsHistoryPage> createState() => _PointsHistoryPageState();
}

class _PointsHistoryPageState extends State<PointsHistoryPage> {
  String period = 'Today';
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

      if (AppStore.instance.currentAgent != null) {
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

  String transactionLabel(String type) {
    switch (type) {
      case 'credit': return 'Points Credit';
      case 'debit': return 'Points Debit';
      case 'transferIn': return 'Transfer In';
      case 'transferOut': return 'Transfer Out';
      case 'bet': return 'Bet Points';
      case 'win': return 'Win Points';
      case 'loss': return 'Loss Points';
      case 'refund': return 'Refund';
      default: return type.isEmpty ? 'Transaction' : type;
    }
  }

  bool isOutgoing(String type) =>
      type == 'debit' || type == 'transferOut' || type == 'bet' || type == 'loss';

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
                if (filtered.isEmpty) {
                  return Center(
                    child: Text(
                      all.isEmpty
                          ? 'Points Transaction မှတ်တမ်း မရှိသေးပါ။'
                          : '$period အတွင်း မှတ်တမ်းမရှိပါ။',
                      style: const TextStyle(color: Colors.white60),
                    ),
                  );
                }

                return ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final item = filtered[index];
                    final type = item['type']?.toString() ?? '';
                    final amount = (item['amount'] as num?)?.toInt() ?? 0;
                    final balanceAfter =
                        (item['balanceAfter'] as num?)?.toInt() ?? 0;
                    final date = transactionDate(item);
                    final outgoing = isOutgoing(type);
                    final relatedName =
                        item['relatedUserName']?.toString() ?? '';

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
                                  'Balance: $balanceAfter Pts',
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
class BetHistoryPage extends StatelessWidget {
  const BetHistoryPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = AppStore.instance;

    return Scaffold(
      appBar: AppBar(title: const Text('My Bet History')),
      body: AnimatedBuilder(
        animation: store,
        builder: (context, _) {
          if (store.betHistory.isEmpty) {
            return const Center(
              child: Text(
                'Bet History မရှိသေးပါ။',
                style: TextStyle(color: Colors.white60),
              ),
            );
          }

          return ListView.builder(
            padding: const EdgeInsets.all(12),
            itemCount: store.betHistory.length,
            itemBuilder: (context, index) {
              final r = store.betHistory[index];
              final selections = (r['selections'] as List?) ?? [];
              final date = DateTime.tryParse(
                r['createdAt']?.toString() ?? '',
              );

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
                          Text(
                            r['betType']?.toString() ?? '',
                            style: const TextStyle(
                              color: green,
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                          Text(
                            r['status']?.toString() ?? '',
                            style: const TextStyle(
                              color: Colors.orangeAccent,
                              fontSize: 10,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      if (date != null)
                        Text(
                          '${date.day}/${date.month}/${date.year} '
                          '${date.hour.toString().padLeft(2, '0')}:'
                          '${date.minute.toString().padLeft(2, '0')}',
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 11,
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          'Agent: ${(r['agentNameAtPlacement']?.toString() ?? '').isNotEmpty ? r['agentNameAtPlacement'] : '—'}',
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 11,
                          ),
                        ),
                      ),
                      const Divider(color: Colors.white24),
                      ...selections.map((s) {
                        final item = Map<String, dynamic>.from(s);
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item['match']?.toString() ?? '',
                                style: const TextStyle(
                                  color: Colors.white60,
                                  fontSize: 11,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                item['team']?.toString() ?? '',
                                style: const TextStyle(
                                  color: pale,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              Text(
                                'ကြေး ${item['odds']} • ${item['type']}',
                                style: const TextStyle(
                                  color: green,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                      const Divider(color: Colors.white24),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'BET AMT',
                            style: TextStyle(color: pale),
                          ),
                          Text(
                            '${((r['stake'] ?? 0) as num).toStringAsFixed(0)} PTS',
                            style: const TextStyle(
                              color: green,
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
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
          () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const ThreeDDrawManagementPage()),
            );
          },
        ),
        _adminTile(
          'Activity History',
          Icons.history,
          () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const PointsHistoryPage()),
            );
          },
        ),
        for (final title in [
          'Limit Settings',
          'Demo Points Management',
        ])
          _adminTile(
            title,
            Icons.settings,
            () => showMessage(
              context,
              '$title ကို နောက်အဆင့်တွင် ချိတ်ဆက်ပါမည်။',
            ),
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

// 3D DEMO — local demo stakes; Owner publishes the shared draw result.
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

  String get uid => FirebaseAuth.instance.currentUser?.uid ?? 'guest';
  String get storageKey => 'threeDBets_' + uid;

  @override
  void initState() {
    super.initState();
    loadBets();
  }

  Future<void> loadBets() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(storageKey);
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          bets = decoded.map((e) => Map<String, dynamic>.from(e)).toList();
        }
      } catch (_) {}
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> saveBets() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(storageKey, jsonEncode(bets));
  }

  Future<void> placeBet(Map<String, dynamic> draw) async {
    if (saving) return;
    final number = numberController.text.trim();
    final amount = int.tryParse(amountController.text.trim());
    if (!RegExp(r'^\d{3}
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

      credential = await secondaryAuth.createUserWithEmailAndPassword(
        email: email,
        password: pass,
      );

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
        'uid': credential.user!.uid,
        'agentCode': agentCode,
        'name': agentName,
        'phone': number,
        'email': email,
        'minLimit': minimum,
        'maxLimit': limit,
        'active': true,
        'createdAt': DateTime.now().toIso8601String(),
      };

      AppStore.instance.agents.add(agent);
      await AppStore.instance.saveAgents();
      metadataSaved = true;

      if (mounted) {
        showMessage(context, 'Agent အကောင့် ဖန်တီးပြီးပါပြီ။');
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        final msg = e.code == 'email-already-in-use'
            ? 'ဒီဖုန်းနံပါတ်ဖြင့် Agent အကောင့် ရှိပြီးသားပါ။'
            : 'Agent ဖန်တီးမရပါ: ${e.message ?? e.code}';
        showMessage(context, msg);
      }
    } catch (e) {
      if (!metadataSaved && credential?.user != null) {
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

    final result = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setDialog) => AlertDialog(
          backgroundColor: panel,
          title: const Text(
            'EDIT AGENT LIMIT',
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
                                label: const Text('EDIT LIMIT'),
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
).hasMatch(number)) {
      showMessage(context, 'နံပါတ်ကို 000 မှ 999 အတွင်း သုံးလုံးတိတိ ထည့်ပါ။');
      return;
    }
    if (amount == null || amount <= 0 || amount > 5000) {
      showMessage(context, 'တစ်ကြိမ်လျှင် 1 မှ 5,000 Demo Points အထိသာ ထည့်နိုင်ပါတယ်။');
      return;
    }
    final drawId = draw['id']?.toString() ?? '';
    if (drawId.isEmpty || draw['isOpen'] != true ||
        (draw['winningNumber']?.toString() ?? '').isNotEmpty) {
      showMessage(context, 'လက်ရှိ 3D ထိုးကြေး လက်ခံနေခြင်း မရှိပါ။');
      return;
    }
    final used = bets.where((b) =>
      b['drawId']?.toString() == drawId &&
      b['number']?.toString() == number
    ).fold<int>(0, (sum, b) => sum + ((b['amount'] as num?)?.toInt() ?? 0));
    if (used + amount > 5000) {
      showMessage(context, 'နံပါတ် ' + number + ' အတွက် စုစုပေါင်း 5,000 ထက် မကျော်ရပါ။ လက်ကျန်ထိုးနိုင်ငွေ: ' + (5000 - used).toString());
      return;
    }
    if (AppStore.instance.balance < amount) {
      showMessage(context, 'Demo Points မလုံလောက်ပါ။');
      return;
    }
    setState(() => saving = true);
    try {
      AppStore.instance.balance -= amount;
      await AppStore.instance.save();
      bets.add({
        'drawId': drawId,
        'drawDate': draw['drawDate']?.toString() ?? '',
        'number': number,
        'amount': amount,
        'createdAt': DateTime.now().toIso8601String(),
        'settled': false,
        'won': false,
      });
      await saveBets();
      numberController.clear();
      amountController.clear();
      if (mounted) showMessage(context, '3D Demo ထိုးကြေး လက်ခံပြီးပါပြီ။');
    } catch (e) {
      showMessage(context, 'ထိုးကြေးသိမ်းမရပါ: ' + e.toString());
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> settleIfReady(Map<String, dynamic> draw) async {
    final drawId = draw['id']?.toString() ?? '';
    final winner = draw['winningNumber']?.toString() ?? '';
    if (drawId.isEmpty || !RegExp(r'^\d{3}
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

      credential = await secondaryAuth.createUserWithEmailAndPassword(
        email: email,
        password: pass,
      );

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
        'uid': credential.user!.uid,
        'agentCode': agentCode,
        'name': agentName,
        'phone': number,
        'email': email,
        'minLimit': minimum,
        'maxLimit': limit,
        'active': true,
        'createdAt': DateTime.now().toIso8601String(),
      };

      AppStore.instance.agents.add(agent);
      await AppStore.instance.saveAgents();
      metadataSaved = true;

      if (mounted) {
        showMessage(context, 'Agent အကောင့် ဖန်တီးပြီးပါပြီ။');
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        final msg = e.code == 'email-already-in-use'
            ? 'ဒီဖုန်းနံပါတ်ဖြင့် Agent အကောင့် ရှိပြီးသားပါ။'
            : 'Agent ဖန်တီးမရပါ: ${e.message ?? e.code}';
        showMessage(context, msg);
      }
    } catch (e) {
      if (!metadataSaved && credential?.user != null) {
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

    final result = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setDialog) => AlertDialog(
          backgroundColor: panel,
          title: const Text(
            'EDIT AGENT LIMIT',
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
                                label: const Text('EDIT LIMIT'),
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
).hasMatch(winner) || settling) return;
    final pending = bets.where((b) =>
      b['drawId']?.toString() == drawId && b['settled'] != true
    ).toList();
    if (pending.isEmpty) return;
    settling = true;
    var payout = 0;
    for (final bet in pending) {
      final won = bet['number']?.toString() == winner;
      final amount = (bet['amount'] as num?)?.toInt() ?? 0;
      if (won) payout += amount * 550;
      bet['settled'] = true;
      bet['won'] = won;
      bet['winningNumber'] = winner;
      bet['payout'] = won ? amount * 550 : 0;
    }
    if (payout > 0) {
      AppStore.instance.balance += payout;
      await AppStore.instance.save();
    }
    await saveBets();
    if (mounted) {
      setState(() {});
      if (payout > 0) showMessage(context, '3D အနိုင်ရရှိမှု ' + payout.toString() + ' Demo Points ပြန်ပေးပြီးပါပြီ။');
    }
    settling = false;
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
          if (draw.isNotEmpty) {
            WidgetsBinding.instance.addPostFrameCallback((_) => settleIfReady(draw));
          }
          final open = draw['isOpen'] == true &&
              (draw['winningNumber']?.toString() ?? '').isEmpty;
          final drawId = draw['id']?.toString() ?? '';
          final usedForNumber = bets.where((b) =>
            b['drawId']?.toString() == drawId &&
            b['number']?.toString() == numberController.text.trim()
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
                      Text(AppStore.instance.balance.toStringAsFixed(0),
                        style: const TextStyle(color: green, fontSize: 26, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 12),
                      Text('အကြိမ်: ' + (draw['drawDate']?.toString() ?? 'မသတ်မှတ်ရသေးပါ'),
                        style: const TextStyle(color: pale)),
                      const SizedBox(height: 5),
                      Text(open ? 'ထိုးကြေးလက်ခံနေသည်' :
                        (draw.isEmpty ? 'Draw မရှိသေးပါ' : 'ထိုးကြေးပိတ်ထားသည်'),
                        style: TextStyle(color: open ? green : Colors.orangeAccent)),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              if (open) ...[
                TextField(
                  controller: numberController,
                  keyboardType: TextInputType.number,
                  maxLength: 3,
                  decoration: const InputDecoration(labelText: 'နံပါတ် (000–999)', counterText: ''),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: amountController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'ထိုးမည့် Demo Points (အများဆုံး 5,000)'),
                ),
                const SizedBox(height: 8),
                Text('ရွေးထားသော နံပါတ်အတွက် ထိုးပြီး: ' + usedForNumber.toString() + ' / 5,000',
                  style: const TextStyle(color: pale)),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: saving ? null : () => placeBet(draw),
                    child: Text(saving ? 'သိမ်းဆည်းနေသည်...' : 'ထိုးမည်'),
                  ),
                ),
              ] else if ((draw['winningNumber']?.toString() ?? '').isNotEmpty) ...[
                Card(
                  color: panel,
                  child: ListTile(
                    title: const Text('ထွက်ဂဏန်း', style: TextStyle(color: pale)),
                    trailing: Text(draw['winningNumber'].toString(),
                      style: const TextStyle(color: green, fontSize: 28, fontWeight: FontWeight.bold)),
                  ),
                ),
                const Text('မှန်ကန်သော နံပါတ်အတွက် ထိုးကြေး × 550 ဆ ပြန်ပေးပါသည်။',
                  style: TextStyle(color: pale)),
              ],
              const SizedBox(height: 18),
              const Text('ကျွန်ုပ်၏ 3D မှတ်တမ်း', style: TextStyle(color: green, fontSize: 17, fontWeight: FontWeight.bold)),
              if (loading)
                const Center(child: CircularProgressIndicator())
              else if (bets.isEmpty)
                const Text('ထိုးကြေးမှတ်တမ်း မရှိသေးပါ။', style: TextStyle(color: pale))
              else
                ...bets.reversed.take(30).map((bet) {
                  final won = bet['won'] == true;
                  return Card(
                    color: panel,
                    child: ListTile(
                      title: Text((bet['number'] ?? '') + '  •  ' + (bet['amount'] ?? 0).toString() + ' pts',
                        style: const TextStyle(color: pale, fontWeight: FontWeight.bold)),
                      subtitle: Text((bet['drawDate'] ?? '').toString() + '  •  ' +
                        (bet['settled'] == true ? (won ? 'အနိုင်' : 'ရှုံး') : 'စောင့်ဆိုင်းဆဲ'),
                        style: const TextStyle(color: pale)),
                      trailing: Text(won ? '+' + (bet['payout'] ?? 0).toString() : '—',
                        style: TextStyle(color: won ? green : pale)),
                    ),
                  );
                }),
              const SizedBox(height: 12),
              const Text('မှတ်ချက်: ဤစနစ်သည် Demo Points သီးသန့်ဖြစ်ပြီး အကောင့်တစ်ခုချင်းစီ၏ လက်ကျန်နှင့် ထိုးကြေးမှတ်တမ်းကို ဤစက်တွင်သာ သိမ်းဆည်းထားပါသည်။',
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
      await drawRef.set({'threeDDraw': updated}, SetOptions(merge: true));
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
      final current = snapshot.data()?['threeDDraw'];
      if (current is Map &&
          (current['winningNumber']?.toString() ?? '').isEmpty) {
        showMessage(context, 'လက်ရှိ Draw Result မထုတ်ရသေးပါ။ Result ထုတ်ပြီးမှ Draw အသစ်ဖွင့်နိုင်ပါသည်။');
        return;
      }
    } catch (e) {
      showMessage(context, 'လက်ရှိ Draw စစ်ဆေးမရပါ: ' + e.toString());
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
    if (!RegExp(r'^\d{3}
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

      credential = await secondaryAuth.createUserWithEmailAndPassword(
        email: email,
        password: pass,
      );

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
        'uid': credential.user!.uid,
        'agentCode': agentCode,
        'name': agentName,
        'phone': number,
        'email': email,
        'minLimit': minimum,
        'maxLimit': limit,
        'active': true,
        'createdAt': DateTime.now().toIso8601String(),
      };

      AppStore.instance.agents.add(agent);
      await AppStore.instance.saveAgents();
      metadataSaved = true;

      if (mounted) {
        showMessage(context, 'Agent အကောင့် ဖန်တီးပြီးပါပြီ။');
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        final msg = e.code == 'email-already-in-use'
            ? 'ဒီဖုန်းနံပါတ်ဖြင့် Agent အကောင့် ရှိပြီးသားပါ။'
            : 'Agent ဖန်တီးမရပါ: ${e.message ?? e.code}';
        showMessage(context, msg);
      }
    } catch (e) {
      if (!metadataSaved && credential?.user != null) {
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

    final result = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setDialog) => AlertDialog(
          backgroundColor: panel,
          title: const Text(
            'EDIT AGENT LIMIT',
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
                                label: const Text('EDIT LIMIT'),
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
).hasMatch(winner)) {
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
          final open = draw['isOpen'] == true;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text('Draw အသစ်ဖန်တီးရန်', style: TextStyle(color: green, fontSize: 17, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              TextField(
                controller: dateController,
                decoration: const InputDecoration(labelText: 'Draw Date (YYYY-MM-DD)'),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: saving ? null : createDraw,
                  child: const Text('DRAW အသစ်ဖွင့်မည်'),
                ),
              ),
              const SizedBox(height: 18),
              const Divider(color: Colors.white24),
              const Text('လက်ရှိ Draw', style: TextStyle(color: green, fontSize: 17, fontWeight: FontWeight.bold)),
              if (!exists)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text('Draw မရှိသေးပါ။', style: TextStyle(color: pale)),
                )
              else ...[
                Card(
                  color: panel,
                  child: ListTile(
                    title: Text(draw['drawDate']?.toString() ?? '', style: const TextStyle(color: pale)),
                    subtitle: Text(open ? 'ထိုးကြေးဖွင့်ထားသည်' : 'ထိုးကြေးပိတ်ထားသည်',
                      style: TextStyle(color: open ? green : Colors.orangeAccent)),
                    trailing: Text((draw['winningNumber']?.toString().isNotEmpty ?? false)
                      ? draw['winningNumber'].toString() : '---',
                      style: const TextStyle(color: green, fontSize: 24, fontWeight: FontWeight.bold)),
                  ),
                ),
                if (open)
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      onPressed: saving ? null : () => updateDraw(draw, {'isOpen': false}),
                      child: const Text('ထိုးကြေးပိတ်မည်'),
                    ),
                  ),
                if (!open && (draw['winningNumber']?.toString() ?? '').isEmpty) ...[
                  TextField(
                    controller: winnerController,
                    keyboardType: TextInputType.number,
                    maxLength: 3,
                    decoration: const InputDecoration(labelText: 'အနိုင်ရနံပါတ် (000–999)', counterText: ''),
                  ),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: saving ? null : () => publishResult(draw),
                      child: const Text('RESULT ထုတ်ပြန်မည်'),
                    ),
                  ),
                ],
              ],
              const SizedBox(height: 14),
              const Text('အနိုင်ရနံပါတ်နှင့် ကိုက်ညီသော ထိုးကြေးကို 550 ဆ ပြန်ပေးမည်။',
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

      credential = await secondaryAuth.createUserWithEmailAndPassword(
        email: email,
        password: pass,
      );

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
        'uid': credential.user!.uid,
        'agentCode': agentCode,
        'name': agentName,
        'phone': number,
        'email': email,
        'minLimit': minimum,
        'maxLimit': limit,
        'active': true,
        'createdAt': DateTime.now().toIso8601String(),
      };

      AppStore.instance.agents.add(agent);
      await AppStore.instance.saveAgents();
      metadataSaved = true;

      if (mounted) {
        showMessage(context, 'Agent အကောင့် ဖန်တီးပြီးပါပြီ။');
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        final msg = e.code == 'email-already-in-use'
            ? 'ဒီဖုန်းနံပါတ်ဖြင့် Agent အကောင့် ရှိပြီးသားပါ။'
            : 'Agent ဖန်တီးမရပါ: ${e.message ?? e.code}';
        showMessage(context, msg);
      }
    } catch (e) {
      if (!metadataSaved && credential?.user != null) {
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

    final result = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setDialog) => AlertDialog(
          backgroundColor: panel,
          title: const Text(
            'EDIT AGENT LIMIT',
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
                                label: const Text('EDIT LIMIT'),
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
