import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

const navy = Color(0xFF07152F);
const panel = Color(0xFF10264D);
const green = Color(0xFF08C66A);
const pale = Color(0xFFEAF0FA);

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = await AppStore.load();
  runApp(GreatApp(store: store));
}

class AppStore extends ChangeNotifier {
  AppStore(this.prefs);
  final SharedPreferences prefs;
  bool english = true;
  int balance = 1000;
  int rotationMinutes = 5;
  int selectedTab = 0;
  List<String> players = ['Lionel Messi', 'Kylian Mbappé', 'Erling Haaland', 'Mohamed Salah', 'Harry Kane'];
  List<String> leagues = ['UEFA Champions League', 'English Premier League', 'Spanish La Liga', 'Italian Serie A', 'German Bundesliga'];
  List<Map<String, dynamic>> matches = [
    {'league':'English Premier League','home':'Chelsea','away':'Aston Villa','handicap':'Chelsea -0.5','homeOdds':'1.95','awayOdds':'1.85','total':'2.5','over':'1.80','under':'2.00','time':'Today • 8:30 PM'},
    {'league':'Spanish La Liga','home':'Real Madrid','away':'Barcelona','handicap':'Real Madrid -0.5','homeOdds':'1.90','awayOdds':'1.95','total':'3.0','over':'1.88','under':'1.92','time':'Today • 10:00 PM'},
    {'league':'Italian Serie A','home':'Inter','away':'AC Milan','handicap':'Inter -0.25','homeOdds':'1.87','awayOdds':'1.98','total':'2.5','over':'1.91','under':'1.89'},
    {'league':'German Bundesliga','home':'Bayern Munich','away':'Dortmund','handicap':'Bayern -0.75','homeOdds':'1.82','awayOdds':'2.02','total':'3.5','over':'1.95','under':'1.85'},
  ];
  List<Map<String, dynamic>> slip = [];
  int playerIndex = 0;
  Timer? timer;

  static Future<AppStore> load() async {
    final p = await SharedPreferences.getInstance();
    final s = AppStore(p);
    s.english = p.getBool('english') ?? true;
    s.balance = p.getInt('balance') ?? 1000;
    s.rotationMinutes = p.getInt('rotationMinutes') ?? 5;
    s.players = (p.getStringList('players') ?? s.players);
    s.leagues = (p.getStringList('leagues') ?? s.leagues);
    final rawMatches = p.getString('matches');
    if (rawMatches != null) {
      try { s.matches = List<Map<String,dynamic>>.from((jsonDecode(rawMatches) as List).map((e)=>Map<String,dynamic>.from(e))); } catch (_) {}
    }
    s.timer = Timer.periodic(Duration(minutes: s.rotationMinutes), (_) { s.playerIndex = (s.playerIndex + 1) % s.players.length; s.notifyListeners(); });
    return s;
  }
  String t(String mm, String en) => english ? en : mm;
  String get currentPlayer => players[playerIndex % players.length];
  Future<void> save() async {
    await prefs.setBool('english', english);
    await prefs.setInt('balance', balance);
    await prefs.setInt('rotationMinutes', rotationMinutes);
    await prefs.setStringList('players', players);
    await prefs.setStringList('leagues', leagues);
    await prefs.setString('matches', jsonEncode(matches));
    notifyListeners();
  }
  void addPick(Map<String,dynamic> pick) {
    if (!slip.any((p) => p['label'] == pick['label'] && p['match'] == pick['match'])) slip.add(pick);
    notifyListeners();
  }
  void settleDemo() {
    if (slip.isEmpty) return;
    balance += 100;
    slip.clear();
    save();
  }
}

class GreatApp extends StatelessWidget {
  const GreatApp({super.key, required this.store});
  final AppStore store;
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: store,
    builder: (_,__) => MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Great',
      theme: ThemeData(useMaterial3: true, scaffoldBackgroundColor: navy, colorScheme: ColorScheme.fromSeed(seedColor: green, brightness: Brightness.dark), fontFamily: null),
      home: MainShell(store: store),
    ),
  );
}

