import 'dart:convert';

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

// ==================================================
// APP STORE
// ==================================================

class AppStore extends ChangeNotifier {
  AppStore._();
  static final AppStore instance = AppStore._();

  double balance = 1000;
  bool english = false;
  String slipType = 'Single';

  final List<Map<String, dynamic>> slip = [];
  final List<Map<String, dynamic>> betHistory = [];
  List<Map<String, dynamic>> announcements = [];

  final List<Map<String, dynamic>> matches = [
    {
      'id': 'm1',
      'league': 'England - Premier League',
      'time': '7:30 PM',
      'home': 'Chelsea',
      'away': 'Aston Villa',
      'handicapTeam': 'Aston Villa',
      'handicap': 'L-80',
      'overUnder': '2-100',
    },
    {
      'id': 'm2',
      'league': 'Spain - La Liga',
      'time': '8:00 PM',
      'home': 'Real Madrid',
      'away': 'Barcelona',
      'handicapTeam': 'Real Madrid',
      'handicap': '1+80',
      'overUnder': '3+50',
    },
    {
      'id': 'm3',
      'league': 'Italy - Serie A',
      'time': '9:00 PM',
      'home': 'Inter Milan',
      'away': 'AC Milan',
      'handicapTeam': 'Inter Milan',
      'handicap': 'L-50',
      'overUnder': '2-50',
    },
    {
      'id': 'm4',
      'league': 'Germany - Bundesliga',
      'time': '10:00 PM',
      'home': 'Bayern Munich',
      'away': 'Dortmund',
      'handicapTeam': 'Bayern Munich',
      'handicap': '1-80',
      'overUnder': '3-50',
    },
    {
      'id': 'm5',
      'league': 'France - Ligue 1',
      'time': '10:30 PM',
      'home': 'PSG',
      'away': 'Marseille',
      'handicapTeam': 'PSG',
      'handicap': '1+50',
      'overUnder': '3+80',
    },
  ];

  bool get isOwner =>
      FirebaseAuth.instance.currentUser?.uid == adminUid;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();

    balance = prefs.getDouble('balance') ?? 1000;
    english = prefs.getBool('english') ?? false;

    final savedHistory = prefs.getString('betHistory');

    if (savedHistory != null) {
      try {
        final decoded = jsonDecode(savedHistory);

        if (decoded is List) {
          betHistory.addAll(
            decoded.map(
              (e) => Map<String, dynamic>.from(e),
            ),
          );
        }
      } catch (e) {
        debugPrint('Bet history load error: $e');
      }
    }

    notifyListeners();

    try {
      FirebaseFirestore.instance
          .collection('app_config')
          .doc('main')
          .snapshots()
          .listen((snapshot) {
        if (!snapshot.exists) return;

        final data = snapshot.data() ?? {};

        if (data['announcements'] is List) {
          announcements = List<Map<String, dynamic>>.from(
            (data['announcements'] as List).map(
              (e) => Map<String, dynamic>.from(e),
            ),
          );
        }

        notifyListeners();
      });
    } catch (e) {
      debugPrint('Firestore error: $e');
    }
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();

