import 'package:flutter/material.dart';

import 'app_state.dart';
import 'db.dart';
import 'perms.dart';
import 'store.dart';
import 'util.dart';
import '../widgets.dart';

// ====================================================================== record types
const tUnit = 'unit'; // branch / department: the scope a person is assigned to
const tRoom = 'room';
const tStay = 'stay';
const tCharge = 'charge';
const tPayment = 'payment';
const tTask = 'task';
const tActivity = 'activity';
const tActbooking = 'actbooking';
const tAudit = 'audit';
const tSettings = 'settings';
const entityTypes = {tUnit, tRoom, tStay, tCharge, tPayment, tTask, tActivity, tActbooking, tAudit, tSettings};
/// Types where the newest write simply wins (no conflict dialog).
const lastWriterWinsTypes = {tAudit, tSettings};
/// Types that must reach a new device before the records that refer to them.
const syncFirstTypes = {tUnit, tRoom, tStay};

// ====================================================================== field model
enum FT { text, multiline, number, money, date, time, choice, ref, multiref, flag, phone, email }

class Fld {
  final String key, label;
  final FT t;
  final List<String> opts;
  final String? ref; // record type this field points to
  final bool req;
  final String? hint;
  final String? def;
  const Fld(this.key, this.label, this.t, {this.opts = const [], this.ref, this.req = false, this.hint, this.def});
}

/// A one-tap workflow button on a record (Approve, Resolve, Check out ...): sets fields and saves.
class RecAction {
  final String label;
  final IconData icon;
  final Set<String>? roles; // null = anyone who may edit the record
  final bool Function(Rec) visible;
  final Map<String, dynamic> Function(Rec) apply;
  final String? confirm;
  const RecAction(this.label, this.icon, this.visible, this.apply, {this.roles, this.confirm});
}

/// Records of another type that point to this one (replies of a ticket, movements of an item ...), shown on the detail screen.
class ChildDef {
  final String type, refKey, label;
  const ChildDef(this.type, this.refKey, this.label);
}

typedef SpecBefore = Future<Map<String, dynamic>?> Function(Map<String, dynamic> data, Rec? existing);
typedef SpecAfter = Future<void> Function(Rec rec);

/// 0 = none, 1 = fine (green), 2 = soon (orange), 3 = overdue / expired (light red).
Color? alertTint(int level) => switch (level) { 3 => const Color(0xFFFFDADA), 2 => const Color(0xFFFFE8CC), 1 => const Color(0xFFDDF3E1), _ => null };
Color alertColor(int level) => switch (level) { 3 => const Color(0xFFE5484D), 2 => const Color(0xFFF08A24), _ => const Color(0xFF2EA66B) };

class Spec {
  final String type, title, plural;
  final IconData icon;
  final Color color;
  final List<Fld> fields;
  final String Function(Rec) titleOf;
  final String Function(Rec) subtitleOf;
  final String? statusKey; // field shown as a coloured chip
  final String? numberPrefix; // e.g. 'TKT' -> TKT-2026-001 in field `no`
  final String? dateKey; // used to sort
  final bool descending;
  final int Function(Rec)? alert; // colour coding of a row (see alertTint)
  final List<RecAction> actions;
  final List<ChildDef> children;
  final SpecBefore? beforeSave;
  final SpecAfter? afterSave;
  final int? alertRecent; // the Alerts screen only lists records of the last N days (history types)
  final String? privType; // (not used by the generated apps)
  final List<Fld> privFields;
  const Spec({
    required this.type, required this.title, required this.plural, required this.icon, required this.color, required this.fields,
    required this.titleOf, required this.subtitleOf, this.statusKey, this.numberPrefix, this.dateKey, this.descending = false,
    this.alert, this.actions = const [], this.children = const [], this.beforeSave, this.afterSave, this.alertRecent, this.privType, this.privFields = const [],
  });

  Fld? field(String k) {
    for (final f in [...fields, ...privFields]) {
      if (f.key == k) return f;
    }
    return null;
  }
}

String _s(Rec r, String k) => r.s(k);

