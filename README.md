Great✅ Sportsbook Demo (Flutter)

Android demo prototype inspired by the supplied reference screenshots.


Included


Burmese / English language toggle

Home dashboard and Top 5 Leagues page

Demo football fixtures and odds cards

Demo-only selection slip and points balance

Admin panel to add/remove leagues, players, and demo matches

Featured player name rotation every 5 minutes (admin-adjustable)

Local persistence using shared_preferences


Important

This is a UI and interaction demo only. It does not connect to bookmakers, accept deposits, process withdrawals, or handle real-money wagers. The rotating player area currently displays player names with a football icon; add properly licensed player photos before public distribution.


Build APK


Install Flutter SDK and Android Studio.

Extract this folder.

Run flutter pub get

Run flutter run to test.

Run flutter build apk --release

APK output: build/app/outputs/flutter-apk/app-release.apk


The current workspace does not include the Flutter SDK, so an APK has not been compiled here.



## 3D Agent Limit & Risk Controls

- Owner assigns an individual per-number 3D ceiling to each Agent.
- Agents may set a lower per-number limit within the Owner ceiling.
- Per-draw Agent exposure is aggregated across the Agent's own bets and assigned Users.
- Number-level risk, zero-amount numbers, limit-full/over-limit states, descending amount sort and 000–999 sort are available.
- Agents can block individual numbers or temporarily pause all new 3D sales for their assigned Users.
- Firestore transactions and security rules enforce the cap, block list and sales hold atomically.
- Owner pauses Agent sales briefly and syncs existing bets from the current Draw before the new limit system is enabled; every new Draw must be synced once.