class MainShell extends StatefulWidget {
  const MainShell({super.key, required this.store});
  final AppStore store;
  @override State<MainShell> createState()=>_MainShellState();
}
class _MainShellState extends State<MainShell> {
  int tab = 0;
  @override Widget build(BuildContext context) {
    final s=widget.store;
    final pages = [HomePage(store:s,onGo:(i)=>setState(()=>tab=i)), SportsPage(store:s), SlipPage(store:s), ResultsPage(store:s), MorePage(store:s)];
    return Scaffold(
      body: SafeArea(child: pages[tab]),
      bottomNavigationBar: NavigationBar(
        backgroundColor: const Color(0xFF061027), indicatorColor: green.withOpacity(.18),
        selectedIndex: tab, onDestinationSelected:(v)=>setState(()=>tab=v),
        destinations: [
          NavigationDestination(icon:Icon(Icons.home_outlined),selectedIcon:Icon(Icons.home,color:green),label:s.t('ပင်မ','Home')),
          NavigationDestination(icon:Icon(Icons.sports_soccer),selectedIcon:Icon(Icons.sports_soccer,color:green),label:s.t('အားကစား','Sports')),
          NavigationDestination(icon:Badge(label:Text('${s.slip.length}'),isLabelVisible:s.slip.isNotEmpty,child:Icon(Icons.receipt_long)),label:s.t('Slip','Bet Slip')),
          NavigationDestination(icon:Icon(Icons.bar_chart),label:s.t('ရလဒ်','Results')),
          NavigationDestination(icon:Icon(Icons.menu),label:s.t('ပိုမို','More')),
        ],
      ),
    );
  }
}

class HomePage extends StatelessWidget {
  const HomePage({super.key,required this.store,required this.onGo});
  final AppStore store; final ValueChanged<int> onGo;
  @override Widget build(BuildContext context) {
    final s=store;
    return ListView(padding:const EdgeInsets.all(16),children:[
      Row(children:[const Icon(Icons.menu,color:Colors.white),const Spacer(),const Text('Great',style:TextStyle(fontSize:28,fontWeight:FontWeight.w900,fontStyle:FontStyle.italic)),const Text('✅',style:TextStyle(fontSize:24)),const Spacer(),const Icon(Icons.notifications_none)]),
      const SizedBox(height:16),
      Container(padding:const EdgeInsets.all(18),decoration:BoxDecoration(gradient:const LinearGradient(colors:[Color(0xFF143C83),Color(0xFF07152F)]),borderRadius:BorderRadius.circular(22),border:Border.all(color:green.withOpacity(.5))),child:Row(children:[
        CircleAvatar(radius:38,backgroundColor:Colors.white.withOpacity(.12),child:const Icon(Icons.sports_soccer,size:48,color:Colors.white)),
        const SizedBox(width:14),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          const Text('Great✅',style:TextStyle(fontSize:26,fontWeight:FontWeight.bold)),
          Text(s.t('အားကစား Demo','SPORTSBOOK DEMO'),style:const TextStyle(color:green,fontWeight:FontWeight.bold)),
          const SizedBox(height:6),Text(s.currentPlayer,style:const TextStyle(fontSize:15)),
          Text(s.t('၅ မိနစ်တစ်ကြိမ် ပြောင်းလဲမည်','Featured player rotates automatically'),style:const TextStyle(fontSize:10,color:Colors.white70)),
        ]))
      ])),
      const SizedBox(height:14),
      Container(padding:const EdgeInsets.all(16),decoration:BoxDecoration(color:panel,borderRadius:BorderRadius.circular(16)),child:Row(children:[
        const Icon(Icons.account_balance_wallet,color:green,size:30),const SizedBox(width:12),
        Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(s.t('Demo လက်ကျန်အမှတ်','Demo Balance'),style:const TextStyle(color:Colors.white70)),Text('${s.balance}.00 pts',style:const TextStyle(color:Colors.amber,fontSize:23,fontWeight:FontWeight.bold))])),
        const Icon(Icons.verified_user,color:green)
      ])),
      const SizedBox(height:18),
      Text(s.t('အမြန်ဝင်ရန်','Quick Access'),style:const TextStyle(fontSize:18,fontWeight:FontWeight.bold)),
      const SizedBox(height:10),
      GridView.count(shrinkWrap:true,physics:const NeverScrollableScrollPhysics(),crossAxisCount:2,childAspectRatio:1.65,crossAxisSpacing:10,mainAxisSpacing:10,children:[
        _tile(context,'⚽',s.t('ဘောလုံး','Football'),()=>onGo(1)),
        _tile(context,'🏆',s.t('League အကြီး ၅ ခု','Top 5 Leagues'),()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>TopLeaguesPage(store:s)))),
        _tile(context,'🧾',s.t('ရွေးချယ်မှုများ','My Bet Slip'),()=>onGo(2)),
        _tile(context,'📊',s.t('ရလဒ်များ','Results'),()=>onGo(3)),
      ]),
      const SizedBox(height:18),
      Text(s.t('ထိပ်တန်း League များ','Top Leagues'),style:const TextStyle(fontSize:18,fontWeight:FontWeight.bold)),
      ...s.leagues.take(5).map((l)=>ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.emoji_events,color:green),title:Text(l),trailing:const Icon(Icons.chevron_right),onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>TopLeaguesPage(store:s))))),
    ]);
  }
  Widget _tile(BuildContext c,String emoji,String title,VoidCallback f)=>InkWell(onTap:f,child:Container(decoration:BoxDecoration(color:panel,borderRadius:BorderRadius.circular(16)),child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[Text(emoji,style:const TextStyle(fontSize:25)),const SizedBox(height:5),Text(title,style:const TextStyle(fontWeight:FontWeight.w600),textAlign:TextAlign.center)])));
}

