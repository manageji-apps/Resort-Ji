import 'package:flutter/material.dart';

import '../core/app_state.dart';
import '../core/perms.dart';
import '../core/store.dart';
import '../core/db.dart';
import '../core/users.dart';
import '../core/util.dart';
import '../ui.dart';
import '../widgets.dart';
import 'forms.dart';
import 'modules.dart';
import 'notifications_screen.dart';
import 'reports_screen.dart';
import 'search_screen.dart';
import 'sync_screen.dart';

String greeting() {
  final h = DateTime.now().hour;
  return h < 12 ? 'Good Morning' : (h < 17 ? 'Good Afternoon' : 'Good Evening');
}

String _n(num v) => v % 1 == 0 ? '${v.toInt()}' : v.toStringAsFixed(1);

class _Data {
  final Map<String, List<Rec>> all;
  final List<Alert> alerts;
  _Data(this.all, this.alerts);
}

Future<_Data> _load() async => _Data({'actbooking': await Store.list(tActbooking), 'charge': await Store.list(tCharge), 'payment': await Store.list(tPayment), 'room': await Store.list(tRoom), 'stay': await Store.list(tStay), 'task': await Store.list(tTask)}, await loadAlerts());

/// The dashboard: attention items, the at-a-glance figures and the modules.
/// [open] shows a screen (phone: pushes a page; Windows: opens it in the content area).
class DashboardBody extends StatelessWidget {
  final void Function(Widget) open;
  final bool showTools;
  const DashboardBody({super.key, required this.open, this.showTools = true});

  @override
  Widget build(BuildContext context) {
    return Live<_Data>(load: _load, builder: (c, d) => _Content(d, open, showTools));
  }
}

class _Content extends StatelessWidget {
  final _Data d;
  final void Function(Widget) open;
  final bool showTools;
  const _Content(this.d, this.open, this.showTools);

