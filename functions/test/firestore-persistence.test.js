'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} = require('@firebase/rules-unit-testing');
const {
  doc,
  getDoc,
  setDoc,
  updateDoc,
  deleteDoc,
  writeBatch,
  serverTimestamp,
} = require('firebase/firestore');

const root = path.resolve(__dirname, '../..');
const rules = fs.readFileSync(path.join(root, 'firestore.rules'), 'utf8');
const OWNER_UID = 'hdUBFrU7loZ6Xm9tqven5xq11WD2';

test('Firestore atomically stores 3D and Myanmar bets and restricts payout to Owner', async () => {
  const env = await initializeTestEnvironment({
    projectId: 'demo-great-sportsbook',
    firestore: { rules, host: '127.0.0.1', port: 8080 },
  });

  try {
    await env.clearFirestore();
    await env.withSecurityRulesDisabled(async (context) => {
      const db = context.firestore();
      await setDoc(doc(db, 'app_config', 'main'), {
        termsVersion: '2',
        ownerLimits: {
          singleMin: 5,
          singleMax: 50,
          parleyMin: 5,
          parleyMax: 50,
        },
      });
      for (const uid of ['userA', 'userB', 'userD']) {
        await setDoc(doc(db, 'termsAcceptances', uid), {
          uid,
          acceptedVersion: '2',
          acceptedAt: new Date(),
        });
      }
      await setDoc(doc(db, 'agentUserLimits', 'agentA'), {
        agentUid: 'agentA',
        singleMin: 5,
        singleMax: 50,
        parleyMin: 5,
        parleyMax: 50,
      });
      await setDoc(doc(db, 'agents', 'agentA'), {
        uid: 'agentA',
        name: 'Agent A',
        active: true,
        bettingEnabled: true,
        minLimit: 5,
        maxLimit: 50,
      });
      await setDoc(doc(db, 'agents', 'agentB'), {
        uid: 'agentB',
        name: 'Agent B',
        active: true,
        bettingEnabled: true,
        minLimit: 5,
        maxLimit: 50,
      });
      await setDoc(doc(db, 'betRecords', 'bet-other-agent'), {
        userId: 'userB',
        userName: 'User B',
        agentIdAtPlacement: 'agentB',
        agentNameAtPlacement: 'Agent B',
        betType: 'Single',
        type: 'Single',
        sourceMode: 'Sportsbook',
        stake: 10,
        selections: [],
        status: 'pending',
        createdAt: new Date('2026-12-25T01:00:00Z'),
        pointsTransactionId: 'seed-other-agent',
      });
      await setDoc(doc(db, 'agentCodes', '123456'), {
        uid: 'agentA',
        name: 'Agent A',
        active: true,
        bettingEnabled: true,
        minLimit: 5,
        maxLimit: 50,
      });
      await setDoc(doc(db, 'threeDAgentControls', 'agentA'), {
        agentId: 'agentA',
        ownerThreeDLimit: 100000,
        threeDLimit: 100000,
        initializedDrawId: 'drawUser',
        blockedNumbers: [],
        salesPaused: false,
      });
      await setDoc(doc(db, 'userProfiles', 'userA'), {
        uid: 'userA',
        role: 'user',
        displayName: 'User A',
        isActive: true,
        bettingEnabled: true,
        ownerBanned: false,
        agentId: 'agentA',
        agentName: 'Agent A',
        agentCode: '123456',
        minBetLimit: 5,
        maxBetLimit: 50,
      });
      await setDoc(doc(db, 'pointsAccounts', 'userA'), {
        uid: 'userA',
        role: 'user',
        agentId: 'agentA',
        balance: 100,
        lastTransactionId: 'seed-user',
      });
      await setDoc(doc(db, 'userProfiles', 'userB'), {
        uid: 'userB',
        role: 'user',
        displayName: 'User B',
        isActive: true,
        bettingEnabled: true,
        ownerBanned: false,
        agentId: 'agentA',
        agentName: 'Agent A',
        agentCode: '123456',
        minBetLimit: 5,
        maxBetLimit: 50,
      });
      await setDoc(doc(db, 'pointsAccounts', 'userB'), {
        uid: 'userB',
        role: 'user',
        agentId: 'agentA',
        balance: 100,
        lastTransactionId: 'seed-user-b',
      });
      await setDoc(doc(db, 'userProfiles', 'userC'), {
        uid: 'userC',
        role: 'user',
        displayName: 'Unassigned User',
        isActive: true,
        bettingEnabled: true,
        ownerBanned: false,
        agentId: '',
        agentCode: null,
        minBetLimit: 0,
        maxBetLimit: 0,
      });
      await setDoc(doc(db, 'pointsAccounts', 'userC'), {
        uid: 'userC',
        role: 'user',
        balance: 100,
        lastTransactionId: 'seed-user-c',
      });
      await setDoc(doc(db, 'userProfiles', 'userD'), {
        uid: 'userD',
        role: 'user',
        displayName: '3D Disabled User',
        isActive: true,
        bettingEnabled: true,
        is3DEnabled: false,
        ownerBanned: false,
        agentId: 'agentA',
        agentName: 'Agent A',
        agentCode: '123456',
        minBetLimit: 5,
        maxBetLimit: 50,
      });
      await setDoc(doc(db, 'pointsAccounts', 'userD'), {
        uid: 'userD',
        role: 'user',
        agentId: 'agentA',
        balance: 100,
        lastTransactionId: 'seed-user-d',
      });
      await setDoc(doc(db, 'pointsAccounts', 'agentA'), {
        uid: 'agentA',
        role: 'agent',
        balance: 200,
        lastTransactionId: 'seed-agent',
      });
      await setDoc(doc(db, 'threeDDraws', 'drawUser'), {
        id: 'drawUser',
        drawDate: '2026-12-25',
        isOpen: true,
        winningNumber: '',
        exactMultiplier: 550,
        relatedMultiplier: 10,
      });
      await setDoc(doc(db, 'threeDDraws', 'drawAgent'), {
        id: 'drawAgent',
        drawDate: '2026-12-25',
        isOpen: true,
        winningNumber: '',
        exactMultiplier: 550,
        relatedMultiplier: 10,
      });
    });

    const userDb = env.authenticatedContext('userA').firestore();

    // Agent limits are shared by all assigned Users and bounded by Owner ceilings.
    const agentLimitDb = env.authenticatedContext('agentA').firestore();
    await assertSucceeds(getDoc(doc(userDb, 'agentUserLimits', 'agentA')));
    await assertSucceeds(updateDoc(doc(agentLimitDb, 'agentUserLimits', 'agentA'), {
      singleMin: 10, singleMax: 40, parleyMin: 10, parleyMax: 40,
      updatedAt: serverTimestamp(),
    }));
    await assertFails(updateDoc(doc(agentLimitDb, 'agentUserLimits', 'agentA'), {
      singleMin: 4, updatedAt: serverTimestamp(),
    }));
    await assertFails(updateDoc(doc(agentLimitDb, 'agentUserLimits', 'agentA'), {
      singleMax: 51, updatedAt: serverTimestamp(),
    }));
    await assertFails(updateDoc(doc(agentLimitDb, 'userProfiles', 'userA'), {
      minBetLimit: 4, maxBetLimit: 40, updatedAt: serverTimestamp(),
    }));
    // Restore a shared range for the Single / Parley persistence cases below.
    await assertSucceeds(updateDoc(doc(agentLimitDb, 'agentUserLimits', 'agentA'), {
      singleMin: 5, singleMax: 50, parleyMin: 5, parleyMax: 50,
      updatedAt: serverTimestamp(),
    }));

    // Users may read their assigned Agent's public code/control data, but not the private Agent profile.
    await assertFails(getDoc(doc(userDb, 'agents', 'agentA')));
    await assertSucceeds(getDoc(doc(userDb, 'threeDAgentControls', 'agentA')));

    // One Firestore batch mirrors AppStore.confirmBet for Myanmar Style.
    {
      const batch = writeBatch(userDb);
      batch.update(doc(userDb, 'pointsAccounts', 'userA'), {
        balance: 80,
        updatedAt: serverTimestamp(),
        lastTransactionId: 'tx-myanmar',
      });
      batch.set(doc(userDb, 'betRecords', 'bet-myanmar'), {
        userId: 'userA',
        userName: 'User A',
        betType: 'Single',
        type: 'Single',
        sourceMode: 'Myanmar Style',
        stake: 20,
        agentIdAtPlacement: 'agentA',
        agentNameAtPlacement: 'Agent A',
        selections: [{
          matchId: 'event-1',
          match: 'Home vs Away',
          team: 'Home',
          odds: 'L-50',
          type: 'Handicap',
          amount: 20,
          marketKey: 'handicap',
          line: -0.25,
          decimalOdds: 1.95,
        }],
        status: 'pending',
        createdAt: serverTimestamp(),
        pointsTransactionId: 'tx-myanmar',
      });
      batch.set(doc(userDb, 'pointsTransactions', 'tx-myanmar'), {
        type: 'bet',
        actorUid: 'userA',
        senderUid: 'userA',
        receiverUid: '',
        senderName: 'User A',
        receiverName: '',
        userId: 'userA',
        agentId: 'agentA',
        amount: 20,
        senderBefore: 100,
        senderAfter: 80,
        receiverBefore: 0,
        receiverAfter: 0,
        balanceBefore: 100,
        balanceAfter: 80,
        betType: 'Single',
        sourceMode: 'Myanmar Style',
        selections: [{
          matchId: 'event-1',
          match: 'Home vs Away',
          team: 'Home',
          odds: 'L-50',
          type: 'Handicap',
          amount: 20,
          marketKey: 'handicap',
          line: -0.25,
          decimalOdds: 1.95,
        }],
        betRecordId: 'bet-myanmar',
        createdAt: serverTimestamp(),
      });
      await assertSucceeds(batch.commit());
      const savedMyanmarBet = (await getDoc(doc(userDb, 'betRecords', 'bet-myanmar'))).data();
      const savedMyanmarTx = (await getDoc(doc(userDb, 'pointsTransactions', 'tx-myanmar'))).data();
      assert.equal(savedMyanmarBet.selections[0].marketKey, 'handicap');
      assert.equal(savedMyanmarBet.selections[0].line, -0.25);
      assert.equal(savedMyanmarBet.selections[0].decimalOdds, 1.95);
      assert.equal(savedMyanmarTx.selections[0].decimalOdds, 1.95);

      const agentDbForHistory = env.authenticatedContext('agentA').firestore();
      const otherAgentDb = env.authenticatedContext('agentB').firestore();
      const ownerDbForHistory = env.authenticatedContext(OWNER_UID).firestore();
      await assertSucceeds(getDoc(doc(userDb, 'betRecords', 'bet-myanmar')));
      await assertSucceeds(getDoc(doc(agentDbForHistory, 'betRecords', 'bet-myanmar')));
      await assertFails(getDoc(doc(userDb, 'betRecords', 'bet-other-agent')));
      await assertFails(getDoc(doc(agentDbForHistory, 'betRecords', 'bet-other-agent')));
      await assertSucceeds(getDoc(doc(ownerDbForHistory, 'betRecords', 'bet-other-agent')));
    }

    // Parley uses the same atomic bet-record and points-ledger contract.
    {
      const batch = writeBatch(userDb);
      batch.update(doc(userDb, 'pointsAccounts', 'userA'), {
        balance: 65,
        updatedAt: serverTimestamp(),
        lastTransactionId: 'tx-parley',
      });
      batch.set(doc(userDb, 'betRecords', 'bet-parley'), {
        userId: 'userA',
        userName: 'User A',
        betType: 'Parley',
        type: 'Parley',
        sourceMode: 'Sportsbook',
        stake: 15,
        agentIdAtPlacement: 'agentA',
        agentNameAtPlacement: 'Agent A',
        selections: [
          { matchId: 'event-1', match: 'Home 1 vs Away 1', team: 'Home 1', odds: 'L-50', type: 'Handicap', amount: 15, marketKey: 'handicap', line: -0.25, decimalOdds: 1.95 },
          { matchId: 'event-2', match: 'Home 2 vs Away 2', team: 'Away 2', odds: '1+80', type: 'Handicap', amount: 15, marketKey: 'handicap', line: 0.5, decimalOdds: 2.8 },
          { matchId: 'event-3', match: 'Home 3 vs Away 3', team: 'Over', odds: '2-50', type: 'Over', amount: 15, marketKey: 'totals', line: 2.5, decimalOdds: 1.75 },
        ],
        status: 'pending',
        createdAt: serverTimestamp(),
        pointsTransactionId: 'tx-parley',
      });
      batch.set(doc(userDb, 'pointsTransactions', 'tx-parley'), {
        type: 'bet',
        actorUid: 'userA',
        senderUid: 'userA',
        receiverUid: '',
        senderName: 'User A',
        receiverName: '',
        userId: 'userA',
        agentId: 'agentA',
        amount: 15,
        senderBefore: 80,
        senderAfter: 65,
        receiverBefore: 0,
        receiverAfter: 0,
        balanceBefore: 80,
        balanceAfter: 65,
        betType: 'Parley',
        sourceMode: 'Sportsbook',
        selections: [
          { matchId: 'event-1', match: 'Home 1 vs Away 1', team: 'Home 1', odds: 'L-50', type: 'Handicap', amount: 15, marketKey: 'handicap', line: -0.25, decimalOdds: 1.95 },
          { matchId: 'event-2', match: 'Home 2 vs Away 2', team: 'Away 2', odds: '1+80', type: 'Handicap', amount: 15, marketKey: 'handicap', line: 0.5, decimalOdds: 2.8 },
          { matchId: 'event-3', match: 'Home 3 vs Away 3', team: 'Over', odds: '2-50', type: 'Over', amount: 15, marketKey: 'totals', line: 2.5, decimalOdds: 1.75 },
        ],
        betRecordId: 'bet-parley',
        createdAt: serverTimestamp(),
      });
      await assertSucceeds(batch.commit());
      const savedParleyBet = (await getDoc(doc(userDb, 'betRecords', 'bet-parley'))).data();
      const savedParleyTx = (await getDoc(doc(userDb, 'pointsTransactions', 'tx-parley'))).data();
      assert.equal(savedParleyBet.selections.length, 3);
      assert.equal(savedParleyBet.selections[0].line, -0.25);
      assert.equal(savedParleyBet.selections[1].decimalOdds, 2.8);
      assert.equal(savedParleyBet.selections[2].marketKey, 'totals');
      assert.equal(savedParleyTx.selections[2].decimalOdds, 1.75);
    }

    // One atomic batch mirrors ThreeDDemoPage.placeBet for a User.
    {
      const batch = writeBatch(userDb);
      batch.update(doc(userDb, 'pointsAccounts', 'userA'), {
        balance: 55,
        updatedAt: serverTimestamp(),
        lastTransactionId: 'tx-3d-user',
      });
      batch.set(doc(userDb, 'threeDUserCounters', 'userA_drawUser_027'), {
        uid: 'userA',
        userId: 'userA',
        drawId: 'drawUser',
        number: '027',
        agentId: 'agentA',
        totalStake: 10,
        lastBetId: 'bet-3d-user',
        updatedAt: serverTimestamp(),
      });
      batch.set(doc(userDb, 'threeDAgentNumberCounters', 'agentA_drawUser_027'), {
        agentId: 'agentA',
        drawId: 'drawUser',
        number: '027',
        totalStake: 10,
        lastBetId: 'bet-3d-user',
        lastUserId: 'userA',
        updatedAt: serverTimestamp(),
      });
      batch.set(doc(userDb, 'threeDBets', 'bet-3d-user'), {
        userId: 'userA',
        userName: 'User A',
        agentIdAtPlacement: 'agentA',
        agentNameAtPlacement: 'Agent A',
        drawId: 'drawUser',
        drawDate: '2026-12-25',
        number: '027',
        amount: 10,
        settled: false,
        won: false,
        payout: 0,
        counterId: 'userA_drawUser_027',
        pointsTransactionId: 'tx-3d-user',
        createdAt: serverTimestamp(),
      });
      batch.set(doc(userDb, 'pointsTransactions', 'tx-3d-user'), {
        type: '3dBet',
        actorUid: 'userA',
        senderUid: 'userA',
        receiverUid: '',
        senderName: 'User A',
        receiverName: '',
        userId: 'userA',
        agentId: 'agentA',
        amount: 10,
        senderBefore: 65,
        senderAfter: 55,
        receiverBefore: 0,
        receiverAfter: 0,
        balanceBefore: 65,
        balanceAfter: 55,
        drawId: 'drawUser',
        threeDBetId: 'bet-3d-user',
        counterId: 'userA_drawUser_027',
        number: '027',
        createdAt: serverTimestamp(),
      });
      await assertSucceeds(batch.commit());
    }

    // Reusing the same number updates its per-draw counter atomically.
    {
      const batch = writeBatch(userDb);
      batch.update(doc(userDb, 'pointsAccounts', 'userA'), {
        balance: 50,
        updatedAt: serverTimestamp(),
        lastTransactionId: 'tx-3d-user-2',
      });
      batch.update(doc(userDb, 'threeDUserCounters', 'userA_drawUser_027'), {
        totalStake: 15,
        lastBetId: 'bet-3d-user-2',
        updatedAt: serverTimestamp(),
      });
      batch.update(doc(userDb, 'threeDAgentNumberCounters', 'agentA_drawUser_027'), {
        totalStake: 15,
        lastBetId: 'bet-3d-user-2',
        lastUserId: 'userA',
        updatedAt: serverTimestamp(),
      });
      batch.set(doc(userDb, 'threeDBets', 'bet-3d-user-2'), {
        userId: 'userA',
        userName: 'User A',
        agentIdAtPlacement: 'agentA',
        agentNameAtPlacement: 'Agent A',
        drawId: 'drawUser',
        drawDate: '2026-12-25',
        number: '027',
        amount: 5,
        settled: false,
        won: false,
        payout: 0,
        counterId: 'userA_drawUser_027',
        pointsTransactionId: 'tx-3d-user-2',
        createdAt: serverTimestamp(),
      });
      batch.set(doc(userDb, 'pointsTransactions', 'tx-3d-user-2'), {
        type: '3dBet',
        actorUid: 'userA',
        senderUid: 'userA',
        receiverUid: '',
        senderName: 'User A',
        receiverName: '',
        userId: 'userA',
        agentId: 'agentA',
        amount: 5,
        senderBefore: 55,
        senderAfter: 50,
        receiverBefore: 0,
        receiverAfter: 0,
        balanceBefore: 55,
        balanceAfter: 50,
        drawId: 'drawUser',
        threeDBetId: 'bet-3d-user-2',
        counterId: 'userA_drawUser_027',
        number: '027',
        createdAt: serverTimestamp(),
      });
      await assertSucceeds(batch.commit());
    }

    // Agent-disabled 3D permission is enforced by Firestore, not only the UI.
    {
      const disabledDb = env.authenticatedContext('userD').firestore();
      await assertFails(setDoc(doc(disabledDb, 'threeDBets', 'bet-3d-disabled'), {
        userId: 'userD',
        userName: '3D Disabled User',
        agentIdAtPlacement: 'agentA',
        agentNameAtPlacement: 'Agent A',
        drawId: 'drawUser',
        drawDate: '2026-12-25',
        number: '444',
        amount: 5,
        settled: false,
        won: false,
        payout: 0,
        counterId: 'userD_drawUser_444',
        pointsTransactionId: 'tx-3d-disabled',
        createdAt: serverTimestamp(),
      }));
    }

    // An unassigned User must not bypass the Owner -> Agent -> User 3D limit chain.
    {
      const unassignedDb = env.authenticatedContext('userC').firestore();
      const batch = writeBatch(unassignedDb);
      batch.update(doc(unassignedDb, 'pointsAccounts', 'userC'), {
        balance: 95,
        updatedAt: serverTimestamp(),
        lastTransactionId: 'tx-3d-unassigned',
      });
      batch.set(doc(unassignedDb, 'threeDUserCounters', 'userC_drawUser_111'), {
        uid: 'userC',
        userId: 'userC',
        drawId: 'drawUser',
        number: '111',
        totalStake: 5,
        lastBetId: 'bet-3d-unassigned',
        updatedAt: serverTimestamp(),
      });
      batch.set(doc(unassignedDb, 'threeDBets', 'bet-3d-unassigned'), {
        userId: 'userC',
        userName: 'Unassigned User',
        agentIdAtPlacement: '',
        agentNameAtPlacement: '',
        drawId: 'drawUser',
        drawDate: '2026-12-25',
        number: '111',
        amount: 5,
        settled: false,
        won: false,
        payout: 0,
        counterId: 'userC_drawUser_111',
        pointsTransactionId: 'tx-3d-unassigned',
        createdAt: serverTimestamp(),
      });
      batch.set(doc(unassignedDb, 'pointsTransactions', 'tx-3d-unassigned'), {
        type: '3dBet',
        actorUid: 'userC',
        senderUid: 'userC',
        receiverUid: '',
        senderName: 'Unassigned User',
        receiverName: '',
        userId: 'userC',
        agentId: '',
        amount: 5,
        senderBefore: 100,
        senderAfter: 95,
        receiverBefore: 0,
        receiverAfter: 0,
        balanceBefore: 100,
        balanceAfter: 95,
        drawId: 'drawUser',
        threeDBetId: 'bet-3d-unassigned',
        counterId: 'userC_drawUser_111',
        number: '111',
        createdAt: serverTimestamp(),
      });
      await assertFails(batch.commit());

      // The same unassigned account must also be blocked from football Single/Parley.
      const footballBatch = writeBatch(unassignedDb);
      footballBatch.update(doc(unassignedDb, 'pointsAccounts', 'userC'), {
        balance: 90,
        updatedAt: serverTimestamp(),
        lastTransactionId: 'tx-football-unassigned',
      });
      footballBatch.set(doc(unassignedDb, 'betRecords', 'bet-football-unassigned'), {
        userId: 'userC',
        userName: 'Unassigned User',
        betType: 'Single',
        type: 'Single',
        sourceMode: 'Sportsbook',
        stake: 10,
        agentIdAtPlacement: '',
        agentNameAtPlacement: '',
        selections: [{
          matchId: 'event-unassigned',
          match: 'Home vs Away',
          team: 'Home',
          odds: 'L-50',
          type: 'Handicap',
          amount: 10,
          marketKey: 'handicap',
          line: 0,
          decimalOdds: 1.95,
        }],
        status: 'pending',
        pointsTransactionId: 'tx-football-unassigned',
        createdAt: serverTimestamp(),
      });
      footballBatch.set(doc(unassignedDb, 'pointsTransactions', 'tx-football-unassigned'), {
        type: 'bet',
        actorUid: 'userC',
        senderUid: 'userC',
        receiverUid: '',
        senderName: 'Unassigned User',
        receiverName: '',
        userId: 'userC',
        agentId: '',
        amount: 10,
        senderBefore: 100,
        senderAfter: 90,
        receiverBefore: 0,
        receiverAfter: 0,
        balanceBefore: 100,
        balanceAfter: 90,
        betType: 'Single',
        sourceMode: 'Sportsbook',
        betRecordId: 'bet-football-unassigned',
        createdAt: serverTimestamp(),
      });
      await assertFails(footballBatch.commit());
    }

    await assertSucceeds(getDoc(doc(userDb, 'betRecords', 'bet-myanmar')));
    await assertSucceeds(getDoc(doc(userDb, 'threeDBets', 'bet-3d-user')));

    // The assigned Agent can read the User's saved bet records.
    const agentDb = env.authenticatedContext('agentA').firestore();
    await assertSucceeds(getDoc(doc(userDb, 'threeDAgentControls', 'agentA')));
    await assertSucceeds(getDoc(doc(userDb, 'threeDAgentNumberCounters', 'agentA_drawUser_000')));
    await assertSucceeds(getDoc(doc(agentDb, 'threeDAgentControls', 'agentA')));
    await assertSucceeds(getDoc(doc(agentDb, 'threeDAgentNumberCounters', 'agentA_drawAgent_000')));
    // Agent sees bets tied to their Agent ID, but not the User's cross-Agent aggregate counter.
    await assertFails(getDoc(doc(agentDb, 'threeDUserCounters', 'userA_drawUser_027')));
    await assertSucceeds(getDoc(doc(agentDb, 'betRecords', 'bet-myanmar')));
    await assertSucceeds(getDoc(doc(agentDb, 'betRecords', 'bet-parley')));
    await assertSucceeds(getDoc(doc(agentDb, 'threeDBets', 'bet-3d-user')));

    // User-side payout/settlement is forbidden.
    await assertFails(updateDoc(doc(userDb, 'threeDBets', 'bet-3d-user'), {
      settled: true,
      won: true,
      winningNumber: '027',
      payout: 5500,
      payoutMultiplier: 550,
      settlementTransactionId: 'self-payout',
    }));
    await assertFails(updateDoc(doc(userDb, 'pointsAccounts', 'userA'), {
      balance: 5570,
      lastTransactionId: 'self-payout',
    }));

    // Owner closes the draw and settles the winning User bet in one transaction.
    const ownerDb = env.authenticatedContext(OWNER_UID).firestore();
    // Agent may lower their own limit, but cannot exceed the Owner ceiling.
    await assertFails(updateDoc(doc(agentDb, 'threeDAgentControls', 'agentA'), {
      threeDLimit: 100001, updatedAt: serverTimestamp(),
    }));
    await assertSucceeds(updateDoc(doc(agentDb, 'threeDAgentControls', 'agentA'), {
      threeDLimit: 50000, updatedAt: serverTimestamp(),
    }));
    await assertSucceeds(updateDoc(doc(agentDb, 'threeDAgentControls', 'agentA'), {
      threeDLimit: 100000, updatedAt: serverTimestamp(),
    }));

    const rejected3dBet = async (number, betId, txId, currentStake) => {
      const batch = writeBatch(userDb);
      const amount = 1;
      const userCounterId = 'userA_drawUser_' + number;
      const agentCounterId = 'agentA_drawUser_' + number;
      const nextStake = currentStake + amount;
      batch.update(doc(userDb, 'pointsAccounts', 'userA'), {
        balance: 49, updatedAt: serverTimestamp(), lastTransactionId: txId,
      });
      if (currentStake > 0) {
        batch.update(doc(userDb, 'threeDUserCounters', userCounterId), {
          totalStake: nextStake, lastBetId: betId, updatedAt: serverTimestamp(),
        });
        batch.update(doc(userDb, 'threeDAgentNumberCounters', agentCounterId), {
          totalStake: nextStake, lastBetId: betId, lastUserId: 'userA', updatedAt: serverTimestamp(),
        });
      } else {
        batch.set(doc(userDb, 'threeDUserCounters', userCounterId), {
          uid: 'userA', userId: 'userA', drawId: 'drawUser', number,
          agentId: 'agentA', totalStake: nextStake, lastBetId: betId, updatedAt: serverTimestamp(),
        });
        batch.set(doc(userDb, 'threeDAgentNumberCounters', agentCounterId), {
          agentId: 'agentA', drawId: 'drawUser', number, totalStake: nextStake,
          lastBetId: betId, lastUserId: 'userA', updatedAt: serverTimestamp(),
        });
      }
      batch.set(doc(userDb, 'threeDBets', betId), {
        userId: 'userA', userName: 'User A', agentIdAtPlacement: 'agentA',
        agentNameAtPlacement: 'Agent A', drawId: 'drawUser', drawDate: '2026-12-25',
        number, amount, settled: false, won: false, payout: 0,
        counterId: userCounterId, pointsTransactionId: txId, createdAt: serverTimestamp(),
      });
      batch.set(doc(userDb, 'pointsTransactions', txId), {
        type: '3dBet', actorUid: 'userA', senderUid: 'userA', receiverUid: '',
        senderName: 'User A', receiverName: '', userId: 'userA', agentId: 'agentA',
        amount, senderBefore: 50, senderAfter: 49, receiverBefore: 0, receiverAfter: 0,
        balanceBefore: 50, balanceAfter: 49, drawId: 'drawUser',
        threeDBetId: betId, counterId: userCounterId, number, createdAt: serverTimestamp(),
      });
      await assertFails(batch.commit());
    };

    // Agent may set a separate per-number 3D cap for each assigned User,
    // but cannot exceed the Agent's own ceiling or change another Agent's User.
    await assertSucceeds(updateDoc(doc(agentDb, 'userProfiles', 'userA'), {
      threeDLimit: 15, updatedAt: serverTimestamp(),
    }));
    await assertFails(updateDoc(doc(userDb, 'userProfiles', 'userA'), {
      threeDLimit: 5000, updatedAt: serverTimestamp(),
    }));
    await assertFails(updateDoc(doc(agentDb, 'userProfiles', 'userA'), {
      threeDLimit: 100001, updatedAt: serverTimestamp(),
    }));
    // User's 16th point on this number is blocked by their own 15-point cap,
    // even while the Agent-wide limit is still 100,000.
    await rejected3dBet('027', 'bet-over-user-3d-limit', 'tx-over-user-3d-limit', 15);
    await assertSucceeds(updateDoc(doc(agentDb, 'userProfiles', 'userA'), {
      threeDLimit: 5000, updatedAt: serverTimestamp(),
    }));
    // The User cap is also bounded by the Agent's current 3D limit.
    await assertSucceeds(updateDoc(doc(ownerDb, 'threeDAgentControls', 'agentA'), {
      threeDLimit: 10,
    }));
    await assertFails(updateDoc(doc(agentDb, 'userProfiles', 'userA'), {
      threeDLimit: 11, updatedAt: serverTimestamp(),
    }));
    await assertSucceeds(updateDoc(doc(agentDb, 'userProfiles', 'userA'), {
      threeDLimit: 10, updatedAt: serverTimestamp(),
    }));
    await assertSucceeds(updateDoc(doc(ownerDb, 'threeDAgentControls', 'agentA'), {
      threeDLimit: 100000,
    }));
    await assertSucceeds(updateDoc(doc(agentDb, 'userProfiles', 'userA'), {
      threeDLimit: 5000, updatedAt: serverTimestamp(),
    }));

    // A 16th point is rejected when the Agent's per-number cap is 15.
    await assertSucceeds(updateDoc(doc(ownerDb, 'threeDAgentControls', 'agentA'), { threeDLimit: 15 }));
    await rejected3dBet('027', 'bet-over-agent-limit', 'tx-over-agent-limit', 15);

    // Agent-blocked numbers and Agent-wide temporary sales hold reject new bets.
    await assertSucceeds(updateDoc(doc(ownerDb, 'threeDAgentControls', 'agentA'), {
      threeDLimit: 100000, blockedNumbers: ['111'],
    }));
    await rejected3dBet('111', 'bet-blocked-number', 'tx-blocked-number', 0);
    await assertSucceeds(updateDoc(doc(ownerDb, 'threeDAgentControls', 'agentA'), {
      blockedNumbers: [], salesPaused: true,
    }));
    await rejected3dBet('222', 'bet-agent-sales-paused', 'tx-agent-sales-paused', 0);
    // An interrupted Owner risk sync keeps Agents from manually removing the hold.
    await assertSucceeds(updateDoc(doc(ownerDb, 'threeDAgentControls', 'agentA'), {
      riskSyncInProgress: true,
      riskSyncDrawId: 'drawUser',
      riskSyncPreviousSalesPaused: false,
      salesPaused: true,
    }));
    await assertFails(updateDoc(doc(agentDb, 'threeDAgentControls', 'agentA'), {
      salesPaused: false, updatedAt: serverTimestamp(),
    }));
    await assertSucceeds(updateDoc(doc(ownerDb, 'threeDAgentControls', 'agentA'), {
      riskSyncInProgress: false,
      salesPaused: false,
    }));
    await assertSucceeds(updateDoc(doc(ownerDb, 'threeDAgentControls', 'agentA'), { initializedDrawId: 'previousDraw' }));
    await rejected3dBet('333', 'bet-unsynced-draw', 'tx-unsynced-draw', 0);
    await assertSucceeds(updateDoc(doc(ownerDb, 'threeDAgentControls', 'agentA'), { initializedDrawId: 'drawUser' }));

    // A second User under the same Agent must increase the shared per-number
    // Agent counter, not create an isolated per-User exposure total.
    {
      const userBDb = env.authenticatedContext('userB').firestore();
      const batch = writeBatch(userBDb);
      batch.update(doc(userBDb, 'pointsAccounts', 'userB'), {
        balance: 95,
        updatedAt: serverTimestamp(),
        lastTransactionId: 'tx-3d-user-b',
      });
      batch.set(doc(userBDb, 'threeDUserCounters', 'userB_drawUser_027'), {
        uid: 'userB',
        userId: 'userB',
        drawId: 'drawUser',
        number: '027',
        agentId: 'agentA',
        totalStake: 5,
        lastBetId: 'bet-3d-user-b',
        updatedAt: serverTimestamp(),
      });
      batch.update(doc(userBDb, 'threeDAgentNumberCounters', 'agentA_drawUser_027'), {
        totalStake: 20,
        lastBetId: 'bet-3d-user-b',
        lastUserId: 'userB',
        updatedAt: serverTimestamp(),
      });
      batch.set(doc(userBDb, 'threeDBets', 'bet-3d-user-b'), {
        userId: 'userB',
        userName: 'User B',
        agentIdAtPlacement: 'agentA',
        agentNameAtPlacement: 'Agent A',
        drawId: 'drawUser',
        drawDate: '2026-12-25',
        number: '027',
        amount: 5,
        settled: false,
        won: false,
        payout: 0,
        counterId: 'userB_drawUser_027',
        pointsTransactionId: 'tx-3d-user-b',
        createdAt: serverTimestamp(),
      });
      batch.set(doc(userBDb, 'pointsTransactions', 'tx-3d-user-b'), {
        type: '3dBet',
        actorUid: 'userB',
        senderUid: 'userB',
        receiverUid: '',
        senderName: 'User B',
        receiverName: '',
        userId: 'userB',
        agentId: 'agentA',
        amount: 5,
        senderBefore: 100,
        senderAfter: 95,
        receiverBefore: 0,
        receiverAfter: 0,
        balanceBefore: 100,
        balanceAfter: 95,
        drawId: 'drawUser',
        threeDBetId: 'bet-3d-user-b',
        counterId: 'userB_drawUser_027',
        number: '027',
        createdAt: serverTimestamp(),
      });
      await assertSucceeds(batch.commit());
      const agentDb = env.authenticatedContext('agentA').firestore();
      const sharedCounter = await getDoc(doc(agentDb, 'threeDAgentNumberCounters', 'agentA_drawUser_027'));
      assert.equal(sharedCounter.data().totalStake, 20);

      // A previously committed bet ID cannot be replayed to inflate either counter.
      const replayDb = env.authenticatedContext('userB').firestore();
      const replayAgentCounter = writeBatch(replayDb);
      replayAgentCounter.update(doc(replayDb, 'threeDAgentNumberCounters', 'agentA_drawUser_027'), {
        totalStake: 25,
        lastBetId: 'bet-3d-user-b',
        lastUserId: 'userB',
        updatedAt: serverTimestamp(),
      });
      await assertFails(replayAgentCounter.commit());

      const replayUserCounter = writeBatch(replayDb);
      replayUserCounter.update(doc(replayDb, 'threeDUserCounters', 'userB_drawUser_027'), {
        totalStake: 10,
        lastBetId: 'bet-3d-user-b',
        updatedAt: serverTimestamp(),
      });
      await assertFails(replayUserCounter.commit());
    }

    await assertSucceeds(updateDoc(doc(ownerDb, 'threeDDraws', 'drawUser'), {
      isOpen: false,
      winningNumber: '027',
      permutationNumbers: [],
      adjacentNumbers: [],
    }));
    {
      const batch = writeBatch(ownerDb);
      batch.update(doc(ownerDb, 'pointsAccounts', 'userA'), {
        balance: 5550,
        updatedAt: serverTimestamp(),
        lastTransactionId: 'payout-user',
      });
      batch.update(doc(ownerDb, 'threeDBets', 'bet-3d-user'), {
        settled: true,
        won: true,
        winningNumber: '027',
        payout: 5500,
        payoutMultiplier: 550,
        settledAt: serverTimestamp(),
        settlementTransactionId: 'payout-user',
      });
      batch.set(doc(ownerDb, 'pointsTransactions', 'payout-user'), {
        type: '3dPayout',
        actorUid: OWNER_UID,
        senderUid: '',
        receiverUid: 'userA',
        senderName: '3D Demo',
        receiverName: 'Account',
        userName: 'User A',
        userId: 'userA',
        agentId: 'agentA',
        amount: 5500,
        senderBefore: 0,
        senderAfter: 0,
        receiverBefore: 50,
        receiverAfter: 5550,
        balanceBefore: 50,
        balanceAfter: 5550,
        drawId: 'drawUser',
        threeDBetId: 'bet-3d-user',
        number: '027',
        payoutMultiplier: 550,
        createdAt: serverTimestamp(),
      });
      await assertSucceeds(batch.commit());
    }
    {
      const batch = writeBatch(ownerDb);
      batch.update(doc(ownerDb, 'pointsAccounts', 'userA'), {
        balance: 8300,
        updatedAt: serverTimestamp(),
        lastTransactionId: 'payout-user-2',
      });
      batch.update(doc(ownerDb, 'threeDBets', 'bet-3d-user-2'), {
        settled: true,
        won: true,
        winningNumber: '027',
        payout: 2750,
        payoutMultiplier: 550,
        settledAt: serverTimestamp(),
        settlementTransactionId: 'payout-user-2',
      });
      batch.set(doc(ownerDb, 'pointsTransactions', 'payout-user-2'), {
        type: '3dPayout',
        actorUid: OWNER_UID,
        senderUid: '',
        receiverUid: 'userA',
        senderName: '3D Demo',
        receiverName: 'Account',
        userName: 'User A',
        userId: 'userA',
        agentId: 'agentA',
        amount: 2750,
        senderBefore: 0,
        senderAfter: 0,
        receiverBefore: 5550,
        receiverAfter: 8300,
        balanceBefore: 5550,
        balanceAfter: 8300,
        drawId: 'drawUser',
        threeDBetId: 'bet-3d-user-2',
        number: '027',
        payoutMultiplier: 550,
        createdAt: serverTimestamp(),
      });
      await assertSucceeds(batch.commit());
    }

    // Agent accounts are management-only and cannot place 3D bets.
    await assertFails(setDoc(doc(agentDb, 'threeDBets', 'agent-must-not-bet'), {
      userId: 'agentA',
      userName: 'Agent A',
      agentIdAtPlacement: 'agentA',
      agentNameAtPlacement: 'Agent A',
      drawId: 'drawAgent',
      drawDate: '2026-12-25',
      number: '999',
      amount: 5,
      settled: false,
      won: false,
      payout: 0,
      counterId: 'agentA_drawAgent_999',
      pointsTransactionId: 'agent-not-allowed',
      createdAt: serverTimestamp(),
    }));

    await assertFails(setDoc(doc(agentDb, 'betRecords', 'agent-single-must-not-bet'), {
      userId: 'agentA',
      userName: 'Agent A',
      agentIdAtPlacement: 'agentA',
      agentNameAtPlacement: 'Agent A',
      betType: 'Single',
      type: 'Single',
      stake: 10,
      selections: [],
      status: 'pending',
      createdAt: serverTimestamp(),
      pointsTransactionId: 'agent-single-not-allowed',
    }));

    // Owner reductions apply immediately to already-saved Agent ranges.
    await assertSucceeds(updateDoc(doc(ownerDb, 'app_config', 'main'), {
      ownerLimits: {
        singleMin: 5, singleMax: 25, parleyMin: 5, parleyMax: 50,
      },
    }));
    await assertFails(setDoc(doc(userDb, 'betRecords', 'bet-over-new-owner-ceiling'), {
      userId: 'userA',
      agentIdAtPlacement: 'agentA',
      agentNameAtPlacement: 'Agent A',
      betType: 'Single',
      type: 'Single',
      stake: 30,
      selections: [],
      status: 'pending',
      createdAt: serverTimestamp(),
      pointsTransactionId: 'tx-over-new-owner-ceiling',
    }));

    // Publishing a new Terms version immediately invalidates the old acceptance in Rules.
    await assertSucceeds(updateDoc(doc(ownerDb, 'app_config', 'main'), {
      termsVersion: '3',
    }));
    await assertFails(setDoc(doc(userDb, 'betRecords', 'bet-old-terms'), {
      userId: 'userA',
      agentIdAtPlacement: 'agentA',
      agentNameAtPlacement: 'Agent A',
      betType: 'Single',
      type: 'Single',
      stake: 20,
      selections: [],
      status: 'pending',
      createdAt: serverTimestamp(),
      pointsTransactionId: 'tx-old-terms',
    }));

    // A User cannot read the assigned Agent's private balance document.
    await assertFails(getDoc(doc(userDb, 'pointsAccounts', 'agentA')));

    // Owner debit is only a request until the Agent submits a decision.
    await assertSucceeds(setDoc(doc(ownerDb, 'pointsDebitRequests', 'owner-debit-request'), {
      requestId: 'owner-debit-request', requestType: 'ownerDebit', actorUid: OWNER_UID,
      actorName: 'Owner', receiverUid: 'agentA', receiverName: 'Agent A',
      sourceUid: 'agentA', creditedUid: '', userId: 'agentA', agentId: 'agentA',
      amount: 50, status: 'pending', createdAt: serverTimestamp(),
    }));
    assert.equal((await getDoc(doc(ownerDb, 'pointsAccounts', 'agentA'))).data().balance, 200);
    await assertFails(updateDoc(doc(ownerDb, 'pointsDebitRequests', 'owner-debit-request'), {
      status: 'approved', resolvedAt: serverTimestamp(), resolvedByUid: OWNER_UID,
    }));
    await assertSucceeds(updateDoc(doc(agentDb, 'pointsDebitRequests', 'owner-debit-request'), {
      status: 'approveRequested', requestedAt: serverTimestamp(), resolvedByUid: 'agentA',
    }));
    await assertFails(updateDoc(doc(agentDb, 'pointsAccounts', 'agentA'), {
      balance: 150, updatedAt: serverTimestamp(), lastTransactionId: 'forged-owner-debit',
    }));
    await assertFails(setDoc(doc(agentDb, 'pointsTransactions', 'forged-owner-debit'), {
      type: 'ownerDebit', actorUid: 'agentA', senderUid: OWNER_UID, senderName: 'Owner',
      receiverUid: 'agentA', receiverName: 'Agent A', userId: 'agentA', agentId: 'agentA',
      amount: 50, senderBefore: 0, senderAfter: 0, receiverBefore: 200, receiverAfter: 150,
      balanceBefore: 200, balanceAfter: 150, debitRequestId: 'owner-debit-request',
      createdAt: serverTimestamp(),
    }));

    // Simulate the trusted Admin SDK trigger: both account and ledger writes commit atomically.
    await env.withSecurityRulesDisabled(async (context) => {
      const adminDb = context.firestore();
      await adminDb.runTransaction(async (transaction) => {
        const accountRef = doc(adminDb, 'pointsAccounts', 'agentA');
        const requestRef = doc(adminDb, 'pointsDebitRequests', 'owner-debit-request');
        const account = await transaction.get(accountRef);
        const before = account.data().balance;
        const txId = 'debit_owner-debit-request';
        transaction.update(accountRef, {
          balance: before - 50, updatedAt: serverTimestamp(), lastTransactionId: txId,
        });
        transaction.set(doc(adminDb, 'pointsTransactions', txId), {
          type: 'ownerDebit', actorUid: 'agentA', senderUid: OWNER_UID, senderName: 'Owner',
          receiverUid: 'agentA', receiverName: 'Agent A', userId: 'agentA', agentId: 'agentA',
          amount: 50, senderBefore: 0, senderAfter: 0, receiverBefore: before, receiverAfter: before - 50,
          balanceBefore: before, balanceAfter: before - 50, debitRequestId: 'owner-debit-request',
          createdAt: serverTimestamp(),
        });
        transaction.update(requestRef, {
          status: 'approved', transactionId: txId, resolvedAt: serverTimestamp(),
        });
      });
    });
    assert.equal((await getDoc(doc(ownerDb, 'pointsAccounts', 'agentA'))).data().balance, 150);

    // Agent debit remains a request until the assigned User approves it.
    await assertSucceeds(setDoc(doc(agentDb, 'pointsDebitRequests', 'agent-debit-request'), {
      requestId: 'agent-debit-request', requestType: 'agentDebit', actorUid: 'agentA',
      actorName: 'Agent A', receiverUid: 'userA', receiverName: 'User A',
      sourceUid: 'userA', creditedUid: 'agentA', userId: 'userA', agentId: 'agentA',
      amount: 100, status: 'pending', createdAt: serverTimestamp(),
    }));
    assert.equal((await getDoc(doc(agentDb, 'pointsAccounts', 'userA'))).data().balance, 8300);
    await assertFails(updateDoc(doc(agentDb, 'pointsDebitRequests', 'agent-debit-request'), {
      status: 'approved', resolvedAt: serverTimestamp(), resolvedByUid: 'agentA',
    }));
    await assertSucceeds(updateDoc(doc(userDb, 'pointsDebitRequests', 'agent-debit-request'), {
      status: 'approveRequested', requestedAt: serverTimestamp(), resolvedByUid: 'userA',
    }));
    await assertFails(updateDoc(doc(userDb, 'pointsAccounts', 'userA'), {
      balance: 8200, updatedAt: serverTimestamp(), lastTransactionId: 'forged-agent-debit',
    }));
    await assertFails(updateDoc(doc(userDb, 'pointsAccounts', 'agentA'), {
      balance: 250, updatedAt: serverTimestamp(), lastTransactionId: 'forged-agent-debit',
    }));

    // The requesting Agent app settles the approved request atomically on Spark.
    {
      const batch = writeBatch(agentDb);
      batch.update(doc(agentDb, 'pointsAccounts', 'userA'), {
        balance: 8200, updatedAt: serverTimestamp(), lastTransactionId: 'debit_agent-debit-request',
      });
      batch.update(doc(agentDb, 'pointsAccounts', 'agentA'), {
        balance: 250, updatedAt: serverTimestamp(), lastTransactionId: 'debit_agent-debit-request',
      });
      batch.set(doc(agentDb, 'pointsTransactions', 'debit_agent-debit-request'), {
        type: 'agentDebit', actorUid: 'agentA', senderUid: 'userA', senderName: 'User A',
        receiverUid: 'agentA', receiverName: 'Agent A', userId: 'userA', agentId: 'agentA',
        amount: 100, senderBefore: 8300, senderAfter: 8200,
        receiverBefore: 150, receiverAfter: 250,
        balanceBefore: 8300, balanceAfter: 8200,
        debitRequestId: 'agent-debit-request', createdAt: serverTimestamp(),
      });
      batch.update(doc(agentDb, 'pointsDebitRequests', 'agent-debit-request'), {
        status: 'approved', transactionId: 'debit_agent-debit-request',
        resolvedAt: serverTimestamp(),
      });
      await assertSucceeds(batch.commit());
    }
    assert.equal((await getDoc(doc(ownerDb, 'pointsAccounts', 'userA'))).data().balance, 8200);
    assert.equal((await getDoc(doc(ownerDb, 'pointsAccounts', 'agentA'))).data().balance, 250);

    // Owner debit also requires the Agent's confirmation, then settles in one client batch.
    await assertSucceeds(setDoc(doc(ownerDb, 'pointsDebitRequests', 'owner-debit-settlement-request'), {
      requestId: 'owner-debit-settlement-request', requestType: 'ownerDebit',
      actorUid: OWNER_UID, actorName: 'Owner', actorCode: '',
      receiverUid: 'agentA', receiverName: 'Agent A', sourceUid: 'agentA',
      creditedUid: '', userId: 'agentA', agentId: 'agentA',
      amount: 25, status: 'pending', createdAt: serverTimestamp(),
    }));
    await assertSucceeds(updateDoc(doc(agentDb, 'pointsDebitRequests', 'owner-debit-settlement-request'), {
      status: 'approveRequested', requestedAt: serverTimestamp(), resolvedByUid: 'agentA',
    }));
    await assertFails(updateDoc(doc(agentDb, 'pointsAccounts', 'agentA'), {
      balance: 225, updatedAt: serverTimestamp(), lastTransactionId: 'forged-owner-debit',
    }));
    {
      const batch = writeBatch(ownerDb);
      batch.update(doc(ownerDb, 'pointsAccounts', 'agentA'), {
        balance: 225, updatedAt: serverTimestamp(), lastTransactionId: 'debit_owner-debit-settlement-request',
      });
      batch.set(doc(ownerDb, 'pointsTransactions', 'debit_owner-debit-settlement-request'), {
        type: 'ownerDebit', actorUid: OWNER_UID, senderUid: OWNER_UID,
        senderName: 'Owner', receiverUid: 'agentA', receiverName: 'Agent A',
        userId: 'agentA', agentId: 'agentA', amount: 25,
        senderBefore: 0, senderAfter: 0, receiverBefore: 250, receiverAfter: 225,
        balanceBefore: 250, balanceAfter: 225,
        debitRequestId: 'owner-debit-settlement-request', createdAt: serverTimestamp(),
      });
      batch.update(doc(ownerDb, 'pointsDebitRequests', 'owner-debit-settlement-request'), {
        status: 'approved', transactionId: 'debit_owner-debit-settlement-request',
        resolvedAt: serverTimestamp(),
      });
      await assertSucceeds(batch.commit());
    }
    assert.equal((await getDoc(doc(ownerDb, 'pointsAccounts', 'agentA'))).data().balance, 225);

    // Owner credit and Agent-to-User transfer preserve both sides of the ledger.
    {
      const batch = writeBatch(ownerDb);
      batch.update(doc(ownerDb, 'pointsAccounts', 'agentA'), {
        balance: 325, updatedAt: serverTimestamp(), lastTransactionId: 'owner-credit-agent',
      });
      batch.set(doc(ownerDb, 'pointsTransactions', 'owner-credit-agent'), {
        type: 'ownerCredit', actorUid: OWNER_UID, senderUid: OWNER_UID, senderName: 'Owner',
        receiverUid: 'agentA', receiverName: 'Agent A', userId: 'agentA', agentId: 'agentA',
        amount: 100, senderBefore: 0, senderAfter: 0, receiverBefore: 225, receiverAfter: 325,
        balanceBefore: 225, balanceAfter: 325, createdAt: serverTimestamp(),
      });
      await assertSucceeds(batch.commit());
    }
    {
      const batch = writeBatch(agentDb);
      batch.update(doc(agentDb, 'pointsAccounts', 'agentA'), {
        balance: 285, updatedAt: serverTimestamp(), lastTransactionId: 'agent-transfer-user',
      });
      batch.update(doc(agentDb, 'pointsAccounts', 'userA'), {
        balance: 8240, updatedAt: serverTimestamp(), lastTransactionId: 'agent-transfer-user',
      });
      batch.set(doc(agentDb, 'pointsTransactions', 'agent-transfer-user'), {
        type: 'transfer', actorUid: 'agentA', senderUid: 'agentA', senderName: 'Agent A',
        receiverUid: 'userA', receiverName: 'User A', userId: 'userA', agentId: 'agentA',
        amount: 40, senderBefore: 325, senderAfter: 285, receiverBefore: 8200, receiverAfter: 8240,
        balanceBefore: 8200, balanceAfter: 8240, createdAt: serverTimestamp(),
      });
      await assertSucceeds(batch.commit());
    }

    const finalUserAccount = await getDoc(doc(ownerDb, 'pointsAccounts', 'userA'));
    const finalAgentAccount = await getDoc(doc(ownerDb, 'pointsAccounts', 'agentA'));
    assert.equal(finalUserAccount.data().balance, 8240);
    assert.equal(finalAgentAccount.data().balance, 285);
  } finally {
    await env.cleanup();
  }
});