/// 1234567.5 -> "12,34,567.50" (Indian digit grouping).
String money(num v) {
  final neg = v < 0;
  final parts = v.abs().toStringAsFixed(2).split('.');
  var i = parts[0];
  if (i.length > 3) {
    final last3 = i.substring(i.length - 3);
    var rest = i.substring(0, i.length - 3);
    final g = <String>[];
    while (rest.length > 2) {
      g.insert(0, rest.substring(rest.length - 2));
      rest = rest.substring(0, rest.length - 2);
    }
    if (rest.isNotEmpty) g.insert(0, rest);
    i = '${g.join(',')},$last3';
  }
  return '${neg ? '-' : ''}$i.${parts[1]}';
}

/// Colour of a status chip.
Color statusColor(String s) {
  const green = {'Active', 'Approved', 'Completed', 'Resolved', 'Closed', 'Done', 'Present', 'Received', 'Valid', 'Delivered', 'Paid', 'Available', 'Verified', 'Passed', 'Fixed'};
  const orange = {'Pending', 'Planned', 'Requested', 'Submitted', 'New', 'Open', 'In progress', 'In Progress', 'On hold', 'On Hold', 'Assigned', 'Waiting', 'Late', 'Half day', 'Draft', 'Scheduled', 'Due soon', 'Low stock'};
  const red = {'Rejected', 'Cancelled', 'Inactive', 'Absent', 'Overdue', 'Expired', 'Breached', 'Urgent', 'Failed', 'Out of stock', 'Suspended'};
  if (green.contains(s)) return const Color(0xFF2E9E5B);
  if (orange.contains(s)) return const Color(0xFFE08A00);
  if (red.contains(s)) return const Color(0xFFD64545);
  return const Color(0xFF3F7FEA);
}

double num_(Rec r, String k) => double.tryParse(r.s(k)) ?? 0;
String _joinNonEmpty(Iterable<String> a, [String sep = ' · ']) => a.where((x) => x.trim().isNotEmpty).join(sep);
int daysTo(String? date) {
  final d = parseDate(date);
  return d == null ? 99999 : d.difference(today()).inDays;
}
/// Light red when the date has passed, orange when it is within [soon] days, green otherwise (0 when there is no date).
int dateAlert(String? date, [int soon = 10]) {
  if (date == null || date.isEmpty) return 0;
  final n = daysTo(date);
  return n < 0 ? 3 : (n <= soon ? 2 : 1);
}

// ====================================================================== choices
const roomTypes = ['Cottage', 'Villa', 'Pool villa', 'Suite'];
const roomStatuses = ['Vacant', 'Occupied', 'Dirty', 'Maintenance'];
const stayStatuses = ['Booked', 'Checked in', 'Checked out', 'Cancelled'];
const sources = ['Walk-in', 'Phone', 'Website', 'Travel agent', 'Online portal', 'Other'];
const chargeKinds = ['Restaurant', 'Spa', 'Banquet', 'Laundry', 'Transport', 'Other'];
const payKinds = ['Advance', 'Part payment', 'Final settlement', 'Refund'];
const modes = ['Cash', 'UPI', 'Card', 'Bank transfer', 'Other'];
const taskKinds = ['Cleaning', 'Linen change', 'Maintenance', 'Inspection', 'Lost and found'];
const taskStatuses = ['Open', 'Done'];
const actStatuses = ['Booked', 'Done', 'Cancelled'];
const actKinds = ['Pool', 'Spa', 'Adventure', 'Dining', 'Event', 'Other'];

final specUnit = Spec(
  type: tUnit, title: 'Resort', plural: 'Resorts', icon: Icons.apartment_rounded, color: const Color(0xFF8B6CF0),
  fields: const [
    Fld('name', 'Name', FT.text, req: true),
    Fld('code', 'Code', FT.text),
    Fld('address', 'Address / location', FT.multiline),
    Fld('head', 'Head / in-charge', FT.text),
  ],
  titleOf: (r) => _s(r, 'name'), subtitleOf: (r) => _joinNonEmpty([_s(r, 'code'), _s(r, 'head')]),
);

