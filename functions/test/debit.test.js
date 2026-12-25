'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { OWNER_UID, buildDebitSettlement } = require('../debit');

test('Owner debit settlement validates Owner and reduces only the Agent account', () => {
  const result = buildDebitSettlement({
    requestId: 'owner-1',
    request: {
      requestType: 'ownerDebit', actorUid: OWNER_UID, actorName: 'Owner',
      receiverUid: 'agent1', receiverName: 'Agent One', sourceUid: 'agent1',
      creditedUid: '', amount: 40, status: 'approveRequested', resolvedByUid: 'agent1',
    },
    receiverUid: 'agent1',
    sourceAccount: { uid: 'agent1', role: 'agent', balance: 100 },
    agentProfile: { active: true },
  });
  assert.equal(result.sourceBefore, 100);
  assert.equal(result.sourceAfter, 60);
  assert.equal(result.creditedUid, null);
  assert.equal(result.ledger.receiverBefore, 100);
  assert.equal(result.ledger.receiverAfter, 60);
  assert.equal(result.ledger.type, 'ownerDebit');
});

test('Agent debit settlement validates assignment and moves User points to Agent', () => {
  const result = buildDebitSettlement({
    requestId: 'agent-1',
    request: {
      requestType: 'agentDebit', actorUid: 'agent1', actorName: 'Agent One',
      receiverUid: 'user1', receiverName: 'User One', sourceUid: 'user1',
      creditedUid: 'agent1', amount: 25, status: 'approveRequested', resolvedByUid: 'user1',
    },
    receiverUid: 'user1',
    sourceAccount: { uid: 'user1', role: 'user', balance: 80 },
    creditedAccount: { uid: 'agent1', role: 'agent', balance: 200 },
    userProfile: { agentId: 'agent1', ownerBanned: false },
    agentProfile: { active: true },
  });
  assert.equal(result.sourceAfter, 55);
  assert.equal(result.creditedBefore, 200);
  assert.equal(result.creditedAfter, 225);
  assert.equal(result.ledger.senderBefore, 80);
  assert.equal(result.ledger.senderAfter, 55);
  assert.equal(result.ledger.receiverBefore, 200);
  assert.equal(result.ledger.receiverAfter, 225);
});

test('Debit settlement rejects spoofed actor, wrong Agent, insufficient balance and unsafe amounts', () => {
  const base = {
    requestId: 'agent-2',
    request: {
      requestType: 'agentDebit', actorUid: 'agent1', actorName: 'Agent One',
      receiverUid: 'user1', receiverName: 'User One', sourceUid: 'user1',
      creditedUid: 'agent1', amount: 25, status: 'approveRequested', resolvedByUid: 'user1',
    },
    receiverUid: 'user1',
    sourceAccount: { uid: 'user1', role: 'user', balance: 20 },
    creditedAccount: { uid: 'agent1', role: 'agent', balance: 200 },
    userProfile: { agentId: 'agent1', ownerBanned: false },
    agentProfile: { active: true },
  };
  assert.throws(() => buildDebitSettlement(base), /Insufficient balance/);
  assert.throws(() => buildDebitSettlement({
    ...base,
    sourceAccount: { uid: 'user1', role: 'user', balance: 100 },
    userProfile: { agentId: 'another-agent', ownerBanned: false },
  }), /Agent debit request is invalid/);
  assert.throws(() => buildDebitSettlement({
    ...base,
    sourceAccount: { uid: 'user1', role: 'user', balance: 100 },
    request: { ...base.request, actorUid: 'forged-agent', creditedUid: 'forged-agent' },
  }), /Agent debit request is invalid/);
  assert.throws(() => buildDebitSettlement({
    ...base,
    request: { ...base.request, amount: Number.MAX_SAFE_INTEGER + 1 },
  }), /Invalid debit amount/);
});
