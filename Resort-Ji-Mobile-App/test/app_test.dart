import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:resort_ji/core/app_state.dart';
import 'package:resort_ji/core/db.dart';
import 'package:resort_ji/core/report_data.dart';
import 'package:resort_ji/core/store.dart';
import 'package:resort_ji/core/util.dart';
import 'package:resort_ji/screens/dashboard.dart';
import 'package:resort_ji/screens/forms.dart';
import 'package:resort_ji/screens/notifications_screen.dart';
import 'package:resort_ji/screens/reports_screen.dart';
import 'package:resort_ji/ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final ids = <String, String>{};
final samples = <String, Map<String, dynamic>>{
    tRoom: {"roomNo": "101", "type": "Cottage", "floor": "1", "capacity": 2, "tariff": 2500, "status": "Vacant"},
    tStay: {"no": "RSV-2026-0001", "guest": "Ravi Kumar", "mobile": "9555555561", "roomName": "101", "persons": 2, "checkIn": "2030-01-10", "checkOut": "2030-01-12", "nights": 2, "tariff": 2500, "roomTotal": 5000, "taxPct": 12, "total": 5600, "balance": 5600, "status": "Booked"},
    tCharge: {"stayName": "Ravi Kumar", "kind": "Restaurant", "description": "Dinner", "date": "2026-11-25", "qty": 1, "rate": 600, "amount": 600},
    tPayment: {"no": "RCT-2026-0001", "stayName": "Ravi Kumar", "kind": "Advance", "amount": 1000, "mode": "Cash", "date": "2026-11-25"},
    tTask: {"roomName": "101", "task": "Cleaning", "date": "2026-11-25", "assignedTo": "Lakshmi", "status": "Open"},
    tActivity: {"name": "Infinity pool", "kind": "Pool", "price": 300, "capacity": 20, "slots": "9-11, 4-6"},
    tActbooking: {"activityName": "Infinity pool", "date": "2030-01-11", "slot": "9-11", "persons": 2, "amount": 600, "status": "Booked"},
};

Future<void> show(WidgetTester t, Widget w, {Size size = const Size(420, 900)}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  await t.runAsync(() async {
    await t.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), builder: (c, child) => SkyBackground(child: child!), home: KeyedSubtree(key: UniqueKey(), child: w)));
    for (var i = 0; i < 3; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 100));
    }
  });
  await t.pump(const Duration(milliseconds: 300));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final dir = await Directory.systemTemp.createTemp('ji_test');
    await databaseFactory.setDatabasesPath(dir.path);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (call) async => dir.path);
    final a = AppState.instance;
    a.session = {'mobile': '9000000001', 'name': 'Admin One', 'role': 'admin', 'status': 'approved', 'orgId': 'org1', 'local': true};
    a.org = {'id': 'org1', 'name': 'Grace Org', 'code': 'ABCDEFGH'};
    final u = await Store.save(tUnit, data: {'name': 'Main branch'});
    ids[tUnit] = u.id;
    for (final e in samples.entries) {
      final d = {...e.value};
      if (specs[e.key]!.field('unitId') != null) d['unitId'] = u.id;
      ids[e.key] = (await Store.save(e.key, data: d)).id;
    }
  });

  testWidgets('dashboard on a phone and on a wide window', (t) async {
    await show(t, Scaffold(body: DashboardBody(open: (_) {})));
    expect(find.text('At a Glance'), findsOneWidget);
    await show(t, Scaffold(body: DashboardBody(open: (_) {}, showTools: false)), size: const Size(1280, 800));
    expect(find.text('At a Glance'), findsOneWidget);
  });

  testWidgets('every list, detail and form renders', (t) async {
    for (final spec in specs.values) {
      await show(t, EntityListScreen(spec: spec));
      expect(find.byType(RecordRow), findsWidgets, reason: spec.plural);
      await show(t, EntityDetailScreen(id: ids[spec.type]!, spec: spec));
      expect(find.text(spec.title), findsWidgets, reason: spec.title);
      await show(t, EntityEditScreen(spec: spec, id: ids[spec.type]));
      expect(find.byType(TextFormField), findsWidgets, reason: spec.title);
    }
  });

  testWidgets('alerts and reports', (t) async {
    await show(t, const NotificationsScreen());
    await show(t, const ReportsScreen());
    for (final n in reportNames) {
      final r = await t.runAsync(() => buildReport(n, DateRange(DateTime(2000), DateTime(2100))));
      expect(r!.headers, isNotEmpty, reason: n);
    }
  });

  test('stay: clash, totals and room status', () async {
    final room = await Store.save(tRoom, data: {'roomNo': 'T1', 'tariff': 1000, 'capacity': 2, 'status': 'Vacant'});
    final a = await stayBefore({'guest': 'A', 'mobile': '9555555571', 'roomId': room.id, 'checkIn': '2031-05-01', 'checkOut': '2031-05-04', 'persons': 2, 'taxPct': 10, 'discount': 100, 'advance': 500, 'status': 'Booked'}, null);
    expect(a!['nights'], 3);
    expect(a['roomTotal'], 3000);
    expect(a['total'], 3190);
    expect(a['balance'], 2690);
    final s = await Store.save(tStay, data: a);
    expect(await stayBefore({'guest': 'B', 'mobile': '9555555572', 'roomId': room.id, 'checkIn': '2031-05-03', 'checkOut': '2031-05-05', 'status': 'Booked'}, null), isNull);
    expect(await stayBefore({'guest': 'C', 'mobile': '9555555573', 'roomId': room.id, 'checkIn': '2031-05-04', 'checkOut': '2031-05-05', 'status': 'Booked'}, null), isNotNull);
    expect(await stayBefore({'guest': 'D', 'mobile': '9555555574', 'roomId': room.id, 'persons': 5, 'checkIn': '2031-06-01', 'checkOut': '2031-06-02', 'status': 'Booked'}, null), isNull);
    final c = await chargeBefore({'stayId': s.id, 'rate': 200, 'qty': 3}, null);
    expect(c!['amount'], 600);
    await Store.save(tCharge, data: c);
    expect(num_((await Store.get(s.id))!, 'extras'), 600);
    final p = await paymentBefore({'stayId': s.id, 'amount': 1000, 'kind': 'Part payment'}, null);
    await Store.save(tPayment, data: p!);
    final after = (await Store.get(s.id))!;
    expect(num_(after, 'paid'), 1500);
    expect(num_(after, 'balance'), closeTo(3190 + 600 * 1.1 - 1500 - 0, 0.01) );
    await Store.save(tStay, id: s.id, data: {...after.data, 'status': 'Checked in'});
    expect((await Store.get(room.id))!.s('status'), 'Occupied');
    await Store.save(tStay, id: s.id, data: {...(await Store.get(s.id))!.data, 'status': 'Checked out'});
    expect((await Store.get(room.id))!.s('status'), 'Dirty');
  });
}