final specRoom = Spec(
  type: tRoom, title: 'Villa / cottage', plural: 'Villas and cottages', icon: Icons.bed_rounded, color: const Color(0xFF2F6AE0),
  fields: [
    Fld('roomNo', 'Villa / cottage number', FT.text, req: true),
    Fld('type', 'Type', FT.choice, opts: roomTypes, def: 'Cottage'),
    Fld('floor', 'Floor', FT.text),
    Fld('capacity', 'Capacity (persons)', FT.number, def: '2'),
    Fld('tariff', 'Tariff per night', FT.money, req: true),
    Fld('seasonTariff', 'Season tariff', FT.money),
    Fld('seasonFrom', 'Season from', FT.date),
    Fld('seasonTo', 'Season to', FT.date),
    Fld('amenities', 'Amenities', FT.text),
    Fld('status', 'Status', FT.choice, opts: roomStatuses, def: 'Vacant'),
    Fld('unitId', 'Resort', FT.ref, ref: tUnit),
  ],
  titleOf: (r) => _joinNonEmpty([r.s('roomNo'), r.s('type')], ' - '),
  subtitleOf: (r) => _joinNonEmpty([money(num_(r, 'tariff')), r.s('capacity').isEmpty ? '' : r.s('capacity') + ' persons', r.s('status')]),
  statusKey: 'status',
  alert: (r) => roomAlert(r),
  beforeSave: roomBefore,
  actions: [
      RecAction('Mark clean', Icons.cleaning_services_rounded, (r) => r.s('status') == 'Dirty', (r) => {'status': 'Vacant'}, roles: {'org_admin', 'gm', 'housekeeping', 'frontoffice'}, confirm: 'Mark this room clean and vacant?', ),
      RecAction('Needs cleaning', Icons.cleaning_services_outlined, (r) => r.s('status') == 'Vacant', (r) => {'status': 'Dirty'}, roles: {'org_admin', 'gm', 'housekeeping', 'frontoffice'}, ),
      RecAction('Under maintenance', Icons.build_rounded, (r) => r.s('status') == 'Vacant' || r.s('status') == 'Dirty', (r) => {'status': 'Maintenance'}, roles: {'org_admin', 'gm', 'housekeeping', 'frontoffice'}, confirm: 'Take this room out of use?', ),
      RecAction('Back in use', Icons.check_circle_outline, (r) => r.s('status') == 'Maintenance', (r) => {'status': 'Dirty'}, roles: {'org_admin', 'gm', 'housekeeping', 'frontoffice'}, ),
    ],
  children: [ChildDef(tStay, 'roomId', 'Stays'), ChildDef(tTask, 'roomId', 'Housekeeping')],
);

