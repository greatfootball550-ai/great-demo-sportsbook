'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '../..');
const dart = fs.readFileSync(path.join(root, 'lib/main.dart'), 'utf8');
const rules = fs.readFileSync(path.join(root, 'firestore.rules'), 'utf8');
const settlementBackend = fs.readFileSync(path.join(root, 'functions/index.js'), 'utf8');
const oddsUpdater = fs.readFileSync(path.join(root, 'scripts/update_odds.py'), 'utf8');
const resultPage = fs.readFileSync(path.join(root, 'lib/football_result_page.dart'), 'utf8');
const oddsWorkflow = fs.readFileSync(path.join(root, '.github/workflows/update-odds.yml'), 'utf8');

test('Single and Parley share the legacy layout; Myanmar Style stays separate', () => {
  assert.match(dart, /legacyLayout:\s*widget\.mode == 'Single'\s*\|\|\s*widget\.mode == 'Parley'/);
  assert.match(dart, /if \(legacyLayout\) return _buildLegacyLayout\(context\)/);
  assert.match(dart, /class MyanmarStylePage extends StatefulWidget/);
});

test('one pick per match and six-pick Parley cap are preserved', () => {
  assert.match(dart, /final existing = pickFor\(matchId\)/);
  assert.match(dart, /slip\.removeWhere\(\(p\) => p\['matchId'\] == matchId\)/);
  assert.match(dart, /slipType == 'Parley'[\s\S]{0,120}slip\.length >= 6/);
});

