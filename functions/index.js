'use strict';

const { initializeApp } = require('firebase-admin/app');
const {
  getFirestore,
  FieldPath,
  FieldValue,
} = require('firebase-admin/firestore');
const { logger } = require('firebase-functions');
const { setGlobalOptions } = require('firebase-functions/v2');
const {
  onDocumentUpdated,
  onDocumentCreated,
} = require('firebase-functions/v2/firestore');

initializeApp();
setGlobalOptions({
  region: 'asia-southeast1',
  maxInstances: 20,
});

const db = getFirestore();
const PAGE_SIZE = 300;
const DRAW_COLLECTION = 'threeDDraws';
const BET_COLLECTION = 'threeDBets';
const ACCOUNT_COLLECTION = 'pointsAccounts';
const LEDGER_COLLECTION = 'pointsTransactions';
const JOB_COLLECTION = 'threeDSettlementJobs';

function isThreeDigitNumber(value) {
  return typeof value === 'string' && /^\d{3}$/.test(value);
}

// Keep this calculation identical to the Flutter 3D rules:
// exact number = exact multiplier; same three digits in any order or
// same first two digits with a final digit one away = related multiplier.
function threeDPayoutMultiplier(
  betNumber,
  winningNumber,
  exactMultiplier = 550,
  relatedMultiplier = 10,
) {
  if (
    !isThreeDigitNumber(betNumber) ||
    !isThreeDigitNumber(winningNumber)
  ) {
    return 0;
  }
  if (betNumber === winningNumber) return exactMultiplier;

  const betDigits = betNumber.split('').sort().join('');
  const winningDigits = winningNumber.split('').sort().join('');
  if (betDigits === winningDigits) return relatedMultiplier;

  if (
    betNumber.substring(0, 2) === winningNumber.substring(0, 2) &&
    Math.abs(Number(betNumber[2]) - Number(winningNumber[2])) === 1
  ) {
    return relatedMultiplier;
  }
  return 0;
}

exports.threeDPayoutMultiplier = threeDPayoutMultiplier;

// Owner publishing a closed draw result fans out one server-only job per bet.
// Jobs are deterministic by draw + bet ID, so retries cannot create duplicates.
exports.queueThreeDSettlement = onDocumentUpdated(
  {
    document: 'threeDDraws/{drawId}',
    retry: true,
    timeoutSeconds: 540,
    memory: '1GiB',
  },
  async (event) => {
    const before = event.data.before.data() || {};
    const after = event.data.after.data() || {};
    const winningNumber = after.winningNumber;
    const resultWasJustPublished =
      !isThreeDigitNumber(before.winningNumber) &&
      isThreeDigitNumber(winningNumber) &&
      after.isOpen === false;

    if (!resultWasJustPublished) return;

    const drawId = event.params.drawId;
    const drawRef = db.collection(DRAW_COLLECTION).doc(drawId);
    let lastDocument = null;
    let queuedCount = 0;

    while (true) {
      let query = db.collection(BET_COLLECTION)
        .where('drawId', '==', drawId)
        .orderBy(FieldPath.documentId())
        .limit(PAGE_SIZE);
      if (lastDocument) query = query.startAfter(lastDocument);

      const page = await query.get();
      if (page.empty) break;

      const batch = db.batch();
      for (const betDocument of page.docs) {
        const jobId = drawId + '__' + betDocument.id;
        const jobRef = db.collection(JOB_COLLECTION).doc(jobId);
        batch.set(jobRef, {
          drawId,
          betId: betDocument.id,
          status: 'pending',
          createdAt: FieldValue.serverTimestamp(),
        }, { merge: true });
      }
      await batch.commit();

      queuedCount += page.size;
      lastDocument = page.docs[page.docs.length - 1];
      if (page.size < PAGE_SIZE) break;
    }

    // A job can finish while the fan-out is still paging. Reconcile the
    // completed count here so either execution order reaches the right status.
    await db.runTransaction(async (transaction) => {
      const drawSnapshot = await transaction.get(drawRef);
      if (!drawSnapshot.exists) {
        throw new Error('3D draw disappeared while queueing settlement: ' + drawId);
      }
      const draw = drawSnapshot.data() || {};
      const settledCount = Number(draw.settledBetCount || 0);
      const status = settledCount >= queuedCount ? 'completed' : 'processing';
      transaction.update(drawRef, {
        settlementJobCount: queuedCount,
        settlementStatus: status,
        settlementQueuedAt: FieldValue.serverTimestamp(),
      });
    });

    logger.info('3D settlement jobs queued', { drawId, queuedCount });
  },
);