final specStay = Spec(
  type: tStay, title: 'Stay', plural: 'Bookings and stays', icon: Icons.hotel_rounded, color: const Color(0xFF2EA66B),
  fields: [
    Fld('guest', 'Guest name', FT.text, req: true),
    Fld('mobile', 'Mobile', FT.phone, req: true),
    Fld('idProof', 'ID proof (type and number)', FT.text),
    Fld('roomId', 'Villa / cottage', FT.ref, ref: tRoom, req: true),
    Fld('persons', 'Persons', FT.number, def: '1'),
    Fld('checkIn', 'Check-in date', FT.date, req: true),
    Fld('checkOut', 'Check-out date', FT.date, req: true),
    Fld('source', 'Source', FT.choice, opts: sources, def: 'Walk-in'),
    Fld('tariff', 'Tariff per night', FT.money, hint: 'Leave empty to use the room tariff'),
    Fld('nights', 'Nights', FT.number, hint: 'Worked out for you'),
    Fld('roomTotal', 'Room charge', FT.money, hint: 'Worked out for you'),
    Fld('discount', 'Discount', FT.money),
    Fld('taxPct', 'Tax %', FT.number, def: '18'),
    Fld('extras', 'Charges added (folio)', FT.money, hint: 'Worked out for you'),
    Fld('advance', 'Advance paid', FT.money),
    Fld('paid', 'Total paid', FT.money, hint: 'Worked out for you'),
    Fld('total', 'Bill total', FT.money, hint: 'Worked out for you'),
    Fld('balance', 'Balance', FT.money, hint: 'Worked out for you'),
    Fld('status', 'Status', FT.choice, opts: stayStatuses, def: 'Booked'),
    Fld('notes', 'Notes', FT.multiline),
    Fld('unitId', 'Resort', FT.ref, ref: tUnit),
  ],
  titleOf: (r) => r.s('guest'),
  subtitleOf: (r) => _joinNonEmpty([r.s('roomName'), fmtDate(r.s('checkIn')) + ' - ' + fmtDate(r.s('checkOut')), r.s('status'), num_(r, 'balance') > 0.5 ? 'due ' + money(num_(r, 'balance')) : '']),
  statusKey: 'status',
  numberPrefix: 'RSV',
  dateKey: 'checkIn',
  descending: true,
  alert: (r) => stayAlert(r),
  beforeSave: stayBefore,
  afterSave: stayAfter,
  actions: [
      RecAction('Check in', Icons.login_rounded, (r) => r.s('status') == 'Booked' || r.s('status') == 'Approved', (r) => {'status': 'Checked in'}, roles: {'org_admin', 'gm', 'frontoffice'}, confirm: 'Check this guest in now?', ),
      RecAction('Check out', Icons.logout_rounded, (r) => r.s('status') == 'Checked in' && num_(r, 'balance') <= 0.5, (r) => {'status': 'Checked out'}, roles: {'org_admin', 'gm', 'frontoffice'}, confirm: 'Check this guest out? The room becomes dirty.', ),
      RecAction('Check out (balance pending)', Icons.logout_rounded, (r) => r.s('status') == 'Checked in' && num_(r, 'balance') > 0.5, (r) => {'status': 'Checked out'}, roles: {'org_admin', 'gm'}, confirm: 'Check out although a balance is pending?', ),
      RecAction('Cancel', Icons.cancel_outlined, (r) => r.s('status') == 'Booked' || r.s('status') == 'Approved' || r.s('status') == 'Requested', (r) => {'status': 'Cancelled'}, roles: {'org_admin', 'gm', 'frontoffice'}, confirm: 'Cancel this booking?', ),
    ],
  children: [ChildDef(tCharge, 'stayId', 'Folio charges'), ChildDef(tPayment, 'stayId', 'Payments'), ChildDef(tActbooking, 'stayId', 'Activities')],
);

final specCharge = Spec(
  type: tCharge, title: 'Charge', plural: 'Folio charges', icon: Icons.receipt_long_rounded, color: const Color(0xFFF08A24),
  fields: [
    Fld('stayId', 'Stay', FT.ref, ref: tStay, req: true),
    Fld('kind', 'Type', FT.choice, opts: chargeKinds, def: 'Restaurant'),
    Fld('description', 'Description', FT.text),
    Fld('date', 'Date', FT.date),
    Fld('qty', 'Quantity', FT.number, def: '1'),
    Fld('rate', 'Rate', FT.money, req: true),
    Fld('amount', 'Amount', FT.money, hint: 'Worked out for you'),
    Fld('unitId', 'Resort', FT.ref, ref: tUnit),
  ],
  titleOf: (r) => _joinNonEmpty([r.s('stayName'), r.s('kind')], ' - '),
  subtitleOf: (r) => _joinNonEmpty([r.s('description'), money(num_(r, 'amount')), fmtDate(r.s('date'))]),
  dateKey: 'date',
  descending: true,
  alert: (r) => 1,
  beforeSave: chargeBefore,
  afterSave: folioAfter,
);

final specPayment = Spec(
  type: tPayment, title: 'Payment', plural: 'Payments and receipts', icon: Icons.payments_rounded, color: const Color(0xFFE5484D),
  fields: [
    Fld('stayId', 'Stay', FT.ref, ref: tStay, req: true),
    Fld('kind', 'Type', FT.choice, opts: payKinds, def: 'Part payment'),
    Fld('amount', 'Amount', FT.money, req: true),
    Fld('mode', 'Payment mode', FT.choice, opts: modes, def: 'Cash'),
    Fld('date', 'Date', FT.date),
    Fld('notes', 'Notes', FT.text),
    Fld('unitId', 'Resort', FT.ref, ref: tUnit),
  ],
  titleOf: (r) => _joinNonEmpty([r.s('no'), r.s('stayName')], ' - '),
  subtitleOf: (r) => _joinNonEmpty([r.s('kind'), money(num_(r, 'amount')), r.s('mode'), fmtDate(r.s('date'))]),
  numberPrefix: 'RCT',
  dateKey: 'date',
  descending: true,
  alert: (r) => r.s('kind') == 'Refund' ? 2 : 1,
  beforeSave: paymentBefore,
  afterSave: folioAfter,
);

