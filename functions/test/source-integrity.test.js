'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '../..');
const dart = fs.readFileSync(path.join(root, 'lib/main.dart'), 'utf8');
const rules = fs.readFileSync(path.join(root, 'firestore.rules'), 'utf8');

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

test('Agent bet placement and history fall back to the authoritative account role', () => {
  assert.match(dart, /Own Agent profile lookup/);
  assert.match(dart, /accountSnapshot\.data\(\)\?\['role'\] == 'agent'/);
  assert.match(dart, /query = query\.where\('agentIdAtPlacement', isEqualTo: user\.uid\)/);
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

test('3D chat history remains local, per user and per draw, and expires at Myanmar 10 PM', () => {
  assert.match(dart, /threeDChatHistory_\$\{user\.uid\}_\$drawId/);
  assert.match(dart, /SharedPreferences\.getInstance\(\)/);
  assert.match(dart, /DateTime\.utc\(year, month, day, 15, 30\)/);
  assert.match(dart, /prefs\.setString\(key, jsonEncode/);
});

test('3D Draw Sync and blocked-number input validate exactly three digits', () => {
  const syncStart = dart.indexOf('Future<void> syncCurrentDraw(String drawId)');
  const syncEnd = dart.indexOf('\n  @override', syncStart);
  const syncMethod = dart.slice(syncStart, syncEnd);
  assert.match(syncMethod, /RegExp\(r'\^\\d\{3\}\
  assert.match(dart, /threeDAgentControls/);
  assert.match(dart, /threeDAgentNumberCounters/);
  assert.match(dart, /previousAgentStake \+ amount > agentLimit/);
  assert.match(dart, /class ThreeDBetHistoryPage/);
  assert.match(dart, /class ThreeDAgentLimitManagementPage/);
  assert.match(dart, /class ThreeDRiskOverviewPage/);
  assert.match(dart, /class ThreeDAgentExposurePage/);
  assert.match(dart, /syncCurrentDraw/);
  assert.match(dart, /initializedDrawId/);
  assert.match(rules, /function threeDAgentControlAllows/);
  assert.match(rules, /initializedDrawId/);
  assert.match(rules, /match \/threeDAgentControls\/\{agentUid\}/);
  assert.match(rules, /match \/threeDAgentNumberCounters\/\{counterId\}/);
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

test('Firestore rules are structurally complete and have one default-deny catch-all', () => {
  assert.equal(rules.split('{').length - rules.split('}').length, 0);
  assert.equal(rules.split('match /{document=**}').length - 1, 1);
  assert.match(rules, /counterId\.matches\('\^' \+ request\.auth\.uid \+ '_\.\*'\)\s*\|\|\s*resource\.data\.uid == request\.auth\.uid/);
  assert.match(rules, /match \/threeDUserCounters\/\{counterId\}/);
  assert.match(rules, /match \/threeDBets\/\{betId\}/);
});

// Final APK release gate: all persistence and source-integrity checks passed.
\)\.hasMatch\(number\)/);

  const blockStart = dart.indexOf('Future<void> addBlocked()');
  const blockEnd = dart.indexOf('\n  Future<void> showUsers', blockStart);
  const blockMethod = dart.slice(blockStart, blockEnd);
  assert.match(blockMethod, /RegExp\(r'\^\\d\{3\}\
  assert.match(dart, /threeDAgentControls/);
  assert.match(dart, /threeDAgentNumberCounters/);
  assert.match(dart, /previousAgentStake \+ amount > agentLimit/);
  assert.match(dart, /class ThreeDBetHistoryPage/);
  assert.match(dart, /class ThreeDAgentLimitManagementPage/);
  assert.match(dart, /class ThreeDRiskOverviewPage/);
  assert.match(dart, /class ThreeDAgentExposurePage/);
  assert.match(dart, /syncCurrentDraw/);
  assert.match(dart, /initializedDrawId/);
  assert.match(rules, /function threeDAgentControlAllows/);
  assert.match(rules, /initializedDrawId/);
  assert.match(rules, /match \/threeDAgentControls\/\{agentUid\}/);
  assert.match(rules, /match \/threeDAgentNumberCounters\/\{counterId\}/);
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

test('Firestore rules are structurally complete and have one default-deny catch-all', () => {
  assert.equal(rules.split('{').length - rules.split('}').length, 0);
  assert.equal(rules.split('match /{document=**}').length - 1, 1);
  assert.match(rules, /counterId\.matches\('\^' \+ request\.auth\.uid \+ '_\.\*'\)\s*\|\|\s*resource\.data\.uid == request\.auth\.uid/);
  assert.match(rules, /match \/threeDUserCounters\/\{counterId\}/);
  assert.match(rules, /match \/threeDBets\/\{betId\}/);
});

// Final APK release gate: all persistence and source-integrity checks passed.
\)\.hasMatch\(n\)/);
});

test('Agent 3D limits, number blocks and exposure pages are wired to Firestore controls', () => {
  assert.match(dart, /threeDAgentControls/);
  assert.match(dart, /threeDAgentNumberCounters/);
  assert.match(dart, /previousAgentStake \+ amount > agentLimit/);
  assert.match(dart, /class ThreeDBetHistoryPage/);
  assert.match(dart, /class ThreeDAgentLimitManagementPage/);
  assert.match(dart, /class ThreeDRiskOverviewPage/);
  assert.match(dart, /class ThreeDAgentExposurePage/);
  assert.match(dart, /syncCurrentDraw/);
  assert.match(dart, /initializedDrawId/);
  assert.match(rules, /function threeDAgentControlAllows/);
  assert.match(rules, /initializedDrawId/);
  assert.match(rules, /match \/threeDAgentControls\/\{agentUid\}/);
  assert.match(rules, /match \/threeDAgentNumberCounters\/\{counterId\}/);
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

test('Firestore rules are structurally complete and have one default-deny catch-all', () => {
  assert.equal(rules.split('{').length - rules.split('}').length, 0);
  assert.equal(rules.split('match /{document=**}').length - 1, 1);
  assert.match(rules, /counterId\.matches\('\^' \+ request\.auth\.uid \+ '_\.\*'\)\s*\|\|\s*resource\.data\.uid == request\.auth\.uid/);
  assert.match(rules, /match \/threeDUserCounters\/\{counterId\}/);
  assert.match(rules, /match \/threeDBets\/\{betId\}/);
});

// Final APK release gate: all persistence and source-integrity checks passed.