test('Owner-approved football result settles a bet once with a matching points ledger', async () => {
  const env = await initializeTestEnvironment({
    projectId: 'demo-great-football-result',
    firestore: { rules, host: '127.0.0.1', port: 8080 },
  });
  try {
    await env.clearFirestore();
    await env.withSecurityRulesDisabled(async (context) => {
      const db = context.firestore();
      await setDoc(doc(db, 'pointsAccounts', 'userFootball'), {
        uid: 'userFootball', role: 'user', agentId: 'agentA',
        balance: 50, lastTransactionId: 'seed',
      });
      await setDoc(doc(db, 'betRecords', 'football-bet-1'), {
        userId: 'userFootball', agentIdAtPlacement: 'agentA',
        agentNameAtPlacement: 'Agent A', betType: 'Single', type: 'Single',
        stake: 10, status: 'pending', pointsTransactionId: 'seed-bet',
        selections: [{
          matchId: 'fixture-77', match: 'Home FC vs Away FC',
          team: 'Home FC', marketKey: 'handicap', line: 0,
          decimalOdds: 2, odds: '1+00', type: 'Handicap',
        }],
      });
    });

    const ownerDb = env.authenticatedContext(OWNER_UID).firestore();
    const userDb = env.authenticatedContext('userFootball').firestore();
    await assertSucceeds(setDoc(doc(ownerDb, 'footballResults', 'fixture-77'), {
      matchId: 'fixture-77', home: 'Home FC', away: 'Away FC',
      homeScore: 2, awayScore: 1, status: 'finished',
      approved: false, source: 'manual',
    }));
    await assertSucceeds(getDoc(doc(userDb, 'footballResults', 'fixture-77')));
    await assertFails(updateDoc(doc(userDb, 'footballResults', 'fixture-77'), {
      approved: true,
    }));
    await assertSucceeds(updateDoc(doc(ownerDb, 'footballResults', 'fixture-77'), {
      approved: true, approvedBy: OWNER_UID,
    }));
    await assertFails(updateDoc(doc(ownerDb, 'footballResults', 'fixture-77'), {
      homeScore: 9,
    }));

    const batch = writeBatch(ownerDb);
    batch.update(doc(ownerDb, 'pointsAccounts', 'userFootball'), {
      balance: 70, updatedAt: serverTimestamp(),
      lastTransactionId: 'football_football-bet-1',
    });
    batch.update(doc(ownerDb, 'betRecords', 'football-bet-1'), {
      status: 'won', settled: true, payout: 20,
      settlementTransactionId: 'football_football-bet-1',
      settlementDetails: [{ matchId: 'fixture-77', status: 'win', returnMultiplier: 2 }],
      settledAt: serverTimestamp(), settledBy: OWNER_UID,
    });
    batch.set(doc(ownerDb, 'pointsTransactions', 'football_football-bet-1'), {
      type: 'footballSettlement', actorUid: OWNER_UID,
      userId: 'userFootball', receiverUid: 'userFootball',
      amount: 20, receiverBefore: 50, receiverAfter: 70,
      betRecordId: 'football-bet-1', matchIds: ['fixture-77'],
      selectionResults: [{ matchId: 'fixture-77', status: 'win', returnMultiplier: 2 }],
      createdAt: serverTimestamp(),
    });
    await assertSucceeds(batch.commit());
    assert.equal((await getDoc(doc(ownerDb, 'pointsAccounts', 'userFootball'))).data().balance, 70);
    assert.equal((await getDoc(doc(ownerDb, 'betRecords', 'football-bet-1'))).data().status, 'won');
    await assertFails(setDoc(doc(ownerDb, 'pointsTransactions', 'football_football-bet-1'), {
      type: 'footballSettlement', actorUid: OWNER_UID,
      userId: 'userFootball', receiverUid: 'userFootball',
      amount: 20, receiverBefore: 50, receiverAfter: 70,
      betRecordId: 'football-bet-1',
    }));
  } finally {
    await env.cleanup();
  }
});