final specTask = Spec(
  type: tTask, title: 'Housekeeping task', plural: 'Housekeeping', icon: Icons.cleaning_services_rounded, color: const Color(0xFF8B6CF0),
  fields: [
    Fld('roomId', 'Villa / cottage', FT.ref, ref: tRoom, req: true),
    Fld('task', 'Task', FT.choice, opts: taskKinds, def: 'Cleaning'),
    Fld('date', 'Date', FT.date),
    Fld('assignedTo', 'Assigned to', FT.text),
    Fld('notes', 'Notes', FT.text),
    Fld('status', 'Status', FT.choice, opts: taskStatuses, def: 'Open'),
    Fld('unitId', 'Resort', FT.ref, ref: tUnit),
  ],
  titleOf: (r) => _joinNonEmpty([r.s('roomName'), r.s('task')], ' - '),
  subtitleOf: (r) => _joinNonEmpty([r.s('assignedTo'), fmtDate(r.s('date')), r.s('status')]),
  statusKey: 'status',
  dateKey: 'date',
  descending: true,
  alert: (r) => r.s('status') == 'Done' ? 1 : (r.s('date').isNotEmpty && daysTo(r.s('date')) < 0 ? 3 : 2),
  beforeSave: taskBefore,
  afterSave: taskAfter,
  actions: [
      RecAction('Done', Icons.task_alt, (r) => r.s('status') == 'Open', (r) => {'status': 'Done'}, roles: {'org_admin', 'gm', 'housekeeping', 'frontoffice'}, confirm: 'Mark this task done?', ),
    ],
);

final specActivity = Spec(
  type: tActivity, title: 'Activity', plural: 'Activities and amenities', icon: Icons.pool_rounded, color: const Color(0xFF2F6AE0),
  fields: [
    Fld('name', 'Activity', FT.text, req: true),
    Fld('kind', 'Type', FT.choice, opts: actKinds, def: 'Pool'),
    Fld('price', 'Price per person', FT.money, req: true),
    Fld('capacity', 'Places per slot', FT.number, def: '10'),
    Fld('slots', 'Slot timings', FT.text),
    Fld('unitId', 'Resort', FT.ref, ref: tUnit),
  ],
  titleOf: (r) => r.s('name'),
  subtitleOf: (r) => _joinNonEmpty([r.s('kind'), money(num_(r, 'price')) + ' per person', r.s('capacity') + ' places', r.s('slots')]),
  children: [ChildDef(tActbooking, 'activityId', 'Bookings')],
);

final specActbooking = Spec(
  type: tActbooking, title: 'Activity booking', plural: 'Activity bookings', icon: Icons.event_available_rounded, color: const Color(0xFF2EA66B),
  fields: [
    Fld('activityId', 'Activity', FT.ref, ref: tActivity, req: true),
    Fld('stayId', 'Stay (to add to the bill)', FT.ref, ref: tStay),
    Fld('date', 'Date', FT.date, req: true),
    Fld('slot', 'Slot', FT.text),
    Fld('persons', 'Persons', FT.number, def: '1'),
    Fld('amount', 'Amount', FT.money, hint: 'Worked out for you'),
    Fld('status', 'Status', FT.choice, opts: actStatuses, def: 'Booked'),
    Fld('unitId', 'Resort', FT.ref, ref: tUnit),
  ],
  titleOf: (r) => _joinNonEmpty([r.s('activityName'), fmtDate(r.s('date'))], ' - '),
  subtitleOf: (r) => _joinNonEmpty([r.s('slot'), '${r.s('persons')} persons', money(num_(r, 'amount')), r.s('status')]),
  statusKey: 'status',
  dateKey: 'date',
  descending: true,
  alert: (r) => r.s('status') == 'Cancelled' ? 0 : 1,
  beforeSave: actBefore,
  afterSave: actAfter,
  actions: [
      RecAction('Done', Icons.task_alt, (r) => r.s('status') == 'Booked', (r) => {'status': 'Done'}, roles: {'org_admin', 'gm', 'frontoffice', 'activities'}, ),
      RecAction('Cancel', Icons.cancel_outlined, (r) => r.s('status') == 'Booked', (r) => {'status': 'Cancelled'}, roles: {'org_admin', 'gm', 'frontoffice', 'activities'}, confirm: 'Cancel this booking?', ),
    ],
);