class TopLeaguesPage extends StatelessWidget {
  const TopLeaguesPage({super.key,required this.store}); final AppStore store;
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(store.t('League အကြီး ၅ ခု','Top 5 Leagues'))),body:ListView(padding:const EdgeInsets.all(16),children:store.leagues.take(5).toList().asMap().entries.map((e)=>Card(color:panel,child:ListTile(leading:CircleAvatar(backgroundColor:green,child:Text('${e.key+1}',style:const TextStyle(color:navy,fontWeight:FontWeight.bold))),title:Text(e.value,style:const TextStyle(fontWeight:FontWeight.bold)),subtitle:Text(store.t('ပြိုင်ပွဲစာရင်းကြည့်ရန်','Browse league matches')),trailing:const Icon(Icons.chevron_right)))).toList()));
}

class SportsPage extends StatelessWidget {
  const SportsPage({super.key,required this.store}); final AppStore store;
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Great✅  •  Sports')),body:ListView(padding:const EdgeInsets.all(12),children:[
    Wrap(spacing:8,children:['All','Live','Today','Tomorrow'].map((x)=>Chip(label:Text(x),backgroundColor:panel)).toList()),
    ...store.matches.map((m)=>MatchCard(store:store,match:m)),
  ]));
}
class MatchCard extends StatelessWidget {
  const MatchCard({super.key,required this.store,required this.match}); final AppStore store; final Map<String,dynamic> match;
  @override Widget build(BuildContext context)=>Container(margin:const EdgeInsets.only(bottom:12),padding:const EdgeInsets.all(12),decoration:BoxDecoration(color:panel,borderRadius:BorderRadius.circular(16)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text('★ ${match['league']}',style:const TextStyle(color:green,fontWeight:FontWeight.bold)),
    Text(match['time']??'Upcoming match',style:const TextStyle(color:Colors.white60,fontSize:12)),
    const Divider(color:Colors.white24),
    Row(children:[Expanded(child:Text(match['home'],textAlign:TextAlign.center,style:const TextStyle(fontWeight:FontWeight.bold))),const Text('VS',style:TextStyle(color:green)),Expanded(child:Text(match['away'],textAlign:TextAlign.center,style:const TextStyle(fontWeight:FontWeight.bold)))]),
    const SizedBox(height:10),
    Row(children:[
      Expanded(child:_odd(context,'1','${match['homeOdds']}','${match['home']}')),
      const SizedBox(width:5),Expanded(child:_odd(context,'X','3.40','Draw')),
      const SizedBox(width:5),Expanded(child:_odd(context,'2','${match['awayOdds']}','${match['away']}')),
    ]),
    const SizedBox(height:8),
    Row(children:[Expanded(child:_odd(context,'Over ${match['total']}','${match['over']}','Over ${match['total']}')),const SizedBox(width:8),Expanded(child:_odd(context,'Under ${match['total']}','${match['under']}','Under ${match['total']}'))])
  ]));
  Widget _odd(BuildContext c,String label,String price,String selection)=>InkWell(onTap:(){store.addPick({'match':'${match['home']} vs ${match['away']}','label':selection,'odds':price});ScaffoldMessenger.of(c).showSnackBar(SnackBar(content:Text('Added: $selection')));},child:Container(padding:const EdgeInsets.symmetric(vertical:10,horizontal:4),decoration:BoxDecoration(color:const Color(0xFFEAF0FA),borderRadius:BorderRadius.circular(9)),child:Column(children:[Text(label,style:const TextStyle(color:navy,fontSize:11)),Text(price,style:const TextStyle(color:Color(0xFF008B4A),fontWeight:FontWeight.bold))])));
}