test('Agent accounts are management-only and cannot place football bets', () => {
  assert.match(dart, /if \(appRole == 'agent'\) \{[\s\S]{0,120}Agent အကောင့်တွင် Betting လုပ်ခွင့်မရှိပါ/);
  const start = rules.indexOf('function canPlaceBet()');
  const end = rules.indexOf('function canPlace3DBet()', start);
  const betGate = rules.slice(start, end);
  assert.match(betGate, /profile\.get\('role', ''\) == 'user'/);
  assert.doesNotMatch(betGate, /isAgent\(\)/);
});

test('normal bet submission rejects rapid duplicate taps', () => {
  assert.match(dart, /if \(submittingBet\)/);
  assert.match(dart, /return await _confirmBetInternal\(/);
  assert.match(dart, /finally \{\s*submittingBet = false;/);
});

test('Myanmar Style bet is persisted with a distinct source label', () => {
  assert.match(dart, /sourceMode:\s*'Myanmar Style'/);
  assert.match(dart, /'sourceMode': sourceMode/);
  assert.match(dart, /r\['sourceMode'\] == 'Myanmar Style'[\s\S]{0,80}\? 'Myanmar Style'/);
  assert.match(dart, /'pointsTransactionId': txRef\.id/);
  assert.match(dart, /transaction\.set\(betRef/);
});

test('football bets persist source market line and selected decimal odds for settlement', () => {
  assert.match(dart, /'handicapLine': handicapAvailable \? handicapLine : null/);
  assert.match(dart, /'homeHandicapLine': handicapAvailable \? homeHandicapLine : null/);
  assert.match(dart, /'awayHandicapLine': handicapAvailable \? awayHandicapLine : null/);
  assert.match(dart, /match\['homeHandicapLine'\]/);
  assert.match(dart, /match\['awayHandicapLine'\]/);
  assert.match(dart, /'totalsLine': totalsAvailable \? totalsLine : null/);
  assert.match(dart, /'marketKey': totalsSelection \? 'totals' : 'handicap'/);
  assert.match(dart, /'decimalOdds': selectedDecimalOdds\?\.toString\(\) \?\? ''/);
  assert.match(dart, /'marketKey': p\['marketKey'\]\?\.toString\(\) \?\? ''/);
  assert.match(dart, /'line': \(p\['line'\] as num\?\)\?\.toDouble\(\)/);
  assert.match(dart, /'decimalOdds': \(p\['decimalOdds'\] as num\?\)\?\.toDouble\(\)/);
  assert.match(dart, /marketKey: isTotals \? 'totals' : 'handicap',[\s\S]{0,180}line: \(isTotals \? fixture\['totalsLine'\] : fixture\['handicapLine'\]\)/);
  assert.match(dart, /decimalOdds: decimalOdds\?\.toString\(\) \?\? ''/);
});

test('Myanmar Style shows unavailable markets and places each Handicap or O/U as a Single', () => {
  const start = dart.indexOf('class _MyanmarStylePageState');
  const end = dart.indexOf('class MyAgentPage', start);
  const page = dart.slice(start, end);
  assert.match(page, /final hasHandicap = fixture\['handicapAvailable'\] == true/);
  assert.match(page, /final hasTotals = fixture\['totalsAvailable'\] == true/);
  assert.match(page, /hasHandicap \? fixture\['handicap'\]\.toString\(\) : '----'/);
  assert.match(page, /hasTotals \? fixture\['overUnder'\]\.toString\(\) : 'xxx'/);
  assert.match(page, /\(Over\|Under\)/);
  assert.match(page, /if \(isTotals && fixture\['totalsAvailable'\] != true\) return false/);
  assert.match(page, /if \(!isTotals && fixture\['handicapAvailable'\] != true\) return false/);
  assert.match(page, /store\.setSlipType\('Single'\)/);
  assert.match(page, /marketKey: isTotals \? 'totals' : 'handicap'/);
  assert.match(page, /sourceMode: 'Myanmar Style'/);
  assert.doesNotMatch(page, /setSlipType\('Parley'\)/);
});

test('Legacy Single and Parley cards disable unavailable Handicap markets', () => {
  const start = dart.indexOf('Widget _buildLegacyLayout(BuildContext context)');
  const end = dart.indexOf('Widget _legacyTeamButton(', start);
  const legacy = dart.slice(start, end);
  assert.ok(start >= 0 && end > start, 'legacy fixture card layout exists');
  assert.match(legacy, /if \(totalsSelection && !hasTotals\) return/);
  assert.match(legacy, /if \(!totalsSelection && !hasHandicap\) return/);
  assert.match(legacy, /hasHandicap \? \(\) => choose/);
  assert.match(legacy, /hasTotals \? \(\) => choose\('Over'/);
  assert.match(dart, /VoidCallback\? tap/);
});

test('Spark password recovery uses hashed PIN, private storage and Owner verification', () => {
  assert.match(dart, /recoveryCodeHash/);
  assert.match(dart, /sha256\s*\.convert/);
  assert.match(dart, /collection\('userRecoverySecrets'\)/);
  assert.match(dart, /collection\('passwordRecoveryRequests'\)/);
  assert.match(dart, /'recoveryHash': recoveryCodeHash\(phone, code\)/);
  assert.match(dart, /reauthenticateWithCredential\(credential\)/);
  assert.match(dart, /updatePassword\(next\)/);
  assert.match(dart, /class PasswordRecoveryRequestsPage/);
  assert.match(rules, /match \/userRecoverySecrets\/\{userUid\}/);
  assert.match(rules, /match \/passwordRecoveryRequests\/\{requestId\}/);
  assert.match(rules, /allow create: if !signedIn\(\)/);
  assert.match(rules, /allow read: if isOwner\(\);/);
});

test('3D bet writes bet, counter, balance and ledger atomically', () => {
  const start = dart.indexOf('Future<void> placeBet(Map<String, dynamic> draw)');
  const end = dart.indexOf('\n  }', dart.indexOf("debugPrint('3D bet transaction:", start));
  assert.ok(start >= 0 && end > start, '3D placeBet method exists');
  const method = dart.slice(start, end);
  for (const value of [
    "db.runTransaction",
    "transaction.update(accountRef",
    "transaction.set(counterRef",
    "transaction.set(betRef",
    "transaction.set(txRef",
    "'threeDBetId': betRef.id",
    "'drawId': drawId",
    "'number': number",
  ]) assert.ok(method.includes(value), '3D transaction missing ' + value);
});

test('3D chat history stays in SharedPreferences per user and draw, and expires at Myanmar 10 PM', () => {
  assert.match(dart, /threeDChatHistory_\$\{user\.uid\}_\$drawId/);
  assert.match(dart, /prefs\.setString\(key, jsonEncode\(/);
  assert.match(dart, /prefs\.getString\(key\)/);
  assert.match(dart, /prefs\.remove\(key\)/);
  assert.match(dart, /DateTime\.utc\(year, month, day, 15, 30\)/);
  assert.match(dart, /Map<String, Timer> _historyExpiryTimers/);
  assert.match(dart, /_historyExpiryTimers\[key\] = Timer/);
  assert.doesNotMatch(dart, /collection\('threeDChatHistories'\)/);
  assert.doesNotMatch(rules, /match \/threeDChatHistories\//);
});
test('3D Draw Sync and blocked-number input validate exactly three digits', () => {
  const syncStart = dart.indexOf('Future<void> syncCurrentDraw(String drawId)');
  const syncEnd = dart.indexOf('\n  @override', syncStart);
  const syncMethod = dart.slice(syncStart, syncEnd);
  assert.ok(syncMethod.includes("RegExp(r'^\\d{3}$').hasMatch(number)"));

  const blockStart = dart.indexOf('Future<void> addBlocked()');
  const blockEnd = dart.indexOf('\n  Future<void> showUsers', blockStart);
  const blockMethod = dart.slice(blockStart, blockEnd);
  assert.ok(blockMethod.includes("RegExp(r'^\\d{3}$').hasMatch(n)"));
});
test('3D risk sync persists crash recovery state and blocks Agent changes during sync', () => {
  const syncStart = dart.indexOf('Future<void> syncCurrentDraw(String drawId)');
  const syncEnd = dart.indexOf('\n  @override', syncStart);
  const syncMethod = dart.slice(syncStart, syncEnd);
  assert.ok(syncMethod.includes("'riskSyncInProgress': true"));
  assert.ok(syncMethod.includes("'riskSyncPreviousSalesPaused': pausedStates[entry.key]"));
  assert.ok(syncMethod.includes("'riskSyncDrawId': FieldValue.delete()"));
  assert.ok(syncMethod.includes("'riskSyncPreviousSalesPaused': FieldValue.delete()"));
  assert.ok(rules.includes("resource.data.get('riskSyncInProgress', false) == false"));
});

test('Agent 3D limits, number blocks and exposure pages are wired to Firestore controls', () => {
  assert.match(dart, /threeDAgentControls/);
  assert.match(dart, /threeDAgentNumberCounters/);
  assert.match(dart, /previousAgentStake \+ amount > agentLimit/);
  assert.match(dart, /class ThreeDBetHistoryPage/);
  assert.match(dart, /class ThreeDAgentLimitManagementPage/);
  assert.match(dart, /class ThreeDRiskOverviewPage/);
  assert.match(dart, /class ThreeDAgentExposurePage/);
  assert.match(dart, /bool saving=false,gridMode=true;String sort='amt',filter='amt';int selectedHundred=0/);
  assert.match(dart, /_filter\('Amt ရှိ','amt'\)/);
  assert.match(dart, /GridView\.builder/);
  assert.match(dart, /crossAxisCount:5/);
  assert.match(dart, /ChoiceChip\(label:Text\('\$\{i\}xx'/);
  assert.match(dart, /ThreeDAgentExposurePage\(agentId: uid\)/);
  assert.match(dart, /syncCurrentDraw/);
  assert.match(dart, /initializedDrawId/);
  assert.match(dart, /final amountOrder=\(b\['a'\] as int\)\.compareTo\(a\['a'\] as int\)/);
  assert.match(dart, /amountOrder!=0\?amountOrder:\(a\['n'\] as String\)\.compareTo\(b\['n'\] as String\)/);
  assert.match(rules, /function threeDAgentControlAllows/);
  assert.match(rules, /initializedDrawId/);
  assert.match(rules, /match \/threeDAgentControls\/\{agentUid\}/);
  assert.match(rules, /match \/threeDAgentNumberCounters\/\{counterId\}/);
  const userCounterRules = rules.slice(
    rules.indexOf('match /threeDUserCounters/{counterId}'),
    rules.indexOf('match /threeDAgentNumberCounters/{counterId}'),
  );
  assert.doesNotMatch(userCounterRules, /isAgent\(\) && resource\.data\.agentId/);
});

test('Owner Dashboard and uniform Owner 3D ceiling are connected', () => {
  assert.match(dart, /class OwnerDashboardPage extends StatelessWidget/);
  assert.match(dart, /collection\('userProfiles'\)\.get\(\)/);
  assert.match(dart, /collection\('pointsAccounts'\)\.get\(\)/);
  assert.match(dart, /'singleMin': singleMin/);
  assert.match(dart, /'singleMax': singleMax/);
  assert.match(dart, /'parleyMin': parleyMin/);
  assert.match(dart, /'parleyMax': parleyMax/);
  assert.match(dart, /'threeD': threeD/);
  assert.match(dart, /final agent = agents\.docs\[i\]/);
  assert.match(dart, /'ownerThreeDLimit': threeD/);
  assert.match(dart, /ThreeDAgentLimitManagementPage\(\)/);
});

test('3D User statement is grouped by draw and receives a seven-day expiry after result', () => {
  assert.match(dart, /final grouped = <String, List<QueryDocumentSnapshot/);
  assert.match(dart, /statementExpiresAt/);
  assert.match(dart, /const Duration\(days: 7\)/);
  assert.match(dart, /\.join\('\\n'\)/);
  assert.ok(dart.includes("const Text('***********'"));
  assert.ok(dart.includes("Text('$total PTS'"));
  assert.match(settlementBackend, /statementExpiresAt/);
  assert.match(settlementBackend, /7 \* 24 \* 60 \* 60 \* 1000/);
});

test('FT Result page filters by Myanmar date and accepts nested FT result JSON', () => {
  assert.match(resultPage, /Future<void> chooseDate\(\)/);
  assert.match(resultPage, /where\('matchDate', isEqualTo: selectedDateKey\)/);
  assert.match(resultPage, /'matchDate': _myanmarDate\(kickoff\)/);
  assert.match(resultPage, /where\('matchDate', isNull: true\)/);
  assert.match(resultPage, /_migrateLegacyResultDates\(\)/);
  assert.match(resultPage, /decoded\['response'\]/);
  assert.match(resultPage, /apiHome\['name'\]/);
  assert.match(resultPage, /fullTime\['home'\]/);
  assert.match(resultPage, /'aet', 'pen'/);
  assert.match(resultPage, /Production API Key ကို APK ထဲတွင် မထည့်ပါနှင့်/);
});

test('Owner and Agent Single / Parley limits are uniform and enforced by Firestore', () => {
  assert.match(dart, /class AgentUserLimitManagementPage extends StatefulWidget/);
  assert.match(dart, /collection\('agentUserLimits'\)\.doc\(uid\)\.set/);
  assert.match(dart, /'singleMin': singleMin/);
  assert.match(dart, /'singleMax': singleMax/);
  assert.match(dart, /'parleyMin': parleyMin/);
  assert.match(dart, /'parleyMax': parleyMax/);
  assert.match(dart, /collection\('agentUserLimits'\)\.doc\(assignedAgentId\)\.get/);
  assert.match(dart, /if \(appRole == 'agent'\) \{[\s\S]{0,120}Agent အကောင့်တွင် Betting လုပ်ခွင့်မရှိပါ/);
  assert.match(rules, /match \/agentUserLimits\/\{agentUid\}/);
  assert.match(rules, /function validAgentUserLimitData/);
  assert.match(rules, /function userBetLimitAllows/);
  assert.match(rules, /request\.resource\.data\.betType in \['Single', 'Parley'\]/);
  assert.doesNotMatch(rules, /request\.resource\.data\.minBetLimit\s*>=\s*get\([^\n]+agents/);
  assert.doesNotMatch(dart, /editUserLimits|BET LIMIT/);
  assert.match(dart, /Single \/ Parley Limit: မိမိ Agent အောက်ရှိ User အားလုံးအတွက် တစ်ပြေးညီ သတ်မှတ်ထားသည်/);
});

test('Point History is role-scoped and All shows monthly totals only for Owner and Agent', () => {
  assert.match(dart, /for \(final field in \['userId', 'senderUid', 'receiverUid'\]\)/);
  const historyStart = dart.indexOf('Future<List<Map<String, dynamic>>> loadTransactions()');
  const historyEnd = dart.indexOf('DateTime transactionDate', historyStart);
  const historyLoader = dart.slice(historyStart, historyEnd);
  assert.doesNotMatch(historyLoader, /where\('agentId', isEqualTo: user\.uid\)/);
  assert.match(dart, /if \(AppStore\.instance\.isOwner \|\| appRole == 'agent'\)[\s\S]{0,120}ButtonSegment\(value: 'All'/);
  assert.match(dart, /final showMonthlyTotals = period == 'All'[\s\S]{0,120}viewingAgentHistory/);
  assert.match(dart, /viewingAgentHistory \? 'Point In' : 'Incoming'/);
  assert.match(dart, /viewingAgentHistory \? 'Point Out' : 'Outgoing'/);
  assert.match(dart, /'Sales Points'/);
  assert.match(dart, /'Purchase Points'/);
  assert.match(dart, /if \(appRole == 'user'\)[\s\S]{0,360}Duration\(days: 30\)/);
  assert.match(dart, /canonical ledger remains[\s\S]{0,100}Owner\/Agent/);
});

test('Public Chat UI uses one shared room, last 50 messages, and secure rate-limit transactions', () => {
  assert.match(dart, /class PublicChatPage extends StatefulWidget/);
  assert.match(dart, /collection\('chatMessages'\)/);
  assert.match(dart, /orderBy\('createdAt', descending: true\)\.limit\(50\)/);
  assert.match(dart, /maxLength: 300/);
  assert.match(dart, /db\.runTransaction\(\(transaction\) async/);
  assert.match(dart, /collection\('chatRateLimits'\)/);
  assert.match(dart, /collection\('chatMutes'\)/);
  assert.match(rules, /duration\.value\(5, 's'\)/);
  assert.match(rules, /request\.query\.limit <= 50/);
  assert.match(rules, /allow delete: if isOwner\(\)/);
});

test('Unassigned Users cannot bypass Agent assignment for football betting', () => {
  assert.match(dart, /if \(assignedAgentId\.isEmpty\)/);
  assert.match(dart, /Betting မလုပ်မီ Agent တစ်ဦးနှင့် အရင်ချိတ်ဆက်ရန် လိုအပ်ပါသည်/);
  assert.match(rules, /let rawAgentId = profile == null \? '' : profile\.get\('agentId', ''\)/);
  assert.match(rules, /let agentId = rawAgentId is string \? rawAgentId : ''/);
  assert.match(rules, /let agent = agentId != '' \? get\(agentPath\)\.data : null/);
  assert.doesNotMatch(rules, /myProfile\(\)\.agentId == null \|\| myProfile\(\)\.agentId == ''/);
});

test('Unassigned Users cannot bypass the Owner-to-Agent 3D limit chain', () => {
  assert.match(dart, /if \(!isAgentAccount && assignedAgentId\.isEmpty\)/);
  assert.match(dart, /3D ထိုးရန် Agent တစ်ဦးနှင့် အရင်ချိတ်ဆက်ရန် လိုအပ်ပါသည်/);
  assert.match(rules, /function canPlace3DBet\(\)[\s\S]{0,120}canPlaceBet\(\)/);
  assert.match(rules, /request\.resource\.data\.agentIdAtPlacement == myProfile\(\)\.agentId/);
  assert.doesNotMatch(rules, /return agentId == ''\s*\|\|/);
});

test('User 3D permission is enforced in Firestore for every 3D write', () => {
  assert.match(rules, /function canPlace3DBet\(\)/);
  assert.match(rules, /myProfile\(\)\.get\('is3DEnabled', true\) == true/);
  const threeDBetRules = rules.slice(
    rules.indexOf('match /threeDBets/{betId}'),
    rules.indexOf('match /threeDUserCounters/{counterId}'),
  );
  const threeDUserCounterRules = rules.slice(
    rules.indexOf('match /threeDUserCounters/{counterId}'),
    rules.indexOf('match /footballResults/{matchId}'),
  );
  assert.match(threeDBetRules, /allow create: if canPlace3DBet\(\)/);
  assert.match(threeDUserCounterRules, /allow create: if canPlaceBet\(\)/);
  assert.match(threeDUserCounterRules, /!exists\([\s\S]{0,120}threeDBets/);
  const threeDAgentCounterRules = rules.slice(
    rules.indexOf('match /threeDAgentNumberCounters/{counterId}'),
    rules.indexOf('match /threeDUserCounters/{counterId}'),
  );
  assert.match(threeDAgentCounterRules, /canPlaceBet\(\)/);
  assert.match(threeDAgentCounterRules, /!exists\([\s\S]{0,120}threeDBets/);
  const threeDTransactionRules = rules.slice(
    rules.indexOf("request.resource.data.type == '3dBet'") - 80,
    rules.indexOf("request.resource.data.type == '3dBet'") + 1800,
  );
  assert.match(threeDTransactionRules, /canPlaceBet\(\)/);
  assert.match(rules, /request\.resource\.data\.type == '3dBet'[\s\S]{0,4000}threeDBets/);
});

test('Agent-managed per-user 3D limits are persisted, bounded and enforced at bet time', () => {
  assert.match(dart, /Future<void> editUserThreeDLimit\(/);
  assert.match(dart, /'threeDLimit': limit/);
  assert.match(dart, /'3D LIMIT'/);
  assert.match(dart, /userThreeDLimit = \(userProfileForLimit\['threeDLimit'\] as num\?\)\?\.toInt\(\) \?\? 5000/);
  assert.match(dart, /previousStake \+ amount > userThreeDLimit/);
  assert.match(dart, /!isAgentAccount && userProfileForLimit\['is3DEnabled'\] == false/);
  assert.match(rules, /function threeDUserLimitAllows\(userUid, totalStake\)/);
  assert.match(rules, /request\.resource\.data\.threeDLimit\s*<=\s*get\([\s\S]{0,250}\.data\.threeDLimit/);
  assert.match(rules, /threeDUserLimitAllows\(request\.auth\.uid, request\.resource\.data\.totalStake\)/);
});

test('3D settlement is Owner-only and agent accounts can receive payouts', () => {
  const threeDBetRules = rules.slice(
    rules.indexOf('match /threeDBets/{betId}'),
    rules.indexOf('match /threeDUserCounters/{counterId}'),
  );
  assert.match(threeDBetRules, /allow update: if isOwner\(\);\s+allow delete: if false;/);
  assert.match(rules, /\(resource\.data\.role == 'user' \|\| resource\.data\.role == 'agent'\)[\s\S]{0,180}request\.resource\.data\.role == resource\.data\.role/);
  assert.doesNotMatch(rules, /signedIn\(\)\s*&& request\.resource\.data\.type == '3dPayout'/);
  assert.doesNotMatch(rules, /allow update: if signedIn\(\)\s*&& \(isOwner\(\) \|\| resource\.data\.userId == request\.auth\.uid\)/);
  assert.match(dart, /previousArchive\.data\(\)\?\['settlementStatus'\] != 'complete'/);
});

test('already-settled 3D bets acknowledge jobs without incrementing draw totals twice', () => {
  const settledBranch = settlementBackend.match(
    /if \(bet\.settled === true\) \{([\s\S]*?)\n      \}/,
  );
  assert.ok(settledBranch, 'backend handles bets already settled by the app');
  assert.match(settledBranch[1], /transaction\.update\(jobRef/);
  assert.doesNotMatch(settledBranch[1], /transaction\.update\(drawRef/);
  assert.doesNotMatch(settledBranch[1], /settledBetCount|settlementTotalPayout/);
});

test('3D settlement completion status is consistent between app and backend', () => {
  assert.match(dart, /draw\['settlementStatus'\] == 'completed'/);
  assert.match(dart, /'settlementStatus': 'completed'/);
  assert.match(dart, /previousArchive\.data\(\)\?\['settlementStatus'\] != 'completed'/);
  assert.match(dart, /if \(previousArchive\.data\(\)\?\['settlementStatus'\] != 'completed' &&[\s\S]{0,120}previousArchive\.data\(\)\?\['settlementStatus'\] != 'complete'\)/);
  assert.match(settlementBackend, /settlementStatus:\s*[\s\S]{0,120}\? 'completed'/);
  assert.match(settlementBackend, /\? 'completed'\s*:\s*'processing'/);
});

test('Points debit approval has a Spark client processor and keeps Agent balances private', () => {
  assert.match(dart, /class PointsApprovalPage extends StatelessWidget/);
  assert.match(dart, /'status': approve \? 'approveRequested' : 'rejectRequested'/);
  assert.match(rules, /match \/pointsDebitRequests\/\{requestId\}/);
  assert.match(rules, /request\.resource\.data\.status in \['approveRequested', 'rejectRequested'\]/);
  assert.doesNotMatch(rules, /resource\.data\.role == 'agent',[\s\S]{0,220}myProfile\(\)\.agentId == accountUid/);
  assert.match(settlementBackend, /exports\.processPointsDebitRequest = onDocumentUpdated/);
  assert.match(settlementBackend, /buildDebitSettlement/);
  assert.match(settlementBackend, /status: 'approved'/);
  assert.match(settlementBackend, /status: 'failed'/);
  assert.match(dart, /where\('actorUid', isEqualTo: uid\)[\s\S]{0,180}snapshots\(\)/);
  assert.match(dart, /_processDebitRequest\(request\.id\)/);
  assert.match(dart, /final retryableNetworkFailure = error is FirebaseException/);
  assert.match(dart, /'unavailable'[\s\S]{0,180}'unknown'/);
  assert.match(dart, /if \(retryableNetworkFailure \|\|[\s\S]{0,100}error is! StateError/);
  assert.match(dart, /runTransaction<bool>\(\(transaction\) async/);
  assert.match(dart, /if \(didSettle\) \{/);
  assert.match(dart, /viewingAgentHistory[\s\S]{0,120}User မှ Agent ထံ ရရှိသော Points/);
  assert.match(dart, /Agent မှ နုတ်ယူသွားသော Points/);
  assert.match(rules, /request\.resource\.data\.status == 'approved'/);
  assert.match(rules, /request\.resource\.data\.type == 'agentDebit'/);
});

test('Firestore rules are structurally complete and have one default-deny catch-all', () => {
  assert.equal(rules.split('{').length - rules.split('}').length, 0);
  assert.equal(rules.split('match /{document=**}').length - 1, 1);
  assert.match(rules, /counterId\.matches\('\^' \+ request\.auth\.uid \+ '_\.\*'\)\s*\|\|\s*resource\.data\.uid == request\.auth\.uid/);
  assert.match(rules, /match \/threeDUserCounters\/\{counterId\}/);
  assert.match(rules, /match \/threeDBets\/\{betId\}/);
});


test('Single and Parley persist match linkage, stake, odds metadata and an atomic balance ledger', () => {
  const start = dart.indexOf('Future<bool> _confirmBetInternal(');
  const end = dart.indexOf('\n  void toggleLanguage()', start);
  assert.ok(start >= 0 && end > start, 'normal sportsbook bet transaction exists');
  const method = dart.slice(start, end);

  for (const field of [
    "'matchId': p['matchId']",
    "'team': p['team']",
    "'odds': p['odds']",
    "'type': p['type']",
    "'marketKey': p['marketKey']?.toString() ?? ''",
    "'line': (p['line'] as num?)?.toDouble()",
    "'decimalOdds': (p['decimalOdds'] as num?)?.toDouble()",
    "'stake': stake",
    "'status': 'pending'",
    "'pointsTransactionId': txRef.id",
    "'betRecordId': betRef.id",
  ]) assert.ok(method.includes(field), 'normal bet record/ledger missing ' + field);

  assert.match(method, /transaction\.update\(accountRef,[\s\S]{0,220}'balance': updatedBalance/);
  assert.match(method, /transaction\.set\(betRef,[\s\S]{0,180}'pointsTransactionId': txRef\.id/);
  assert.match(method, /transaction\.set\(txRef,[\s\S]{0,300}'type': 'bet'/);
  assert.match(method, /'amount': stake/);
  assert.match(method, /'balanceBefore': before/);
  assert.match(method, /'balanceAfter': updatedBalance/);
});

// Final APK release gate: all persistence and source-integrity checks passed.

test('Bet History preserves role attribution and displays market and stake details', () => {
  const start = dart.indexOf('class _BetHistoryPageState');
  const end = dart.indexOf('// ADMIN LOGIN', start);
  const history = dart.slice(start, end);
  assert.match(history, /query = query\.where\('agentIdAtPlacement', isEqualTo: user\.uid\)/);
  assert.match(history, /query = query\.where\('userId', isEqualTo: user\.uid\)/);
  assert.match(history, /r\['sourceMode'\] == 'Myanmar Style'/);
  assert.match(history, /r\['agentNameAtPlacement'\]/);
  assert.match(history, /item\['match'\]/);
  assert.match(history, /item\['team'\]/);
  assert.match(history, /item\['odds'\]/);
  assert.match(history, /item\['type'\]/);
  assert.match(history, /item\['line'\]/);
  assert.match(history, /item\['decimalOdds'\]/);
  assert.match(history, /item\['amount'\]/);
  assert.match(history, /r\['stake'\]/);
});

test('Points History shows both before and after balances for each transaction', () => {
  const start = dart.indexOf('class _PointsHistoryPageState');
  const end = dart.indexOf('class ThreeDBetHistoryPage', start);
  const history = dart.slice(start, end);
  assert.match(history, /final balanceBefore = \(\(isSenderTransfer \? item\['senderBefore'\]/);
  assert.match(history, /final balanceAfter = \(\(isSenderTransfer \? item\['senderAfter'\]/);
  assert.match(history, /\$balanceBefore → \$balanceAfter Pts/);
});

test('Points History Today and Monthly periods always use Myanmar UTC+6:30 time', () => {
  const start = dart.indexOf('class _PointsHistoryPageState');
  const end = dart.indexOf('class ThreeDBetHistoryPage', start);
  const history = dart.slice(start, end);
  assert.match(history, /parsed\.toUtc\(\)\.add\(const Duration\(hours: 6, minutes: 30\)\)/);
  assert.match(history, /DateTime\.now\(\)\.toUtc\(\)\.add\(const Duration\(hours: 6, minutes: 30\)\)/);
  assert.match(history, /DateTime\.utc\(now\.year, now\.month, now\.day\)/);
});

test('football settlement payouts are labeled and counted as incoming Points History', () => {
  const start = dart.indexOf('class _PointsHistoryPageState');
  const end = dart.indexOf('class ThreeDBetHistoryPage', start);
  const history = dart.slice(start, end);
  assert.match(history, /case 'footballSettlement': return 'Football Win \/ Refund Points'/);
  assert.match(history, /type == '3dPayout' \|\| type == 'footballSettlement'/);
});

test('football settlement calculator handles Asian quarter-lines, totals, voids and parley multipliers', () => {
  const calculator = fs.readFileSync(path.join(root, 'lib/football_settlement.dart'), 'utf8');
  assert.match(calculator, /_splitAsianLine/);
  assert.match(calculator, /quarter\.abs\(\) % 2 == 1/);
  assert.match(calculator, /market == 'totals'/);
  assert.match(calculator, /market == 'handicap'/);
  assert.match(calculator, /'postponed'/);
  assert.match(calculator, /'final'/);
  assert.match(calculator, /combinedMultiplier \*= multiplier/);
  assert.match(calculator, /status: status/);
  assert.match(calculator, /decimalOdds/);
});


test('External OpenLigaDB match IDs are resolved to sportsbook fixture IDs', () => {
  const page = fs.readFileSync(path.join(root, 'lib/football_result_page.dart'), 'utf8');
  assert.match(page, /fixtureData\.containsKey\(suppliedId\)/);
  assert.match(page, /externalMatchId/);
  assert.match(page, /final suppliedId = \(row\['matchId'\] \?\? ''\)\.toString\(\)/);
  assert.match(page, /အသင်းအမည်နှင့် ပွဲချိန်ကို စစ်ဆေးပါ/);
});

test('OpenLigaDB imports only completed matches and uses the official 90-minute result', () => {
  const page = fs.readFileSync(path.join(root, 'lib/football_result_page.dart'), 'utf8');
  assert.match(page, /matchIsFinished/);
  assert.match(page, /resultTypeKind/);
  assert.match(page, /after90minutes/);
  assert.match(page, /pointsTeam1/);
  assert.match(page, /pointsTeam2/);
  assert.match(page, /matchDateTimeUTC/);
  assert.match(page, /fixtureKickoff\.toUtc\(\)\.difference\(sourceKickoff\.toUtc\(\)\)/);
  assert.match(page, /fc\|afc\|cf\|sc\|ac/);
  assert.match(page, /ပွဲပြီး 90-minute Final Result မတွေ့ပါ/);
});

test('Football Result page supports source API, manual import, owner approval and idempotent Spark settlement', () => {
  const page = fs.readFileSync(path.join(root, 'lib/football_result_page.dart'), 'utf8');
  assert.match(dart, /import 'football_result_page\.dart';/);
  assert.match(dart, /action == 'Result'[\s\S]{0,180}FootballResultPage/);
  assert.match(dart, /Football Result Management[\s\S]{0,220}FootballResultPage/);
  assert.match(page, /HttpClient\(\)/);
  assert.match(page, /uri\.scheme != 'https'/);
  assert.match(page, /HttpHeaders\.authorizationHeader/);
  assert.match(page, /Future<void> importManual\(\)/);
  assert.ok(page.includes('jsonDecode(input)'));
  assert.match(page, /_parseDelimitedLine/);
  assert.ok(page.includes("lines.first.contains('\\t')"));
  assert.match(page, /_resolveFixtureIds/);
  assert.ok(page.includes("collection('odds_matches')"));
  assert.match(page, /homeScore/);
  assert.match(page, /fullTimeScore/);
  assert.match(page, /Score မမှန်ပါ/);
  assert.match(page, /input\.split\(RegExp\(r'\\r\?\\n'\)\)/);
  assert.match(page, /'approved': false/);
  assert.match(page, /'approved': true/);
  assert.match(page, /Future<int> settlePending\(\)/);
  assert.match(page, /where\('status', isEqualTo: 'pending'\)/);
  assert.match(page, /doc\('football_' \+ candidate\.id\)/);
  assert.match(page, /calculateFootballBetSettlement\(bet: bet, resultsByMatchId: byId\)/);
  assert.match(page, /'type': 'footballSettlement'/);
  assert.match(page, /'settlementTransactionId': transactionId/);
  assert.match(page, /if \(!betSnap\.exists \|\| betSnap\.data\(\)\?\['status'\] != 'pending' \|\| ledgerSnap\.exists\) return false/);
  assert.ok(rules.includes('match /footballResults/{matchId}'));
  assert.ok(rules.includes('request.resource.data.approved == false'));
  assert.ok(rules.includes("request.resource.data.type == 'footballSettlement'"));
  assert.ok(rules.includes("transactionId == 'football_' + request.resource.data.betRecordId"));
});


test('role menus, Agent/User betting toggles and Firestore enforcement stay aligned', () => {
  const accountStart = dart.indexOf('class AccountPage');
  const accountEnd = dart.indexOf('// USER MANAGEMENT', accountStart);
  const account = dart.slice(accountStart, accountEnd);
  assert.match(account, /'My Profile'/);
  assert.match(account, /'Change Password'/);
  assert.match(account, /if \(appRole == 'user' \|\| appRole == 'agent'\)[\s\S]{0,350}'Recovery PIN'/);
  assert.match(account, /if \(appRole == 'agent'\)[\s\S]{0,500}'My Users'/);
  assert.match(account, /if \(appRole == 'owner'\)[\s\S]{0,500}'My Agents'/);

  const homeStart = dart.indexOf('class HomePage');
  const homeEnd = dart.indexOf('// ACCOUNT', homeStart);
  const home = dart.slice(homeStart, homeEnd);
  for (const label of ['Single', 'Parley', 'Myanmar Style', 'Result', 'Point Approval', 'Point History']) {
    assert.ok(home.includes("_shortcut(context, '" + label + "'"), 'Missing Home shortcut: ' + label);
  }
  assert.match(home, /_shortcut\(context, '3D Management'/);
  assert.match(home, /_shortcut\(context, 'Owner Dashboard'/);
  assert.match(home, /_shortcut\(context, 'Limit Setting'/);
  assert.match(home, /_shortcut\(context, '3D ဝိုင်းစာရင်း'/);
  assert.match(home, /_shortcut\(context, 'Distribute Points'/);
  assert.match(home, /_shortcut\(context, '3D စာရင်း'/);
  assert.match(home, /_shortcut\(context, 'My Agent'/);

  const userManagementStart = dart.indexOf('class _UserManagementPageState');
  const userManagementEnd = dart.indexOf('// DEMO POINTS MANAGEMENT', userManagementStart);
  const userManagement = dart.slice(userManagementStart, userManagementEnd);
  assert.match(userManagement, /if \(owner\)[\s\S]{0,500}Owner Ban/);
  assert.match(userManagement, /'bettingEnabled': value/);
  assert.match(userManagement, /\.where\('agentId', isEqualTo: user\.uid\)/);
  const profileRulesStart = rules.indexOf('match /userProfiles/{userUid}');
  const profileRulesEnd = rules.indexOf('match /betRecords/{betId}', profileRulesStart);
  const profileRules = rules.slice(profileRulesStart, profileRulesEnd);
  assert.match(profileRules, /isAgent\(\)[\s\S]{0,220}resource\.data\.agentId == request\.auth\.uid[\s\S]{0,320}hasOnly\(\['bettingEnabled', 'updatedAt'\]\)[\s\S]{0,140}request\.resource\.data\.bettingEnabled is bool/);

  const agentRulesStart = rules.indexOf('match /agents/{agentUid}');
  const agentRulesEnd = rules.indexOf('match /threeDAgentControls/{agentUid}', agentRulesStart);
  const agentRules = rules.slice(agentRulesStart, agentRulesEnd);
  assert.match(agentRules, /allow create, update, delete: if isOwner\(\)/);
  assert.match(dart, /agentData\['bettingEnabled'\] == false/);
  assert.match(dart, /linked\?\['bettingEnabled'\] == false/);
  assert.match(dart, /linkedAgent\['bettingEnabled'\] == false/);
});


test('three APK roles use distinct flavors and the same Great Firebase project', () => {
  const firebaseOptions = fs.readFileSync(path.join(root, 'lib/firebase_options.dart'), 'utf8');
  const googleServices = JSON.parse(fs.readFileSync(path.join(root, 'google-services.json'), 'utf8'));
  const workflow = fs.readFileSync(path.join(root, '.github/workflows/build.yml'), 'utf8');

  assert.match(dart, /const appRole = String\.fromEnvironment\('APP_ROLE', defaultValue: 'user'\)/);
  assert.match(dart, /if \(appRole == 'owner'\) return user\.uid == adminUid/);
  assert.match(dart, /if \(appRole == 'agent'\)[\s\S]{0,260}d\.exists && d\.data\(\)\?\['active'\] == true/);
  assert.match(dart, /d\.exists && d\.data\(\)\?\['role'\] == 'user'/);
  assert.match(dart, /const appAccent = appRole == 'owner' \? Color\(0xFFDC2626\) : appRole == 'agent' \? Color\(0xFF2563EB\) : Color\(0xFF08C66A\)/);

  const client = googleServices.client[0];
  assert.equal(googleServices.project_info.project_id, 'great-football-apk');
  assert.equal(client.client_info.mobilesdk_app_id, '1:653583196167:android:d60a1bf3c3feb1b5974aa2');
  assert.equal(client.client_info.android_client_info.package_name, 'com.example.great_demo_sportsbook');
  assert.match(firebaseOptions, /projectId: 'great-football-apk'/);
  assert.match(firebaseOptions, /appId: '1:653583196167:android:d60a1bf3c3feb1b5974aa2'/);

  assert.match(workflow, /create\(\"owner\"\)/);
  assert.match(workflow, /create\(\"agent\"\)/);
  assert.match(workflow, /create\(\"user\"\)/);
  assert.match(workflow, /applicationIdSuffix = \"\.owner\"/);
  assert.match(workflow, /applicationIdSuffix = \"\.agent\"/);
  assert.match(workflow, /applicationIdSuffix = \"\.user\"/);
  assert.match(workflow, /--flavor owner --dart-define=APP_ROLE=owner/);
  assert.match(workflow, /--flavor agent --dart-define=APP_ROLE=agent/);
  assert.match(workflow, /--flavor user --dart-define=APP_ROLE=user/);
});



test('Owner can retry pending football settlements after an approved result', () => {
  const page = fs.readFileSync(path.join(root, 'lib/football_result_page.dart'), 'utf8');
  assert.match(page, /Future<void> retryPendingSettlement\(\)/);
  assert.match(page, /final count = await settlePending\(\)/);
  assert.match(page, /RETRY PENDING SETTLEMENT/);
  assert.match(page, /onPressed: working \? null : retryPendingSettlement/);
});

test('OddsGrid updater uses the Myanmar fixture window, selected leagues and Myanmar odds conversion', () => {
  assert.match(oddsUpdater, /def active_fixture_window/);
  assert.match(oddsUpdater, /timedelta\(hours=18\)/);
  assert.match(oddsUpdater, /kickoff <= datetime\.now\(MYANMAR_TZ\)/);
  assert.match(oddsUpdater, /is_selected_league\(league, league_visibility\)/);
  assert.match(oddsUpdater, /collection\("app_config"\)\.document\("main"\)/);
  assert.match(oddsUpdater, /TARGET_LEAGUES =/);
  assert.match(oddsUpdater, /under_price - over_price/);
  assert.match(oddsWorkflow, /cron: "\*\/15 \* \* \* \*"/);
});


test('Owner Terms updates immediately gate every signed-in session until the current version is accepted', () => {
  assert.ok(dart.includes('class TermsAcceptancePage extends StatelessWidget'));
  assert.ok(dart.includes("'acceptedVersion': version"));
  assert.ok(dart.includes("collection('app_config').doc('main').snapshots()"));
  assert.ok(dart.includes("collection('termsAcceptances').doc(user.uid).snapshots()"));
  assert.ok(dart.includes("acceptedVersion != currentVersion"));
  assert.ok(dart.includes('Future<void> saveTerms() async'));
  assert.ok(dart.includes("'termsVersion': (current + 1).toString()"));
  assert.ok(rules.includes('function hasAcceptedCurrentTerms()'));
  assert.ok(rules.includes('&& hasAcceptedCurrentTerms()'));
  const start = rules.indexOf('match /termsAcceptances/{uid}');
  const end = rules.indexOf('match /odds_matches/{matchId}', start);
  const termsRules = rules.slice(start, end);
  assert.ok(termsRules.includes('request.auth.uid == uid'));
  assert.ok(termsRules.includes("request.resource.data.acceptedAt == request.time"));
  assert.ok(termsRules.includes('allow delete: if false'));
});

test('Agent-created Users must set Recovery PIN after Terms before entering the app', () => {
  assert.match(dart, /collection\('userRecoverySecrets'\)\.doc\(user\.uid\)\.snapshots\(\)/);
  assert.match(dart, /RecoveryCodeSetupPage\(mandatory: true\)/);
  assert.match(dart, /if \(!recoverySnapshot\.data!\.exists\)/);
  assert.match(dart, /Recovery PIN မသတ်မှတ်မချင်း App ကို ဆက်သုံးခြင်းနှင့် Bet လုပ်ခြင်း မပြုနိုင်ပါ/);
  assert.match(dart, /if \(!widget\.mandatory\) Navigator\.pop\(context\)/);
  assert.match(rules, /match \/userRecoverySecrets\/\{userUid\}/);
});

test('Forgot Password shows Owner Team phone contacts for User and Agent', () => {
  assert.ok(dart.includes("import 'package:url_launcher/url_launcher.dart';"));
  assert.ok(dart.includes("if (!registerMode && (appRole == 'user' || appRole == 'agent'))"));
  assert.ok(dart.includes('ownerSupportPhones'));
  assert.ok(dart.includes('launchUrl(uri, mode: LaunchMode.externalApplication)'));
  assert.ok(dart.includes('Future<void> saveSupportPhones()'));
  const configStart = rules.indexOf('match /app_config/{document}');
  const configEnd = rules.indexOf('match /odds_matches/{matchId}', configStart);
  const configRules = rules.slice(configStart, configEnd);
  assert.ok(configRules.includes('allow read: if true'));
  assert.ok(configRules.includes('allow create, update, delete: if isOwner()'));
});

test('manual APK workflow requires an explicit build approval', () => {
  const workflow = fs.readFileSync(path.join(root, '.github/workflows/build.yml'), 'utf8');
  assert.match(workflow, /build_apks:[\s\S]{0,260}default: false/);
  assert.match(workflow, /inputs\.build_apks \|\|/);
});