final Map<String, Spec> specs = {
  tUnit: specUnit,
  tRoom: specRoom,
  tStay: specStay,
  tCharge: specCharge,
  tPayment: specPayment,
  tTask: specTask,
  tActivity: specActivity,
  tActbooking: specActbooking,
};

/// Choices a person may pick (approvals can only be given by the right roles; the spreadsheet script refuses them from anyone else).
List<String> domainOptions(Spec spec, Fld f, Map<String, dynamic> v) {
  if (spec.type == tPayment && f.key == 'kind' && !Perms.hasAny({'org_admin', 'gm'})) return [for (final o in f.opts) if (o != 'Refund') o];
  return f.opts;
}

/// Called when a field changes in a form (dependent choices).
void domainOnChange(Spec spec, String key, Map<String, dynamic> v) {
}


// ====================================================================== stay rules
void _say(String m) {
  final c = navKey.currentContext;
  if (c != null) toast(c, m);
}

double _n(dynamic v) => double.tryParse('${v ?? ''}') ?? 0;
bool _activeStay(String s) => s == 'Requested' || s == 'Approved' || s == 'Booked' || s == 'Checked in';

int _daysBetween(String a, String b) {
  final x = DateTime.tryParse(a), y = DateTime.tryParse(b);
  if (x == null || y == null) return 0;
  return y.difference(x).inDays;
}

/// Light red = overstaying / arrival missed / bill unpaid after check-out, orange = arriving or leaving within 7 days.
int stayAlert(Rec r) {
  final s = r.s('status');
  if (s == 'Cancelled' || s == 'Rejected') return 0;
  if (s == 'Checked out') return num_(r, 'balance') > 0.5 ? 3 : 1;
  if (s == 'Checked in') return r.s('checkOut').isEmpty ? 1 : (daysTo(r.s('checkOut')) < 0 ? 3 : (daysTo(r.s('checkOut')) <= 7 ? 2 : 1));
  if (r.s('checkIn').isEmpty) return 1;
  return daysTo(r.s('checkIn')) < 0 ? 3 : (daysTo(r.s('checkIn')) <= 7 ? 2 : 1);
}

int roomAlert(Rec r) {
  final s = r.s('status');
  if (s == 'Maintenance') return 3;
  if (s == 'Dirty') return 2;
  return s == 'Occupied' ? 1 : 0;
}

/// folio figures of a stay: extras (charges + activities), paid (advance + payments - refunds), total and balance.
Future<Map<String, dynamic>> _folio(Map<String, dynamic> d, String? stayId) async {
  var extras = 0.0, paid = _n(d['advance']);
  if (stayId != null) {
    for (final c in await Store.list(tCharge)) {
      if (c.s('stayId') == stayId) extras += num_(c, 'amount');
    }
    for (final p in await Store.list(tPayment)) {
      if (p.s('stayId') != stayId) continue;
      paid += p.s('kind') == 'Refund' ? -num_(p, 'amount') : num_(p, 'amount');
    }
    for (final b in await Store.list(tActbooking)) {
      if (b.s('stayId') == stayId && b.s('status') != 'Cancelled') extras += num_(b, 'amount');
    }
  }
  final room = _n(d['roomTotal']);
  final taxable = room + extras - _n(d['discount']);
  final total = double.parse((taxable * (1 + _n(d['taxPct']) / 100)).toStringAsFixed(2));
  return {'extras': extras, 'paid': paid, 'total': total, 'balance': double.parse((total - paid).toStringAsFixed(2))};
}