// Each job settles one bet atomically. The bet's settled flag, account balance,
// ledger entry, and job status commit in the same transaction. Re-delivery is safe.
exports.processThreeDSettlementJob = onDocumentCreated(
  {
    document: 'threeDSettlementJobs/{jobId}',
    retry: true,
    timeoutSeconds: 120,
    memory: '512MiB',
  },
  async (event) => {
    const jobRef = event.data.ref;
    const initialJob = event.data.data() || {};
    const drawId = initialJob.drawId;
    const betId = initialJob.betId;

    if (!drawId || !betId) {
      throw new Error('3D settlement job is missing drawId or betId.');
    }

    const drawRef = db.collection(DRAW_COLLECTION).doc(drawId);
    const betRef = db.collection(BET_COLLECTION).doc(betId);
    const accountRef = (uid) => db.collection(ACCOUNT_COLLECTION).doc(uid);
    const ledgerRef = db.collection(LEDGER_COLLECTION).doc('3dPayout_' + betId);

    await db.runTransaction(async (transaction) => {
      const jobSnapshot = await transaction.get(jobRef);
      if (!jobSnapshot.exists || jobSnapshot.data().status === 'processed') return;

      const betSnapshot = await transaction.get(betRef);
      const drawSnapshot = await transaction.get(drawRef);
      if (!betSnapshot.exists || !drawSnapshot.exists) {
        throw new Error('3D settlement job references a missing bet or draw: ' + betId);
      }

      const bet = betSnapshot.data() || {};
      const draw = drawSnapshot.data() || {};
      const winner = draw.winningNumber;

      if (
        draw.isOpen !== false ||
        !isThreeDigitNumber(winner) ||
        bet.drawId !== drawId
      ) {
        throw new Error('3D draw is not ready for settlement: ' + drawId);
      }

      // The app may have settled this user's own bet before this backend job
      // arrived. Treat that as complete; never credit it a second time.
      if (bet.settled === true) {
        const existingPayout = Number(bet.payout || 0);
        const nextSettledCount = Number(draw.settledBetCount || 0) + 1;
        const jobCount = Number(draw.settlementJobCount || 0);
        transaction.update(jobRef, {
          status: 'processed',
          payout: existingPayout,
          won: bet.won === true,
          processedAt: FieldValue.serverTimestamp(),
        });
        transaction.update(drawRef, {
          settledBetCount: nextSettledCount,
          settlementTotalPayout:
            Number(draw.settlementTotalPayout || 0) + existingPayout,
          settlementStatus:
            jobCount > 0 && nextSettledCount >= jobCount
              ? 'completed'
              : 'processing',
        });
        return;
      }

      const uid = bet.userId;
      if (typeof uid !== 'string' || uid.length === 0) {
        throw new Error('3D bet has no userId: ' + betId);
      }

      const userAccountRef = accountRef(uid);
      const [accountSnapshot, ledgerSnapshot] = await Promise.all([
        transaction.get(userAccountRef),
        transaction.get(ledgerRef),
      ]);

      if (!accountSnapshot.exists) {
        throw new Error('Points account missing for 3D bet: ' + betId);
      }

      const stake = Number(bet.amount || 0);
      if (!Number.isSafeInteger(stake) || stake <= 0) {
        throw new Error('Invalid 3D stake for bet: ' + betId);
      }

      const exactCandidate = Number(draw.exactMultiplier);
      const relatedCandidate = Number(draw.relatedMultiplier);
      const exactMultiplier =
        Number.isSafeInteger(exactCandidate) && exactCandidate > 0
          ? exactCandidate
          : 550;
      const relatedMultiplier =
        Number.isSafeInteger(relatedCandidate) && relatedCandidate > 0
          ? relatedCandidate
          : 10;

      const calculatedMultiplier = threeDPayoutMultiplier(
        String(bet.number || ''),
        winner,
        exactMultiplier,
        relatedMultiplier,
      );
      const won = calculatedMultiplier > 0;
      const calculatedPayout = stake * calculatedMultiplier;
      const account = accountSnapshot.data() || {};
      const balanceBefore = Number(account.balance || 0);

      let payout = calculatedPayout;
      let multiplier = calculatedMultiplier;
      let settlementTransactionId = null;

      if (ledgerSnapshot.exists) {
        // Defensive recovery: a deterministic payout ledger already exists,
        // so it must never be credited again.
        const ledger = ledgerSnapshot.data() || {};
        payout = Number(ledger.amount || 0);
        multiplier = Number(ledger.payoutMultiplier || calculatedMultiplier);
        settlementTransactionId = ledgerRef.id;
      } else if (payout > 0) {
        if (!Number.isSafeInteger(payout)) {
          throw new Error('3D payout exceeds safe integer range for bet: ' + betId);
        }
        const balanceAfter = balanceBefore + payout;
        transaction.update(userAccountRef, {
          balance: balanceAfter,
          updatedAt: FieldValue.serverTimestamp(),
          lastTransactionId: ledgerRef.id,
        });
        transaction.create(ledgerRef, {
          type: '3dPayout',
          actorUid: 'system',
          senderUid: '',
          receiverUid: uid,
          senderName: '3D Demo',
          receiverName: 'Account',
          userName: String(bet.userName || ''),
          userId: uid,
          agentId: String(bet.agentIdAtPlacement || ''),
          amount: payout,
          senderBefore: 0,
          senderAfter: 0,
          receiverBefore: balanceBefore,
          receiverAfter: balanceAfter,
          balanceBefore,
          balanceAfter,
          drawId,
          threeDBetId: betId,
          number: String(bet.number || ''),
          payoutMultiplier: multiplier,
          createdAt: FieldValue.serverTimestamp(),
        });
        settlementTransactionId = ledgerRef.id;
      }

      transaction.update(betRef, {
        settled: true,
        won,
        winningNumber: winner,
        payout,
        payoutMultiplier: multiplier,
        settledAt: FieldValue.serverTimestamp(),
        ...(settlementTransactionId
          ? { settlementTransactionId }
          : {}),
      });

      const nextSettledCount = Number(draw.settledBetCount || 0) + 1;
      const jobCount = Number(draw.settlementJobCount || 0);
      transaction.update(jobRef, {
        status: 'processed',
        won,
        payout,
        payoutMultiplier: multiplier,
        processedAt: FieldValue.serverTimestamp(),
      });
      transaction.update(drawRef, {
        settledBetCount: nextSettledCount,
        settlementTotalPayout:
          Number(draw.settlementTotalPayout || 0) + payout,
        settlementStatus:
          jobCount > 0 && nextSettledCount >= jobCount
            ? 'completed'
            : 'processing',
      });
    });

    logger.info('3D settlement job processed', { drawId, betId });
  },
);