    await prefs.setDouble('balance', balance);
    await prefs.setBool('english', english);
    await prefs.setString(
      'betHistory',
      jsonEncode(betHistory),
    );
  }

  void addPick({
    required String matchId,
    required String match,
    required String team,
    required String odds,
    required String type,
  }) {
    // ပွဲတစ်ပွဲလျှင် ရွေးချယ်မှုတစ်ခုပဲ ခွင့်ပြုသည်။
    slip.removeWhere(
      (p) => p['matchId'] == matchId,
    );

    slip.add({
      'matchId': matchId,
      'match': match,
      'team': team,
      'odds': odds,
      'type': type,
      'amount': 0.0,
    });

    notifyListeners();
  }

  void removePick(String matchId) {
    slip.removeWhere(
      (p) => p['matchId'] == matchId,
    );
    notifyListeners();
  }

  void clearSlip() {
    slip.clear();
    notifyListeners();
  }

  void changeAmount(int index, double amount) {
    if (index < 0 || index >= slip.length) return;

    slip[index]['amount'] = amount;
    notifyListeners();
  }

  void setSlipType(String type) {
    slipType = type;
    notifyListeners();
  }

  double get totalAmount {
    return slip.fold<double>(
      0,
      (sum, item) =>
          sum + ((item['amount'] ?? 0) as num).toDouble(),
    );
  }

  Future<bool> confirmBet(double stake) async {
    if (slip.isEmpty || stake <= 0 || stake > balance) {
      return false;
    }

    final selections = slip.map((item) {
      return <String, dynamic>{
        'matchId': item['matchId'],
        'match': item['match'],
        'team': item['team'],
        'odds': item['odds'],
        'type': item['type'],
        'amount': item['amount'],
      };
    }).toList();

    final record = <String, dynamic>{
      'betType': slipType,
      'stake': stake,
      'selections': selections,
      'status': 'Demo / Pending',
      'createdAt': DateTime.now().toIso8601String(),
    };

    balance -= stake;
    betHistory.insert(0, record);

    try {
      await save();
    } catch (e) {
      // Local save မအောင်မြင်ပါက UI ကို အသိပေးရန်
      debugPrint('Bet save error: $e');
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

// ==================================================
// APP
// ==================================================

class GreatApp extends StatelessWidget {
  const GreatApp({super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AppStore.instance,
      builder: (context, _) {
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
          home: const MainShell(),
        );
      },
    );
  }
}

// ==================================================
// MAIN NAVIGATION
// ==================================================

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int current = 0;

  final pages = const [
    HomePage(),
    FootballPage(),
    BetSlipPage(),
    AccountPage(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: pages[current],
      ),
      bottomNavigationBar: NavigationBar(
        backgroundColor: panel,
        indicatorColor: green.withOpacity(.2),
        selectedIndex: current,
        onDestinationSelected: (index) {
          setState(() => current = index);
        },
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

// ==================================================
// COMMON WIDGETS
// ==================================================

Widget pageTitle(String title, {Widget? trailing}) {
  return Padding(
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
}

Widget balanceCard() {
  return Container(
    width: double.infinity,
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        colors: [
          Color(0xFF123C61),
          Color(0xFF087C58),
        ],
      ),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'YOUR DEMO POINTS',
          style: TextStyle(
            color: Colors.white70,
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 8),
        AnimatedBuilder(
          animation: AppStore.instance,
          builder: (context, _) {
            return Text(
              '${AppStore.instance.balance.toStringAsFixed(0)} PTS',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 28,
                fontWeight: FontWeight.bold,
              ),
            );
          },
        ),
        const SizedBox(height: 5),
        const Text(
          'Demo points only • No cash value',
          style: TextStyle(
            color: Colors.white70,
            fontSize: 11,
          ),
        ),
      ],
    ),
  );
}

Widget sectionTitle(String title) {
  return Padding(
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
}

void showMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message)),
  );
}