class SlipPage extends StatelessWidget {
  const SlipPage({super.key,required this.store}); final AppStore store;
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(store.t('ရွေးချယ်မှုများ','Bet Slip'))),body:store.slip.isEmpty?Center(child:Text(store.t('ရွေးချယ်ထားသောပွဲ မရှိသေးပါ','No selections yet'))):ListView(padding:const EdgeInsets.all(16),children:[
    ...store.slip.map((p) => Card(
  color: pale,
  child: ListTile(
    title: Text(
      p['match'],
      style: const TextStyle(
        color: navy,
        fontWeight: FontWeight.bold,
      ),
    ),
    subtitle: Text(
      '${p['label']} • Odds ${p['odds']}',
      style: const TextStyle(color: navy),
    ),
    trailing: IconButton(
      icon: const Icon(Icons.close, color: navy),
      onPressed: () {
        store.slip.remove(p);
        store.notifyListeners();
      },
    ),
  ),
)),
    const SizedBox(height:12),Text(store.t('Demo အမှတ်ဖြင့်သာ စမ်းသပ်ပါ။','Demo points only. No real money.')),
    FilledButton(onPressed:store.settleDemo,child:Text(store.t('Demo အဖြစ် အတည်ပြုမည် (+100 pts)','Confirm Demo (+100 pts)')))
  ]));
}
class ResultsPage extends StatelessWidget {
  const ResultsPage({super.key,required this.store}); final AppStore store;
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(store.t('ရလဒ်များ','Results'))),body:Center(child:Text(store.t('Demo ရလဒ်များ မကြာမီ ထည့်သွင်းပါမည်','Demo results will appear here'))));
}
class MorePage extends StatelessWidget {
  const MorePage({super.key,required this.store}); final AppStore store;
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(store.t('ပိုမို','More'))),body:ListView(children:[
    ListTile(leading:const Icon(Icons.person),title:const Text('Great Demo User'),subtitle:const Text('Demo account')),
    ListTile(leading:const Icon(Icons.admin_panel_settings,color:green),title:Text(store.t('Admin Panel','Admin Panel')),subtitle:Text(store.t('ပွဲ၊ League၊ ပုံနှင့် App စာသားများ ပြင်ရန်','Edit leagues, matches, players and settings')),onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>AdminPage(store:store)))),
    SwitchListTile(secondary:const Icon(Icons.language),title:Text(store.t('မြန်မာဘာသာ','English language')),value:store.english,onChanged:(v){store.english=v;store.save();}),
    ListTile(leading:const Icon(Icons.info_outline),title:const Text('About Great✅'),subtitle:const Text('Version 1.0.0 • Demo points only')),
  ]));
}