Future<Map<String, dynamic>?> roomBefore(Map<String, dynamic> data, Rec? existing) async {
  if (_n(data['tariff']) < 0) {
    _say('Tariff cannot be negative.');
    return null;
  }
  if (existing == null) {
    final dup = (await Store.list(tRoom)).where((x) => x.s('roomNo').toLowerCase() == '${data['roomNo']}'.toLowerCase() && x.s('unitId') == '${data['unitId'] ?? ''}');
    if (dup.isNotEmpty) {
      _say('Room ${data['roomNo']} already exists.');
      return null;
    }
  }
  return data;
}

Future<Map<String, dynamic>?> stayBefore(Map<String, dynamic> data, Rec? existing) async {
  data['mobile'] = normMobile('${data['mobile'] ?? ''}');
  final room = await Store.get('${data['roomId'] ?? ''}');
  if (room == null) {
    _say('Choose the room.');
    return null;
  }
  if ('${data['unitId'] ?? ''}'.isEmpty) data['unitId'] = room.s('unitId');
  final ci = '${data['checkIn'] ?? ''}', co = '${data['checkOut'] ?? ''}';
  if (ci.isEmpty || co.isEmpty) {
    _say('Enter the check-in and check-out dates.');
    return null;
  }
  if (co.compareTo(ci) < 0) {
    _say('Check-out is before check-in.');
    return null;
  }
  final st = '${data['status']}';
  if (_activeStay(st)) {
    if (room.s('status') == 'Maintenance') {
      _say('Room ${room.s('roomNo')} is under maintenance.');
      return null;
    }
    final cap = int.tryParse(room.s('capacity')) ?? 0;
    final persons = int.tryParse('${data['persons'] ?? ''}') ?? 1;
    if (cap > 0 && persons > cap) {
      _say('Room ${room.s('roomNo')} takes $cap persons only.');
      return null;
    }
    for (final o in await Store.list(tStay)) {
      if (o.id == existing?.id || o.s('roomId') != room.id || !_activeStay(o.s('status'))) continue;
      if (ci.compareTo(o.s('checkOut')) < 0 && o.s('checkIn').compareTo(co) < 0) {
        _say('Room ${room.s('roomNo')} is already taken from ${fmtDate(o.s('checkIn'))} to ${fmtDate(o.s('checkOut'))}.');
        return null;
      }
    }
  }
  final nights = _daysBetween(ci, co) < 1 ? 1 : _daysBetween(ci, co);
  data['nights'] = nights;
  if (_n(data['tariff']) <= 0) {
    var t = _n(room.s('tariff'));
    final sf = room.s('seasonFrom'), stt = room.s('seasonTo');
    if (_n(room.s('seasonTariff')) > 0 && sf.isNotEmpty && stt.isNotEmpty && ci.compareTo(sf) >= 0 && ci.compareTo(stt) <= 0) t = _n(room.s('seasonTariff'));
    data['tariff'] = t;
  }
  data['roomTotal'] = double.parse((nights * _n(data['tariff'])).toStringAsFixed(2));
  if (existing == null && _n(data['advance']) > 0 && _n(data['advance']) > _n(data['roomTotal']) * 2 + 1) {
    _say('Advance is more than twice the room charge. Check the amount.');
    return null;
  }
  data.addAll(await _folio(data, existing?.id));
  return data;
}

/// Keeps the room status in step with the stay.
Future<void> stayAfter(Rec r) async {
  final room = await Store.get(r.s('roomId'));
  if (room == null) return;
  final s = r.s('status');
  String? st;
  if (s == 'Checked in' && room.s('status') != 'Occupied') st = 'Occupied';
  if ((s == 'Checked out' || s == 'Cancelled') && room.s('status') == 'Occupied') {
    final other = (await Store.list(tStay)).any((x) => x.id != r.id && x.s('roomId') == room.id && x.s('status') == 'Checked in');
    if (!other) st = s == 'Checked out' ? 'Dirty' : 'Vacant';
  }
  if (st != null) await Store.save(tRoom, id: room.id, data: {...room.data, 'status': st}, audit: false);
}

Future<void> _refresh(String stayId) async {
  final st = await Store.get(stayId);
  if (st == null) return;
  final f = await _folio(st.data, st.id);
  if (f['extras'] != _n(st.s('extras')) || f['paid'] != _n(st.s('paid')) || f['balance'] != _n(st.s('balance'))) {
    await Store.save(tStay, id: st.id, data: {...st.data, ...f}, audit: false);
  }
}

