class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.only(bottom: 20),
      children: [
        pageTitle(
          'Great✅ SPORTSBOOK',
          trailing: IconButton(
            icon: const Icon(Icons.notifications_none, color: pale),
            onPressed: () {},
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: balanceCard(),
        ),
        sectionTitle('Announcement'),
        AnimatedBuilder(
          animation: AppStore.instance,
          builder: (context, _) {
            final items = AppStore.instance.announcements;
            if (items.isEmpty) {
              return Container(
                margin: const EdgeInsets.symmetric(horizontal: 16),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: panel,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text(
                  'Welcome to Great SPORTSBOOK Demo.',
                  style: TextStyle(color: pale),
                ),
              );
            }

            return Column(
              children: items.map((item) {
                return Container(
                  width: double.infinity,
                  margin: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 4,
                  ),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: panel,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item['title']?.toString() ?? '',
                        style: const TextStyle(
                          color: green,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        item['message']?.toString() ?? '',
                        style: const TextStyle(color: pale),
                      ),
                    ],
                  ),
                );
              }).toList(),
            );
          },
        ),
        sectionTitle('Quick Access'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: GridView.count(
            crossAxisCount: 3,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.1,
            children: [
              _shortcut(context, 'Parley', Icons.link, 1),
              _shortcut(context, 'Single', Icons.sports_soccer, 1),
              _shortcut(context, '3D Demo', Icons.confirmation_number, 2),
              _shortcut(context, 'Result', Icons.emoji_events, 3),
              _shortcut(context, 'Myanmar Style', Icons.chat, 4),
              _shortcut(context, 'My Bet Slip', Icons.receipt_long, 5),
              _shortcut(context, 'Recharge', Icons.add_circle, 6),
              _shortcut(context, 'Withdraw', Icons.remove_circle, 7),
              _shortcut(context, 'Top Match', Icons.football, 1),
            ],
          ),
        ),
      ],
    );
  }

  Widget _shortcut(
    BuildContext context,
    String title,
    IconData icon,
    int action,
  ) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () {
        if (action == 1) {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const FootballPage()),
          );
        } else if (action == 5) {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const BetSlipPage()),
          );
        } else {
          final message = action == 6 || action == 7
              ? '$title သည် Demo Points အတွက်သာ ဖြစ်ပါတယ်။'
              : '$title ကို နောက်အဆင့်တွင် ထည့်သွင်းပါမည်။';

          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(message)),
          );
        }
      },
      child: Container(
        decoration: BoxDecoration(
          color: panel,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: green, size: 27),
            const SizedBox(height: 9),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: pale,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
