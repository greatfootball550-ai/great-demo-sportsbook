'use strict';

function isThreeDigitNumber(value) {
  return typeof value === 'string' && /^\d{3}$/.test(value);
}

// Exact match, permutation match, and adjacent final digit rules.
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

module.exports = { isThreeDigitNumber, threeDPayoutMultiplier };