test('Recovery PIN hashes stay private and unauthenticated recovery requests require Owner review', async () => {
  const env = await initializeTestEnvironment({
    projectId: 'demo-great-password-recovery',
    firestore: { rules, host: '127.0.0.1', port: 8080 },
  });
  try {
    await env.clearFirestore();
    await env.withSecurityRulesDisabled(async (context) => {
      const db = context.firestore();
      await setDoc(doc(db, 'userProfiles', 'recoveryUser'), {
        uid: 'recoveryUser', role: 'user', phone: '959123456789',
        agentId: 'recoveryAgent', isActive: true,
      });
      await setDoc(doc(db, 'agents', 'recoveryAgent'), {
        uid: 'recoveryAgent', active: true, name: 'Recovery Agent',
      });
    });

    const userDb = env.authenticatedContext('recoveryUser').firestore();
    const agentDb = env.authenticatedContext('recoveryAgent').firestore();
    const ownerDb = env.authenticatedContext(OWNER_UID).firestore();
    const anonDb = env.unauthenticatedContext().firestore();
    const secret = {
      uid: 'recoveryUser',
      phone: '959123456789',
      recoveryHash: 'a'.repeat(64),
      updatedAt: serverTimestamp(),
    };

    await assertSucceeds(setDoc(doc(userDb, 'userRecoverySecrets', 'recoveryUser'), secret));
    await assertSucceeds(getDoc(doc(userDb, 'userRecoverySecrets', 'recoveryUser')));
    await assertSucceeds(getDoc(doc(ownerDb, 'userRecoverySecrets', 'recoveryUser')));
    await assertFails(getDoc(doc(agentDb, 'userRecoverySecrets', 'recoveryUser')));
    await assertFails(getDoc(doc(anonDb, 'userRecoverySecrets', 'recoveryUser')));
    await assertFails(setDoc(doc(userDb, 'userRecoverySecrets', 'anotherUser'), {
      ...secret, uid: 'anotherUser',
    }));

    await assertSucceeds(setDoc(doc(anonDb, 'passwordRecoveryRequests', 'request-1'), {
      phone: '959123456789',
      recoveryHash: 'a'.repeat(64),
      status: 'pending',
      createdAt: serverTimestamp(),
    }));
    await assertFails(getDoc(doc(userDb, 'passwordRecoveryRequests', 'request-1')));
    await assertFails(updateDoc(doc(userDb, 'passwordRecoveryRequests', 'request-1'), {
      status: 'verified', verifiedUid: 'recoveryUser', verifiedAt: serverTimestamp(),
    }));
    await assertSucceeds(updateDoc(doc(ownerDb, 'passwordRecoveryRequests', 'request-1'), {
      status: 'verified',
      verifiedUid: 'recoveryUser',
      verifiedAt: serverTimestamp(),
    }));
    await assertFails(setDoc(doc(anonDb, 'passwordRecoveryRequests', 'bad-request'), {
      phone: 'bad',
      recoveryHash: 'not-a-hash',
      status: 'pending',
      createdAt: serverTimestamp(),
    }));
  } finally {
    await env.cleanup();
  }
});


