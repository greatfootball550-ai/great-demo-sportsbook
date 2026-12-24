'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { threeDPayoutMultiplier } = require('../payout');

test('exact three-digit match uses exact multiplier', () => {
  assert.equal(threeDPayoutMultiplier('027', '027', 550, 10), 550);
});

test('same three digits in a different order uses related multiplier', () => {
  assert.equal(threeDPayoutMultiplier('702', '027', 550, 10), 10);
});

test('same first two digits and adjacent final digit uses related multiplier', () => {
  assert.equal(threeDPayoutMultiplier('026', '027', 550, 10), 10);
  assert.equal(threeDPayoutMultiplier('028', '027', 550, 10), 10);
});

test('unmatched number returns zero', () => {
  assert.equal(threeDPayoutMultiplier('123', '987', 550, 10), 0);
});

test('invalid number returns zero and leading zero is preserved', () => {
  assert.equal(threeDPayoutMultiplier('27', '027', 550, 10), 0);
  assert.equal(threeDPayoutMultiplier('027', '027', 600, 12), 600);
});
