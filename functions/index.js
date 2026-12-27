'use strict';

const { initializeApp } = require('firebase-admin/app');
const {
  getFirestore,
  FieldPath,
  FieldValue,
  Timestamp,
} = require('firebase-admin/firestore');
const { logger } = require('firebase-functions');
const { isThreeDigitNumber, threeDPayoutMultiplier } = require('./payout');
const { buildDebitSettlement } = require('./debit');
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


// Receiver decisions are requests only. This trusted server trigger performs the
// balance changes and ledger write with Admin SDK, so Users never read Agent balances.
exports.processPointsDebitRequest = onDocumentUpdated(
  {
    document: 'pointsDebitRequests/{requestId}',
    retry: true,
    timeoutSeconds: 60,
    memory: '256MiB',
  },
  async (event) => {
    const before = event.data.before.data() || {};
    const after = event.data.after.data() || {};
    if (before.status !== 'pending' ||
        !['approveRequested', 'rejectRequested'].includes(after.status)) return;

    const requestId = event.params.requestId;
    const requestRef = db.collection('pointsDebitRequests').doc(requestId);
    await db.runTransaction(async (transaction) => {
      const fresh = await transaction.get(requestRef);
      if (!fresh.exists) return;
      const request = fresh.data() || {};
      if (!['approveRequested', 'rejectRequested'].includes(request.status)) return;
      const receiverUid = request.receiverUid;
      if (!receiverUid || request.resolvedByUid !== receiverUid) {
        transaction.update(requestRef, {
          status: 'failed',
          failureReason: 'Invalid approval identity.',
          resolvedAt: FieldValue.serverTimestamp(),
        });
        return;
      }
      if (request.status === 'rejectRequested') {
        transaction.update(requestRef, {
          status: 'rejected',
          resolvedAt: FieldValue.serverTimestamp(),
        });
        return;
      }

      const sourceRef = db.collection(ACCOUNT_COLLECTION).doc(receiverUid);
      const sourceSnapshot = await transaction.get(sourceRef);
      const sourceAccount = sourceSnapshot.exists
        ? { uid: sourceSnapshot.id, ...sourceSnapshot.data() }
        : null;
      const isAgentDebit = request.requestType === 'agentDebit';
      const creditedRef = isAgentDebit
        ? db.collection(ACCOUNT_COLLECTION).doc(String(request.creditedUid || 'invalid'))
        : null;
      const userProfileRef = isAgentDebit
        ? db.collection('userProfiles').doc(receiverUid)
        : null;
      const agentProfileRef = db.collection('agents').doc(
        isAgentDebit ? String(request.actorUid || 'invalid') : receiverUid,
      );
      const reads = await Promise.all([
        creditedRef ? transaction.get(creditedRef) : Promise.resolve(null),
        userProfileRef ? transaction.get(userProfileRef) : Promise.resolve(null),
        transaction.get(agentProfileRef),
      ]);
      const creditedSnapshot = reads[0];
      const userProfileSnapshot = reads[1];
      const agentProfileSnapshot = reads[2];

      try {
        const settlement = buildDebitSettlement({
          requestId,
          request,
          receiverUid,
          sourceAccount,
          creditedAccount: creditedSnapshot && creditedSnapshot.exists
            ? { uid: creditedSnapshot.id, ...creditedSnapshot.data() }
            : null,
          userProfile: userProfileSnapshot && userProfileSnapshot.exists
            ? userProfileSnapshot.data()
            : null,
          agentProfile: agentProfileSnapshot.exists
            ? agentProfileSnapshot.data()
            : null,
        });
        const transactionId = 'debit_' + requestId;
        const ledgerRef = db.collection(LEDGER_COLLECTION).doc(transactionId);
        const existingLedger = await transaction.get(ledgerRef);
        if (existingLedger.exists) throw new Error('Debit ledger already exists.');
        transaction.update(sourceRef, {
          balance: settlement.sourceAfter,
          updatedAt: FieldValue.serverTimestamp(),
          lastTransactionId: transactionId,
        });
        if (settlement.creditedUid) {
          transaction.update(
            db.collection(ACCOUNT_COLLECTION).doc(settlement.creditedUid),
            {
              balance: settlement.creditedAfter,
              updatedAt: FieldValue.serverTimestamp(),
              lastTransactionId: transactionId,
            },
          );
        }
        transaction.create(ledgerRef, {
          ...settlement.ledger,
          createdAt: FieldValue.serverTimestamp(),
        });
        transaction.update(requestRef, {
          status: 'approved',
          transactionId,
          resolvedAt: FieldValue.serverTimestamp(),
        });
      } catch (error) {
        transaction.update(requestRef, {
          status: 'failed',
          failureReason: String(error && error.message ? error.message : error).slice(0, 180),
          resolvedAt: FieldValue.serverTimestamp(),
        });
      }
    });
  },
);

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

      const jobRefs = page.docs.map((betDocument) =>
        db.collection(JOB_COLLECTION).doc(drawId + '__' + betDocument.id),
      );
      const existingJobs = await db.getAll(...jobRefs);
      const batch = db.batch();
      for (let index = 0; index < page.docs.length; index += 1) {
        if (existingJobs[index].exists) continue;
        batch.create(jobRefs[index], {
          drawId,
          betId: page.docs[index].id,
          winningNumber,
          exactMultiplier:
            Number.isSafeInteger(Number(after.exactMultiplier)) &&
            Number(after.exactMultiplier) > 0
              ? Number(after.exactMultiplier)
              : 550,
          relatedMultiplier:
            Number.isSafeInteger(Number(after.relatedMultiplier)) &&
            Number(after.relatedMultiplier) > 0
              ? Number(after.relatedMultiplier)
              : 10,
          status: 'pending',
          createdAt: FieldValue.serverTimestamp(),
        });
      }
      if (existingJobs.some((job) => !job.exists)) {
        await batch.commit();
      }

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

      const job = jobSnapshot.data() || {};
      const bet = betSnapshot.data() || {};
      const draw = drawSnapshot.data() || {};
      const winner = job.winningNumber;

      if (
        draw.isOpen !== false ||
        !isThreeDigitNumber(winner) ||
        draw.winningNumber !== winner ||
        bet.drawId !== drawId
      ) {
        throw new Error('3D draw is not ready for settlement: ' + drawId);
      }

      // The app may have settled this bet before the backend job arrived.
      // The app's bet, account, ledger and draw counters were committed atomically.
      // Only acknowledge the job here; changing draw counters again would double-count.
      if (bet.settled === true) {
        const existingPayout = Number(bet.payout || 0);
        transaction.update(jobRef, {
          status: 'processed',
          payout: existingPayout,
          won: bet.won === true,
          processedAt: FieldValue.serverTimestamp(),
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

      const exactCandidate = Number(
        job.exactMultiplier ?? draw.exactMultiplier,
      );
      const relatedCandidate = Number(
        job.relatedMultiplier ?? draw.relatedMultiplier,
      );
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

      const parsedResultDate = draw.resultConfirmedAt
        ? new Date(draw.resultConfirmedAt)
        : new Date();
      const resultConfirmedAt = Number.isNaN(parsedResultDate.getTime())
        ? new Date()
        : parsedResultDate;
      const statementExpiresAt = Timestamp.fromDate(
        new Date(resultConfirmedAt.getTime() + 7 * 24 * 60 * 60 * 1000),
      );

      transaction.update(betRef, {
        settled: true,
        won,
        winningNumber: winner,
        payout,
        payoutMultiplier: multiplier,
        settledAt: FieldValue.serverTimestamp(),
        resultConfirmedAt: Timestamp.fromDate(resultConfirmedAt),
        statementExpiresAt,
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
