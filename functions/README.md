# Great Sportsbook 3D Settlement Backend

This backend settles every bet in a draw after the Owner publishes a valid
three-digit result and the draw is closed. It does not depend on a User opening
the app.

## Functions

- `queueThreeDSettlement`: watches `threeDDraws/{drawId}` and creates one
  server-only settlement job for every `threeDBets` document in that draw.
- `processThreeDSettlementJob`: atomically marks the bet settled, credits the
  account when it wins, writes the points ledger entry, and marks the job
  processed.

The job ID and payout ledger ID are deterministic. Firestore transactions also
check the bet's `settled` flag, so duplicate event delivery cannot pay twice.
Jobs are retained as an audit trail.

The calculation matches the Flutter implementation:
- Exact 3-digit match: exact multiplier (default 550).
- Same three digits in a different order: related multiplier (default 10).
- Same first two digits and final digit one away: related multiplier (default 10).
- Otherwise: no payout.

## Deployment requirement

Cloud Functions deployment requires the Firebase project to use the Blaze
(pay-as-you-go) plan and a deploy identity with permission to deploy Cloud
Functions and access Firestore. The functions run in `asia-southeast1`.

From a trusted machine with Firebase CLI authenticated to
`great-football-apk`, run:

```sh
cd functions
npm install
cd ..
firebase deploy --only functions --project great-football-apk
```

No service-account key is embedded in the app or committed to this repository.
Do not publish service-account JSON or private keys in chat or source control.

After deployment, publish a test draw and verify that its settlement jobs reach
`processed`, winning accounts receive one `3dPayout` ledger entry, losing
bets are marked settled with zero payout, and the draw's
`settlementStatus` becomes `completed`.