test('Terms acceptance is private per account and only the Owner can publish Terms', async () => {
  const env = await initializeTestEnvironment({
    projectId: 'demo-great-sportsbook',
    firestore: { rules, host: '127.0.0.1', port: 8080 },
  });

  try {
    await env.clearFirestore();
    const ownerDb = env.authenticatedContext(OWNER_UID).firestore();
    const userDb = env.authenticatedContext('termsUserA').firestore();
    const otherDb = env.authenticatedContext('termsUserB').firestore();

    await assertSucceeds(setDoc(doc(ownerDb, 'app_config', 'main'), {
      termsText: 'Terms and Conditions for Great SPORTSBOOK.',
      termsVersion: '2',
    }, { merge: true }));

    await assertSucceeds(setDoc(doc(userDb, 'termsAcceptances', 'termsUserA'), {
      uid: 'termsUserA',
      acceptedVersion: '2',
      acceptedAt: serverTimestamp(),
    }));
    await assertSucceeds(getDoc(doc(userDb, 'termsAcceptances', 'termsUserA')));
    await assertFails(getDoc(doc(userDb, 'termsAcceptances', 'termsUserB')));
    await assertFails(setDoc(doc(userDb, 'termsAcceptances', 'termsUserB'), {
      uid: 'termsUserB',
      acceptedVersion: '2',
      acceptedAt: serverTimestamp(),
    }));
    await assertFails(deleteDoc(doc(userDb, 'termsAcceptances', 'termsUserA')));
    await assertFails(setDoc(doc(otherDb, 'app_config', 'main'), {
      termsText: 'Changed by non-owner',
      termsVersion: '3',
    }, { merge: true }));
  } finally {
    await env.cleanup();
  }
});