// ==================================================
// HOME PAGE
// ==================================================

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.only(bottom: 20),
      children: [
        pageTitle(
          'Great✅ SPORTSBOOK',
          trailing: IconButton(
            icon: const Icon(
              Icons.notifications_none,
              color: pale,
            ),
            onPressed: () {},
          ),
        ),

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
              children: items.map((item) {
                return Container(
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
                );
              }).toList(),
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
              _shortcut(context, 'Parley', Icons.link, 1),
              _shortcut(context, 'Single', Icons.sports_soccer, 1),
              _shortcut(context, '3D Demo', Icons.confirmation_number, 2),
              _shortcut(context, 'Result', Icons.emoji_events, 3),
              _shortcut(context, 'Myanmar Style', Icons.chat, 4),
              _shortcut(context, 'My Bet Slip', Icons.receipt_long, 5),
              _shortcut(context, 'Recharge', Icons.add_circle, 6),
              _shortcut(context, 'Withdraw', Icons.remove_circle, 7),
              _shortcut(context, 'Top Match', Icons.sports_soccer, 1),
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
    int action,
  ) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () {
        if (action == 1) {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => const FootballPage(),
            ),
          );
        } else if (action == 5) {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => const BetSlipPage(),
            ),
          );
        } else if (action == 6 || action == 7) {
          showMessage(
            context,
            '$title သည် Demo Points အတွက်သာ ဖြစ်ပါတယ်။',
          );
        } else {
          showMessage(
            context,
            '$title ကို နောက်အဆင့်တွင် ထည့်သွင်းပါမည်။',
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

// ==================================================
// FOOTBALL PAGE
// ==================================================

class FootballPage extends StatelessWidget {
  const FootballPage({super.key});

  @override
  Widget build(BuildContext context) {
    final matches = AppStore.instance.matches;
    final leagues = <String, List<Map<String, dynamic>>>{};

    for (final match in matches) {
      final league = match['league'].toString();
      leagues.putIfAbsent(league, () => []);
      leagues[league]!.add(match);
    }

    return ListView(
      padding: const EdgeInsets.only(bottom: 20),
      children: [
        pageTitle('Football'),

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

        ...leagues.entries.map((entry) {
          return Column(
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
                  entry.key,
                  style: const TextStyle(
                    color: green,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              ...entry.value.map(
                (match) => MatchCard(match: match),
              ),
            ],
          );
        }),
      ],
    );
  }
}

// ==================================================
// MATCH CARD
// ==================================================

class MatchCard extends StatelessWidget {
  final Map<String, dynamic> match;

  const MatchCard({
    super.key,
    required this.match,
  });

  @override
  Widget build(BuildContext context) {
    final store = AppStore.instance;

    final matchId = match['id'].toString();
    final home = match['home'].toString();
    final away = match['away'].toString();
    final givingTeam = match['handicapTeam'].toString();
    final handicap = match['handicap'].toString();
    final totalOdds = match['overUnder'].toString();

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12),
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: const BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: Colors.white30,
            width: 0.7,
          ),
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
                  givingTeam == home,
                  () {
                    store.addPick(
                      matchId: matchId,
                      match: '$home vs $away',
                      team: home,
                      odds: handicap,
                      type: givingTeam == home
                          ? 'အပေါ်ကြေး'
                          : 'အောက်ကြေး',
                    );
                  },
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
                  givingTeam == away,
                  () {
                    store.addPick(
                      matchId: matchId,
                      match: '$home vs $away',
                      team: away,
                      odds: handicap,
                      type: givingTeam == away
                          ? 'အပေါ်ကြေး'
                          : 'အောက်ကြေး',
                    );
                  },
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
                  totalOdds,
                  () {
                    store.addPick(
                      matchId: matchId,
                      match: '$home vs $away',
                      team: 'Over',
                      odds: totalOdds,
                      type: 'Over',
                    );
                  },
                ),
              ),

              const SizedBox(width: 8),

              Expanded(
                child: _marketButton(
                  'Under',
                  totalOdds,
                  () {
                    store.addPick(
                      matchId: matchId,
                      match: '$home vs $away',
                      team: 'Under',
                      odds: totalOdds,
                      type: 'Under',
                    );
                  },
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
    bool isGiving,
    VoidCallback onTap,
  ) {
    return InkWell(
      onTap: onTap,
      child: Container(
        height: 46,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: navy,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          name,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: isGiving ? Colors.redAccent : pale,
            fontWeight: FontWeight.bold,
            fontSize: 13,
          ),
        ),
      ),
    );
  }

  Widget _marketButton(
    String name,
    String odds,
    VoidCallback onTap,
  ) {
    return InkWell(
      onTap: onTap,
      child: Container(
        height: 46,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: navy,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.white12),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              name,
              style: const TextStyle(
                color: pale,
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              odds,
              style: const TextStyle(
                color: green,
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ==================================================
// BET SLIP PAGE
// ==================================================

class BetSlipPage extends StatefulWidget {
  const BetSlipPage({super.key});

  @override
  State<BetSlipPage> createState() => _BetSlipPageState();
}

class _BetSlipPageState extends State<BetSlipPage> {
  final TextEditingController parleyAmount =
      TextEditingController();

  final Map<String, TextEditingController> amountControllers = {};

  @override
  void dispose() {
    parleyAmount.dispose();

    for (final controller in amountControllers.values) {
      controller.dispose();
    }

    super.dispose();
  }

  void syncControllers(List<Map<String, dynamic>> picks) {
    final activeIds = picks
        .map((e) => e['matchId'].toString())
        .toSet();

    final removedIds = amountControllers.keys
        .where((id) => !activeIds.contains(id))
        .toList();

    for (final id in removedIds) {
      amountControllers.remove(id)?.dispose();
    }

    for (final pick in picks) {
      final id = pick['matchId'].toString();

      amountControllers.putIfAbsent(
        id,
        () => TextEditingController(
          text: ((pick['amount'] ?? 0) as num) > 0
              ? ((pick['amount'] ?? 0) as num).toStringAsFixed(0)
              : '',
        ),
      );
    }
  }

  Future<void> previewBet() async {
    final store = AppStore.instance;

    if (store.slip.isEmpty) {
      showMessage(context, 'အရင်ဆုံး ပွဲရွေးချယ်ပါ။');
      return;
    }

    double stake = 0;

    if (store.slipType == 'Single') {
      for (final item in store.slip) {
        final amount =
            ((item['amount'] ?? 0) as num).toDouble();

        if (amount <= 0) {
          showMessage(
            context,
            'ရွေးထားတဲ့ ပွဲတိုင်းအတွက် AMT ထည့်ပေးပါ။',
          );
          return;
        }
      }

      stake = store.totalAmount;
    } else {
      if (store.slip.length < 3 || store.slip.length > 6) {
        showMessage(
          context,
          'Parley အတွက် ပွဲ ၃ ပွဲမှ ၆ ပွဲအထိ ရွေးပါ။',
        );
        return;
      }

      stake = double.tryParse(
            parleyAmount.text.trim(),
          ) ??
          0;

      if (stake <= 0) {
        showMessage(context, 'BET AMT ထည့်ပေးပါ။');
        return;
      }
    }

    if (stake > store.balance) {
      showMessage(context, 'Demo Points မလုံလောက်ပါ။');
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: panel,
          title: const Text(
            'DEMO BET PREVIEW',
            style: TextStyle(
              color: green,
              fontWeight: FontWeight.bold,
            ),
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Bet Type: ${store.slipType}',
                    style: const TextStyle(color: pale),
                  ),

                  const SizedBox(height: 12),

                  ...store.slip.map((item) {
                    final amount = store.slipType == 'Single'
                        ? ((item['amount'] ?? 0) as num)
                            .toStringAsFixed(0)
                        : '—';

                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: navy,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item['match'].toString(),
                            style: const TextStyle(
                              color: Colors.white60,
                              fontSize: 11,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            item['team'].toString(),
                            style: const TextStyle(
                              color: pale,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'ကြေး: ${item['odds']}  |  '
                            '${item['type']}  |  AMT: $amount',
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

                  Text(
                    'Total BET AMT: ${stake.toStringAsFixed(0)} PTS',
                    style: const TextStyle(
                      color: green,
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),

                  const SizedBox(height: 8),

                  Text(
                    'လက်ကျန် Points: '
                    '${(store.balance - stake).toStringAsFixed(0)} PTS',
                    style: const TextStyle(color: pale),
                  ),

                  const SizedBox(height: 8),

                  const Text(
                    'အတည်ပြုပြီးမှ Demo Points နုတ်ယူပါမည်။',
                    style: TextStyle(
                      color: Colors.white60,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext, false);
              },
              child: const Text(
                'CANCEL',
                style: TextStyle(color: Colors.white60),
              ),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: green,
                foregroundColor: navy,
              ),
              onPressed: () {
                Navigator.pop(dialogContext, true);
              },
              child: const Text(
                'CONFIRM',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;

    final success = await store.confirmBet(stake);

    if (!mounted) return;

    if (success) {
      parleyAmount.clear();

      for (final controller in amountControllers.values) {
        controller.clear();
      }

      showMessage(
        context,
        'Demo Bet အတည်ပြုပြီးပါပြီ။ Points နုတ်ယူပြီး History သိမ်းပြီးပါပြီ။',
      );
    } else {
      showMessage(
        context,
        'အတည်ပြုမရပါ။ Points လက်ကျန်ကို စစ်ဆေးပါ။',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = AppStore.instance;

    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        syncControllers(store.slip);

        return ListView(
          padding: const EdgeInsets.only(bottom: 25),
          children: [
            pageTitle('My Bet Slip'),

            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SegmentedButton<String>(
                segments: const [
                  ButtonSegment(
                    value: 'Single',
                    label: Text('Single'),
                  ),
                  ButtonSegment(
                    value: 'Parley',
                    label: Text('Parley'),
                  ),
                ],
                selected: {store.slipType},
                onSelectionChanged: (value) {
                  store.setSlipType(value.first);
                },
              ),
            ),

            if (store.slip.isEmpty)
              const Padding(
                padding: EdgeInsets.all(45),
                child: Column(
                  children: [
                    Icon(
                      Icons.receipt_long,
                      size: 50,
                      color: Colors.white24,
                    ),
                    SizedBox(height: 12),
                    Text(
                      'ရွေးချယ်ထားသော ပွဲမရှိသေးပါ။',
                      style: TextStyle(color: Colors.white60),
                    ),
                  ],
                ),
              )
            else ...[
              const SizedBox(height: 15),

              _tableHeader(),

              ...List.generate(
                store.slip.length,
                (index) => _slipRow(
                  store.slip[index],
                  index,
                ),
              ),

              const Divider(
                color: Colors.white24,
                height: 25,
              ),

              if (store.slipType == 'Single')
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    'Total AMT: '
                    '${store.totalAmount.toStringAsFixed(0)} PTS',
                    style: const TextStyle(
                      color: green,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'BET AMT  •  ${store.slip.length} Selections',
                        style: const TextStyle(
                          color: green,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: parleyAmount,
                        keyboardType:
                            const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        style: const TextStyle(color: pale),
                        decoration: const InputDecoration(
                          labelText: 'BET AMT',
                          labelStyle: TextStyle(
                            color: Colors.white60,
                          ),
                          filled: true,
                          fillColor: panel,
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Parley အတွက် ပွဲ ၃ ပွဲမှ ၆ ပွဲအထိ ရွေးချယ်နိုင်သည်။',
                        style: TextStyle(
                          color: Colors.white54,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),

              const SizedBox(height: 18),

              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: green,
                    foregroundColor: navy,
                    minimumSize: const Size(
                      double.infinity,
                      48,
                    ),
                  ),
                  onPressed: previewBet,
                  child: const Text(
                    'DEMO PREVIEW',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),

              TextButton(
                onPressed: () {
                  for (final controller
                      in amountControllers.values) {
                    controller.clear();
                  }

                  parleyAmount.clear();
                  store.clearSlip();
                },
                child: const Text(
                  'Clear All',
                  style: TextStyle(color: Colors.redAccent),
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _tableHeader() {
    return const Padding(
      padding: EdgeInsets.symmetric(
        horizontal: 12,
        vertical: 8,
      ),
      child: Row(
        children: [
          Expanded(
            flex: 4,
            child: Text('အသင်း', style: headerStyle),
          ),
          Expanded(
            flex: 2,
            child: Text('AMT', style: headerStyle),
          ),
          Expanded(
            flex: 2,
            child: Text('ကြေး', style: headerStyle),
          ),
          Expanded(
            flex: 2,
            child: Text('အမျိုးအစား', style: headerStyle),
          ),
          SizedBox(width: 25),
        ],
      ),
    );
  }

  Widget _slipRow(
    Map<String, dynamic> item,
    int index,
  ) {
    final store = AppStore.instance;
    final matchId = item['matchId'].toString();

    return Container(
      margin: const EdgeInsets.symmetric(
        horizontal: 12,
        vertical: 4,
      ),
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: store.slipType == 'Single'
          ? const BoxDecoration(
              border: Border(
                bottom: BorderSide(color: Colors.white10),
              ),
            )
          : null,
      child: Row(
        children: [
          Expanded(
            flex: 4,
            child: Text(
              item['team'].toString(),
              style: const TextStyle(
                color: pale,
                fontSize: 12,
              ),
            ),
          ),

          Expanded(
            flex: 2,
            child: store.slipType == 'Single'
                ? TextField(
                    controller: amountControllers[matchId],
                    keyboardType:
                        const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    style: const TextStyle(
                      color: pale,
                      fontSize: 12,
                    ),
                    decoration: const InputDecoration(
                      hintText: 'AMT',
                      hintStyle: TextStyle(
                        color: Colors.white38,
                      ),
                      isDense: true,
                      contentPadding: EdgeInsets.all(5),
                    ),
                    onChanged: (value) {
                      store.changeAmount(
                        index,
                        double.tryParse(value) ?? 0,
                      );
                    },
                  )
                : const Text(
                    '—',
                    style: TextStyle(color: pale),
                  ),
          ),

          Expanded(
            flex: 2,
            child: Text(
              item['odds'].toString(),
              style: const TextStyle(
                color: green,
                fontSize: 12,
              ),
            ),
          ),

          Expanded(
            flex: 2,
            child: Text(
              item['type'].toString(),
              style: const TextStyle(
                color: pale,
                fontSize: 11,
              ),
            ),
          ),

          SizedBox(
            width: 25,
            child: IconButton(
              padding: EdgeInsets.zero,
              icon: const Icon(
                Icons.close,
                color: Colors.redAccent,
                size: 18,
              ),
              onPressed: () {
                amountControllers.remove(matchId)?.dispose();
                store.removePick(matchId);
              },
            ),
          ),
        ],
      ),
    );
  }
}

const headerStyle = TextStyle(
  color: green,
  fontSize: 11,
  fontWeight: FontWeight.bold,
);

// ==================================================
// ACCOUNT PAGE
// ==================================================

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
          'Demo User',
          () {},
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
            showMessage(
              context,
              'Points History ကို နောက်အဆင့်တွင် ထည့်ပါမည်။',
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

              if (context.mounted) {
                showMessage(context, 'Logged out');
              }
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
    VoidCallback onTap,
  ) {
    return ListTile(
      leading: Icon(icon, color: green),
      title: Text(
        title,
        style: const TextStyle(color: pale),
      ),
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
      onTap: onTap,
    );
  }
}

// ==================================================
// BET HISTORY PAGE
// ==================================================

class BetHistoryPage extends StatelessWidget {
  const BetHistoryPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = AppStore.instance;

    return Scaffold(
      appBar: AppBar(
        title: const Text('My Bet History'),
      ),
      body: AnimatedBuilder(
        animation: store,
        builder: (context, _) {
          if (store.betHistory.isEmpty) {
            return const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.history,
                    color: Colors.white24,
                    size: 55,
                  ),
                  SizedBox(height: 12),
                  Text(
                    'Bet History မရှိသေးပါ။',
                    style: TextStyle(color: Colors.white60),
                  ),
                ],
              ),
            );
          }

          return ListView.builder(
            padding: const EdgeInsets.all(12),
            itemCount: store.betHistory.length,
            itemBuilder: (context, index) {
              final record = store.betHistory[index];

              final selections =
                  (record['selections'] as List?) ?? [];

              final date = DateTime.tryParse(
                record['createdAt']?.toString() ?? '',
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
                        mainAxisAlignment:
                            MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            record['betType']?.toString() ?? '',
                            style: const TextStyle(
                              color: green,
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                          Text(
                            record['status']?.toString() ?? '',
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

                      const Divider(color: Colors.white24),

                      ...selections.map((selection) {
                        final item =
                            Map<String, dynamic>.from(selection);

                        return Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 6,
                          ),
                          child: Column(
                            crossAxisAlignment:
                                CrossAxisAlignment.start,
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
                                'ကြေး ${item['odds']}  •  '
                                '${item['type']}',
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
                        mainAxisAlignment:
                            MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'BET AMT',
                            style: TextStyle(color: pale),
                          ),
                          Text(
                            '${((record['stake'] ?? 0) as num).toStringAsFixed(0)} PTS',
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

// ==================================================
// ADMIN LOGIN
// ==================================================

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
        MaterialPageRoute(
          builder: (_) => const AdminPage(),
        ),
      );
    } catch (e) {
      if (mounted) {
        showMessage(context, 'Login မအောင်မြင်ပါ: $e');
      }
    } finally {
      if (mounted) {
        setState(() => loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Owner Login'),
      ),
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
                minimumSize: const Size(
                  double.infinity,
                  48,
                ),
              ),
              child: Text(
                loading ? 'Please wait...' : 'LOGIN',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ==================================================
// ADMIN PAGE
// ==================================================

class AdminPage extends StatefulWidget {
  const AdminPage({super.key});

  @override
  State<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> {
  final titleController = TextEditingController();
  final messageController = TextEditingController();

  bool saving = false;

  Future<void> saveAnnouncement() async {
    final title = titleController.text.trim();
    final message = messageController.text.trim();

    if (title.isEmpty || message.isEmpty) {
      showMessage(
        context,
        'ခေါင်းစဉ်နဲ့ စာသား ဖြည့်ပါ။',
      );
      return;
    }

    setState(() => saving = true);

    try {
      final ref = FirebaseFirestore.instance
          .collection('app_config')
          .doc('main');

      final snapshot = await ref.get();
      final data = snapshot.data() ?? {};

      final announcements = List<Map<String, dynamic>>.from(
        (data['announcements'] ?? []).map(
          (e) => Map<String, dynamic>.from(e),
        ),
      );

      announcements.insert(0, {
        'title': title,
        'message': message,
        'createdAt': DateTime.now().toIso8601String(),
      });

      await ref.set(
        {'announcements': announcements},
        SetOptions(merge: true),
      );

      titleController.clear();
      messageController.clear();

      if (mounted) {
        showMessage(
          context,
          'Announcement သိမ်းပြီးပါပြီ။',
        );
      }
    } catch (e) {
      if (mounted) {
        showMessage(context, 'သိမ်းမရပါ: $e');
      }
    } finally {
      if (mounted) {
        setState(() => saving = false);
      }
    }
  }

  @override
  void dispose() {
    titleController.dispose();
    messageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Owner Dashboard'),
        actions: [
          IconButton(
            icon: const Icon(Icons.logout),
            onPressed: () async {
              await FirebaseAuth.instance.signOut();

              if (context.mounted) {
                Navigator.pop(context);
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

          const SizedBox(height: 12),

          ElevatedButton(
            onPressed: saving ? null : saveAnnouncement,
            style: ElevatedButton.styleFrom(
              backgroundColor: green,
              foregroundColor: navy,
            ),
            child: Text(
              saving ? 'Saving...' : 'SAVE ANNOUNCEMENT',
            ),
          ),

          const SizedBox(height: 25),

          const Divider(color: Colors.white24),

          const Text(
            'Other Owner Management',
            style: TextStyle(
              color: green,
              fontSize: 17,
              fontWeight: FontWeight.bold,
            ),
          ),

          const SizedBox(height: 10),

          _adminItem('Agent Management'),
          _adminItem('User Management'),
          _adminItem('Limit Settings'),
          _adminItem('Demo Points Management'),
          _adminItem('Competition Management'),
          _adminItem('3D Draw Management'),
          _adminItem('Activity History'),
        ],
      ),
    );
  }

  Widget _adminItem(String title) {
    return Card(
      color: panel,
      child: ListTile(
        title: Text(
          title,
          style: const TextStyle(color: pale),
        ),
        trailing: const Icon(
          Icons.chevron_right,
          color: green,
        ),
        onTap: () {
          showMessage(
            context,
            '$title ကို နောက်အဆင့်တွင် ချိတ်ဆက်ပါမည်။',
          );
        },
      ),
    );
  }
}
