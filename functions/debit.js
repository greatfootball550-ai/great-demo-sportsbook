'use strict';

const OWNER_UID = 'hdUBFrU7loZ6Xm9tqven5xq11WD2';

function safeInteger(value) {
  return Number.isSafeInteger(value) && value >= 0;
}

function buildDebitSettlement({
  requestId,
  request,
  receiverUid,
  sourceAccount,
  creditedAccount,
  userProfile,
  agentProfile,
}) {
  const amount = request.amount;
  if (!Number.isSafeInteger(amount) || amount <= 0) {
    throw new Error('Invalid debit amount.');
  }
  if (request.status !== 'approveRequested' || request.resolvedByUid !== receiverUid ||
      request.receiverUid !== receiverUid || request.sourceUid !== receiverUid) {
    throw new Error('Debit approval identity or state is invalid.');
  }
  if (!sourceAccount || sourceAccount.uid !== receiverUid ||
      !safeInteger(sourceAccount.balance) || sourceAccount.balance < amount) {
    throw new Error('Insufficient balance or missing source account.');
  }

  const sourceBefore = sourceAccount.balance;
  const sourceAfter = sourceBefore - amount;
  const type = request.requestType;
  let creditedAfter = null;
  let ledger;

  if (type === 'ownerDebit') {
    if (request.actorUid !== OWNER_UID || request.creditedUid !== '' ||
        sourceAccount.role !== 'agent' || !agentProfile || agentProfile.active !== true) {
      throw new Error('Owner debit request is invalid.');
    }
    ledger = {
      type: 'ownerDebit',
      actorUid: request.actorUid,
      senderUid: request.actorUid,
      senderName: request.actorName || 'Owner',
      receiverUid,
      receiverName: request.receiverName || 'Agent',
      userId: receiverUid,
      agentId: receiverUid,
      amount,
      senderBefore: 0,
      senderAfter: 0,
      receiverBefore: sourceBefore,
      receiverAfter: sourceAfter,
      balanceBefore: sourceBefore,
      balanceAfter: sourceAfter,
      debitRequestId: requestId,
    };
  } else if (type === 'agentDebit') {
    if (request.actorUid !== request.creditedUid || !request.creditedUid ||
        !sourceAccount || sourceAccount.role !== 'user' ||
        !userProfile || userProfile.agentId !== request.actorUid ||
        userProfile.ownerBanned === true ||
        !agentProfile || agentProfile.active !== true ||
        !creditedAccount || creditedAccount.uid !== request.creditedUid ||
        creditedAccount.role !== 'agent' || !safeInteger(creditedAccount.balance)) {
      throw new Error('Agent debit request is invalid.');
    }
    creditedAfter = creditedAccount.balance + amount;
    if (!Number.isSafeInteger(creditedAfter)) {
      throw new Error('Agent balance exceeds the safe integer range.');
    }
    ledger = {
      type: 'agentDebit',
      actorUid: request.actorUid,
      senderUid: receiverUid,
      senderName: request.receiverName || 'User',
      receiverUid: request.creditedUid,
      receiverName: request.actorName || 'Agent',
      userId: receiverUid,
      agentId: request.creditedUid,
      amount,
      senderBefore: sourceBefore,
      senderAfter: sourceAfter,
      receiverBefore: creditedAccount.balance,
      receiverAfter: creditedAfter,
      balanceBefore: sourceBefore,
      balanceAfter: sourceAfter,
      debitRequestId: requestId,
    };
  } else {
    throw new Error('Unknown debit request type.');
  }

  return {
    sourceBefore,
    sourceAfter,
    creditedBefore: type === 'agentDebit' ? creditedAccount.balance : null,
    creditedAfter,
    creditedUid: type === 'agentDebit' ? request.creditedUid : null,
    ledger,
  };
}

module.exports = { OWNER_UID, buildDebitSettlement };