test('Public chat enforces message length, per-user five-second throttle, Owner moderation and mute', async () => {
  const env = await initializeTestEnvironment({
    projectId: 'demo-great-public-chat',
    firestore: { rules, host: '127.0.0.1', port: 8080 },
  });
  try {
    await env.clearFirestore();
    const userDb = env.authenticatedContext('chatUserA').firestore();
    const otherDb = env.authenticatedContext('chatUserB').firestore();
    const ownerDb = env.authenticatedContext(OWNER_UID).firestore();

    const rate = doc(userDb, 'chatRateLimits', 'chatUserA');
    const message = doc(userDb, 'chatMessages', 'message-1');
    const first = writeBatch(userDb);
    first.set(rate, { uid: 'chatUserA', lastSentAt: serverTimestamp() });
    first.set(message, {
      uid: 'chatUserA',
      displayName: 'Chat User',
      role: 'user',
      message: 'မင်္ဂလာပါ',
      createdAt: serverTimestamp(),
    });
    await assertSucceeds(first.commit());

    await assertSucceeds(getDoc(doc(otherDb, 'chatMessages', 'message-1')));
    await assertFails(getDoc(doc(otherDb, 'chatRateLimits', 'chatUserA')));
    await assertFails(deleteDoc(doc(otherDb, 'chatMessages', 'message-1')));

    const tooSoon = writeBatch(userDb);
    tooSoon.set(rate, { uid: 'chatUserA', lastSentAt: serverTimestamp() });
    tooSoon.set(doc(userDb, 'chatMessages', 'message-2'), {
      uid: 'chatUserA',
      displayName: 'Chat User',
      role: 'user',
      message: 'ထပ်ပို့မည်',
      createdAt: serverTimestamp(),
    });
    await assertFails(tooSoon.commit());

    await assertFails(setDoc(doc(userDb, 'chatMessages', 'oversized'), {
      uid: 'chatUserA',
      displayName: 'Chat User',
      role: 'user',
      message: 'x'.repeat(301),
      createdAt: serverTimestamp(),
    }));

    await assertSucceeds(setDoc(doc(ownerDb, 'chatMutes', 'chatUserB'), {
      uid: 'chatUserB',
      mutedBy: OWNER_UID,
      mutedAt: serverTimestamp(),
    }));
    const mutedSend = writeBatch(otherDb);
    mutedSend.set(doc(otherDb, 'chatRateLimits', 'chatUserB'), {
      uid: 'chatUserB',
      lastSentAt: serverTimestamp(),
    });
    mutedSend.set(doc(otherDb, 'chatMessages', 'message-muted'), {
      uid: 'chatUserB',
      displayName: 'Other User',
      role: 'user',
      message: 'Muted message',
      createdAt: serverTimestamp(),
    });
    await assertFails(mutedSend.commit());
    await assertFails(setDoc(doc(userDb, 'chatMutes', 'chatUserB'), {
      uid: 'chatUserB',
      mutedBy: 'chatUserA',
      mutedAt: serverTimestamp(),
    }));

    await assertSucceeds(deleteDoc(doc(ownerDb, 'chatMessages', 'message-1')));
    await assertFails(deleteDoc(doc(otherDb, 'chatMutes', 'chatUserB')));
  } finally {
    await env.cleanup();
  }
});