Future<void> folioAfter(Rec r) async => _refresh(r.s('stayId'));

Future<Map<String, dynamic>?> _stayOf(Map<String, dynamic> data) async {
  final st = await Store.get('${data['stayId'] ?? ''}');
  if (st == null) {
    _say('Choose the stay.');
    return null;
  }
  if (st.s('status') == 'Cancelled' || st.s('status') == 'Rejected') {
    _say('This stay is cancelled.');
    return null;
  }
  data['guestName'] = st.s('guest');
  if ('${data['unitId'] ?? ''}'.isEmpty) data['unitId'] = st.s('unitId');
  return data;
}

Future<Map<String, dynamic>?> chargeBefore(Map<String, dynamic> data, Rec? existing) async {
  if (await _stayOf(data) == null) return null;
  final st = await Store.get('${data['stayId']}');
  if (st!.s('status') == 'Checked out' && existing == null) {
    _say('This guest has checked out. Re-open the stay to add charges.');
    return null;
  }
  final qty = _n(data['qty']) <= 0 ? 1.0 : _n(data['qty']);
  data['qty'] = qty;
  data['amount'] = double.parse((qty * _n(data['rate'])).toStringAsFixed(2));
  if (_n(data['amount']) <= 0) {
    _say('Enter the rate.');
    return null;
  }
  if ('${data['date'] ?? ''}'.isEmpty) data['date'] = dateStr(today());
  return data;
}

Future<Map<String, dynamic>?> paymentBefore(Map<String, dynamic> data, Rec? existing) async {
  if (await _stayOf(data) == null) return null;
  if (_n(data['amount']) <= 0) {
    _say('Enter the amount.');
    return null;
  }
  if ('${data['date'] ?? ''}'.isEmpty) data['date'] = dateStr(today());
  return data;
}

Future<Map<String, dynamic>?> taskBefore(Map<String, dynamic> data, Rec? existing) async {
  final room = await Store.get('${data['roomId'] ?? ''}');
  if ('${data['unitId'] ?? ''}'.isEmpty) data['unitId'] = room?.s('unitId') ?? '';
  if ('${data['date'] ?? ''}'.isEmpty) data['date'] = dateStr(today());
  return data;
}

/// Finishing a cleaning task frees a dirty room.
Future<void> taskAfter(Rec r) async {
  if (r.s('status') != 'Done' || r.s('task') != 'Cleaning') return;
  final room = await Store.get(r.s('roomId'));
  if (room != null && room.s('status') == 'Dirty') await Store.save(tRoom, id: room.id, data: {...room.data, 'status': 'Vacant'}, audit: false);
}

Future<Map<String, dynamic>?> actBefore(Map<String, dynamic> data, Rec? existing) async {
  final a = await Store.get('${data['activityId'] ?? ''}');
  if (a == null) {
    _say('Choose the activity.');
    return null;
  }
  final persons = int.tryParse('${data['persons'] ?? ''}') ?? 1;
  if ('${data['status']}' != 'Cancelled') {
    final cap = int.tryParse(a.s('capacity')) ?? 0;
    var used = 0;
    for (final b in await Store.list(tActbooking)) {
      if (b.id == existing?.id || b.s('activityId') != a.id || b.s('date') != '${data['date']}' || b.s('slot') != '${data['slot'] ?? ''}' || b.s('status') == 'Cancelled') continue;
      used += int.tryParse(b.s('persons')) ?? 1;
    }
    if (cap > 0 && used + persons > cap) {
      _say('Only ${cap - used} places are left in this slot.');
      return null;
    }
  }
  data['persons'] = persons;
  data['amount'] = double.parse((persons * num_(a, 'price')).toStringAsFixed(2));
  final st = await Store.get('${data['stayId'] ?? ''}');
  if (st != null) {
    data['guestName'] = st.s('guest');
    if ('${data['unitId'] ?? ''}'.isEmpty) data['unitId'] = st.s('unitId');
  }
  return data;
}

Future<void> actAfter(Rec r) async {
  if (r.s('stayId').isNotEmpty) await _refresh(r.s('stayId'));
}