  @override
  Widget build(BuildContext context) {
    final app = AppState.instance;
    final first = app.userName.split(' ').first;
    final stats = <(String, String, IconData, Color)>[
      ('Villas and cottages vacant', '${(d.all['room'] ?? const <Rec>[]).where((r) => r.s('status') == 'Vacant').length}', Icons.meeting_room_rounded, const Color(0xFF2EA66B)),
      ('Villas and cottages occupied', '${(d.all['room'] ?? const <Rec>[]).where((r) => r.s('status') == 'Occupied').length}', Icons.bed_rounded, const Color(0xFF2F6AE0)),
      ('Villas and cottages to clean', '${(d.all['room'] ?? const <Rec>[]).where((r) => r.s('status') == 'Dirty').length}', Icons.cleaning_services_rounded, const Color(0xFFF08A24)),
      ('Arrivals today', '${(d.all['stay'] ?? const <Rec>[]).where((r) => (r.s('status') == 'Booked' || r.s('status') == 'Approved') && daysTo(r.s('checkIn')) == 0).length}', Icons.login_rounded, const Color(0xFF2EA66B)),
      ('Departures today', '${(d.all['stay'] ?? const <Rec>[]).where((r) => r.s('status') == 'Checked in' && daysTo(r.s('checkOut')) == 0).length}', Icons.logout_rounded, const Color(0xFFF08A24)),
      ('Overstaying', '${(d.all['stay'] ?? const <Rec>[]).where((r) => r.s('status') == 'Checked in' && stayAlert(r) == 3).length}', Icons.warning_amber_rounded, const Color(0xFFE5484D)),
      ('Bills unpaid', '${(d.all['stay'] ?? const <Rec>[]).where((r) => (r.s('status') == 'Checked in' || r.s('status') == 'Checked out') && num_(r, 'balance') > 0.5).length}', Icons.payments_rounded, const Color(0xFFE5484D)),
    ];
    final mods = visibleModules();
    final w = MediaQuery.of(context).size.width;
    final cols = w > 1100 ? 6 : (w > 760 ? 5 : 3);
    final red = d.alerts.where((a) => a.level == 3).length;
    return ListView(padding: const EdgeInsets.fromLTRB(20, 22, 20, 110), children: [
      Text('Hi, $first', style: TextStyle(color: Theme.of(context).colorScheme.outline, fontSize: 14)),
      const SizedBox(height: 2),
      Text(greeting(), style: serif(36)),
      const SizedBox(height: 14),
      GestureDetector(onTap: () => open(const SearchScreen()), child: AbsorbPointer(child: TextField(decoration: searchDecoration('Search guests, rooms, receipts ...')))),
      const SizedBox(height: 14),
      if (d.alerts.isNotEmpty)
        Material(
          color: (red > 0 ? const Color(0xFFFFDADA) : const Color(0xFFFFE8CC)), borderRadius: BorderRadius.circular(22),
          child: InkWell(
            borderRadius: BorderRadius.circular(22), onTap: () => open(const NotificationsScreen()),
            child: Padding(padding: const EdgeInsets.all(14), child: Row(children: [
              Icon(Icons.notifications_active_rounded, color: red > 0 ? const Color(0xFFE5484D) : const Color(0xFFF08A24)),
              const SizedBox(width: 12),
              Expanded(child: Text('${d.alerts.length} thing${d.alerts.length == 1 ? '' : 's'} need your attention${red > 0 ? ' ($red overdue / expired)' : ''}', style: const TextStyle(fontWeight: FontWeight.w700, color: Colors.black87))),
              const Icon(Icons.chevron_right, color: Colors.black54),
            ])),
          ),
        ),
      const SizedBox(height: 20),
      Row(children: [
        Expanded(child: Text('At a Glance', style: serif(24))),
        if (Perms.reports) TextButton(onPressed: () => open(const ReportsScreen()), child: const Text('Reports')),
      ]),
      const SizedBox(height: 10),
      Wrap(spacing: 12, runSpacing: 12, children: [for (final x in stats) _Stat(x.$1, x.$2, x.$3, x.$4, w > 760 ? 3 : 2)]),
      if (d.alerts.isNotEmpty) ...[
        const SizedBox(height: 22),
        Text('Needs attention', style: serif(24)),
        const SizedBox(height: 8),
        for (final a in d.alerts.take(5))
          RowCard(
            onTap: () => a.onTap(context)?.call(),
            child: ListTile(
              leading: CircleAvatar(backgroundColor: alertTint(a.level), child: Icon(a.icon, color: alertColor(a.level))),
              title: Text(a.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(a.body, maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: const Icon(Icons.chevron_right),
            ),
          ),
      ],
      if (showTools) ...[
        const SizedBox(height: 22),
        Text('Tools', style: serif(24)),
        const SizedBox(height: 12),
        GridView.count(
          crossAxisCount: cols, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), childAspectRatio: 0.95, mainAxisSpacing: 12, crossAxisSpacing: 12,
          children: [for (final m in mods) _ModuleTile(m, open)],
        ),
      ],
      const SizedBox(height: 14),
      Align(alignment: Alignment.center, child: SyncChip(onTap: () => open(const SyncScreen()))),
    ]);
  }
}

class _Stat extends StatelessWidget {
  final String label, value;
  final IconData icon;
  final Color color;
  final int perRow;
  const _Stat(this.label, this.value, this.icon, this.color, this.perRow);
  @override
  Widget build(BuildContext context) {
    final avail = (MediaQuery.of(context).size.width > 1060 ? MediaQuery.of(context).size.width - 280 : MediaQuery.of(context).size.width).clamp(0, 1040) - 40;
    final w = (avail - 12 * (perRow - 1)) / perRow;
    return Container(
      width: w, padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: cardColor(context), borderRadius: BorderRadius.circular(22), boxShadow: softShadow(context)),
      child: Row(children: [
        CircleAvatar(radius: 20, backgroundColor: color.withValues(alpha: 0.15), child: Icon(icon, color: color, size: 22)),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(value, style: serif(22))),
          Text(label, maxLines: 2, style: const TextStyle(fontSize: 11, color: Color(0xFF8795B0))),
        ])),
      ]),
    );
  }
}

class _ModuleTile extends StatelessWidget {
  final Module m;
  final void Function(Widget) open;
  const _ModuleTile(this.m, this.open);
  @override
  Widget build(BuildContext context) {
    Widget icon = CircleAvatar(radius: 26, backgroundColor: m.color.withValues(alpha: 0.16), child: Icon(m.icon, color: m.color, size: 28));
    if (m.badge) {
      icon = ValueListenableBuilder<int>(valueListenable: Users.pending, builder: (_, n, child) => Badge(isLabelVisible: n > 0, label: Text('$n'), child: child), child: icon);
    }
    return Material(
      color: cardColor(context), borderRadius: BorderRadius.circular(24), elevation: isDark(context) ? 0 : 3, shadowColor: brandBlue.withValues(alpha: 0.18),
      child: InkWell(
        borderRadius: BorderRadius.circular(24), onTap: () => open(m.build()),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          icon, const SizedBox(height: 8),
          Text(m.label, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5)),
        ]),
      ),
    );
  }
}