class AdminPage extends StatefulWidget {
  const AdminPage({super.key,required this.store}); final AppStore store;
  @override State<AdminPage> createState()=>_AdminPageState();
}
class _AdminPageState extends State<AdminPage> {
  final leagueCtrl=TextEditingController(),playerCtrl=TextEditingController(),homeCtrl=TextEditingController(),awayCtrl=TextEditingController();
  @override void dispose(){leagueCtrl.dispose();playerCtrl.dispose();homeCtrl.dispose();awayCtrl.dispose();super.dispose();}
  @override Widget build(BuildContext context){
    final s=widget.store;
    return Scaffold(appBar:AppBar(title:Text(s.t('စီမံခန့်ခွဲရေး','Admin Panel'))),body:ListView(padding:const EdgeInsets.all(16),children:[
      const Text('LEAGUES',style:TextStyle(color:green,fontWeight:FontWeight.bold)),
      ...s.leagues.map((l)=>ListTile(title:Text(l),trailing:IconButton(icon:const Icon(Icons.delete_outline),onPressed:(){s.leagues.remove(l);s.save();setState((){});}))),
      _field(leagueCtrl,s.t('League အသစ်ထည့်ရန်','Add league')),
      FilledButton(onPressed:(){if(leagueCtrl.text.trim().isNotEmpty){s.leagues.add(leagueCtrl.text.trim());leagueCtrl.clear();s.save();setState((){});}},child:Text(s.t('League ထည့်မည်','Add league'))),
      const Divider(height:32),
      const Text('FEATURED PLAYERS',style:TextStyle(color:green,fontWeight:FontWeight.bold)),
      ...s.players.map((p)=>ListTile(title:Text(p),trailing:IconButton(icon:const Icon(Icons.delete_outline),onPressed:(){s.players.remove(p);if(s.players.isEmpty)s.players.add('Great Player');s.playerIndex=0;s.save();setState((){});}))),
      _field(playerCtrl,s.t('ကစားသမားအမည်ထည့်ရန်','Add player name')),
      FilledButton(onPressed:(){if(playerCtrl.text.trim().isNotEmpty){s.players.add(playerCtrl.text.trim());playerCtrl.clear();s.save();setState((){});}},child:Text(s.t('ကစားသမားထည့်မည်','Add player'))),
      const SizedBox(height:12),
      Text(s.t('ပုံပြောင်းချိန်: ${s.rotationMinutes} မိနစ်','Image rotation: ${s.rotationMinutes} minutes')),
      Slider(min:1,max:30,divisions:29,value:s.rotationMinutes.toDouble(),label:'${s.rotationMinutes} min',onChanged:(v){s.rotationMinutes=v.round();s.timer?.cancel();s.timer=Timer.periodic(Duration(minutes:s.rotationMinutes),(_){s.playerIndex=(s.playerIndex+1)%s.players.length;s.notifyListeners();});s.save();setState((){});}),
      const Divider(height:32),
      const Text('MATCHES',style:TextStyle(color:green,fontWeight:FontWeight.bold)),
      ...s.matches.map((m)=>ListTile(title:Text('${m['home']} vs ${m['away']}'),subtitle:Text(m['league']),trailing:IconButton(icon:const Icon(Icons.delete_outline),onPressed:(){s.matches.remove(m);s.save();setState((){});}))),
      _field(homeCtrl,s.t('အိမ်ရှင်အသင်း','Home team')),
      _field(awayCtrl,s.t('ဧည့်သည်အသင်း','Away team')),
      FilledButton(onPressed:(){if(homeCtrl.text.trim().isNotEmpty&&awayCtrl.text.trim().isNotEmpty){s.matches.add({'league':s.leagues.first,'home':homeCtrl.text.trim(),'away':awayCtrl.text.trim(),'handicap':'','homeOdds':'1.90','awayOdds':'1.90','total':'2.5','over':'1.90','under':'1.90'});homeCtrl.clear();awayCtrl.clear();s.save();setState((){});}},child:Text(s.t('Demo ပွဲထည့်မည်','Add demo match'))),
      const SizedBox(height:24),
      const Text('All changes are stored locally on this device. This is a demo app; no real-money deposits or betting.',style:TextStyle(color:Colors.white60,fontSize:12)),
    ]));
  }
  Widget _field(TextEditingController c,String hint)=>Padding(padding:const EdgeInsets.symmetric(vertical:6),child:TextField(controller:c,decoration:InputDecoration(hintText:hint,filled:true,fillColor:panel,border:OutlineInputBorder(borderRadius:BorderRadius.circular(10)))));
}
