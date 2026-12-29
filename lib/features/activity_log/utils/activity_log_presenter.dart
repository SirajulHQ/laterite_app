import '../../../core/enums/enums.dart';
import '../../../core/utils/formatters.dart';
import '../../expenses/model/expense.dart';
import '../model/audit_log_entry.dart';

/// Resolves ids in an audit row to the names the user knows. Backed by the
/// repository's in-memory master data; anything unknown returns null.
class ActivityLookups {
  const ActivityLookups({
    this.customerName,
    this.productName,
    this.truckNumber,
    this.labourName,
  });

  final String? Function(String id)? customerName;
  final String? Function(String id)? productName;
  final String? Function(String id)? truckNumber;
  final String? Function(String id)? labourName;

  static const none = ActivityLookups();
}

/// One piece of an activity sentence; [bold] pieces are the actor and the
/// record identifier.
class ActivitySpan {
  const ActivitySpan(this.text, {this.bold = false});
  final String text;
  final bool bold;
}

/// One labelled value in the detail page's Record Snapshot.
class ActivityField {
  const ActivityField(this.label, this.value, {this.tone});
  final String label;
  final String value;

  /// Colour hint for money: positive (green) or negative (red).
  final ActivityTone? tone;
}

enum ActivityTone { positive, negative }

/// Turns an [AuditLogEntry] into the text the Activity Log screens show.
/// Pure: no Flutter, so every wording rule is unit-testable.
class ActivityPresenter {
  const ActivityPresenter(this.entry, [this.lookups = ActivityLookups.none]);

  final AuditLogEntry entry;
  final ActivityLookups lookups;

  Map<String, dynamic> get _data =>
      entry.newData ?? entry.oldData ?? const <String, dynamic>{};

  String get actor =>
      entry.actorName.trim().isEmpty ? 'Someone' : entry.actorName.trim();

  // ── Sentence ──────────────────────────────────────────────────────────────

  /// "Rafeek added load #CH-2048", "Anwar recorded payment #PY-902",
  /// "Faisal updated rate for 20mm Aggregate".
  List<ActivitySpan> sentence({bool includeActor = true}) {
    final identifier = this.identifier;
    final phrase = _verbPhrase();
    final spans = <ActivitySpan>[
      if (includeActor) ActivitySpan(actor, bold: true),
      ActivitySpan(includeActor ? ' $phrase' : _capitalise(phrase)),
      if (identifier != null) ActivitySpan(' $identifier', bold: true),
    ];
    return spans;
  }

  String sentenceText({bool includeActor = true}) =>
      sentence(includeActor: includeActor).map((s) => s.text).join();

  String _verbPhrase() {
    final table = entry.tableName;
    if (entry.action == AuditAction.update && table == 'products') {
      return _rateChanged ? 'updated rate for' : 'updated product';
    }
    final verb = switch (entry.action) {
      AuditAction.insert => table == 'payments' ? 'recorded' : 'added',
      AuditAction.update => 'updated',
      AuditAction.softDelete => 'deleted',
      AuditAction.restore => 'restored',
    };
    return '$verb ${_noun(table)}';
  }

  bool get _rateChanged {
    final oldRate = entry.oldData?['default_rate'];
    final newRate = entry.newData?['default_rate'];
    return oldRate != null && newRate != null && '$oldRate' != '$newRate';
  }

  static String _noun(String table) => switch (table) {
    'loads' => 'load',
    'payments' => 'payment',
    'customers' => 'customer',
    'trucks' => 'truck',
    'products' => 'product',
    'expenses' => 'expense',
    'labour' => 'worker',
    'labour_attendance' => 'attendance for',
    'labour_overtime_entries' => 'overtime for',
    'labour_advances' => 'advance for',
    'salary_payments' => 'salary payment for',
    _ => table.replaceAll('_', ' '),
  };

  /// The bold reference after the verb: challan / receipt number, a name or
  /// a plate. Null when the row carries none.
  String? get identifier {
    final d = _data;
    return switch (entry.tableName) {
      'loads' => _hash(d['challan_number']),
      'payments' => _hash(d['receipt_number']),
      'expenses' => _text(d['title']),
      'products' || 'customers' || 'labour' => _text(d['name']),
      'trucks' => _text(d['number']),
      'labour_attendance' ||
      'labour_overtime_entries' ||
      'labour_advances' ||
      'salary_payments' => _labour(d['labour_id']),
      _ => null,
    };
  }

  // ── List detail line ──────────────────────────────────────────────────────

  /// "Kottakkal Builders · 26.4 tons · 16 Dec 2026, 02:15 PM".
  String detailLine() {
    final d = _data;
    final parts = <String>[];
    void add(String? value) {
      if (value != null && value.isNotEmpty) parts.add(value);
    }

    switch (entry.tableName) {
      case 'loads':
        add(_customer(d['customer_id']));
        add(_quantity(d));
      case 'payments':
        add(_customer(d['customer_id']));
        add(_money(d['amount']));
      case 'expenses':
        add(_category(d['category']));
        add(_money(d['amount']));
      case 'products':
        final rate = _money(d['default_rate']);
        final unit = _unitSingular(d['unit']);
        add(rate == null ? null : (unit == null ? rate : '$rate / $unit'));
      case 'customers':
        add(_text(d['phone']));
      case 'trucks':
        add(_text(d['driver_name']));
      case 'labour':
        add(_text(d['role']));
      case 'labour_advances' || 'salary_payments':
        add(_money(d['amount']));
      default:
        break;
    }
    parts.add(Fmt.istDateTime(entry.createdAt));
    return parts.join(' · ');
  }

  // ── Record snapshot ───────────────────────────────────────────────────────

  /// The record's key fields as they stood after the change (or before it,
  /// for a delete), laid out two per row on the detail page.
  List<ActivityField> snapshot() {
    final d = _data;
    final fields = <ActivityField>[];
    void add(String label, String? value, {ActivityTone? tone}) {
      if (value != null && value.isNotEmpty) {
        fields.add(ActivityField(label, value, tone: tone));
      }
    }

    switch (entry.tableName) {
      case 'loads':
        add('Challan No.', _hash(d['challan_number']));
        add('Customer', _customer(d['customer_id']));
        final product = _text(d['product_name']) ?? _product(d['product_id']);
        final qty = _quantity(d);
        add('Material & Qty', [product, qty].whereType<String>().join(' · '));
        add(
          'Total Amount',
          _money(d['total_amount']),
          tone: ActivityTone.positive,
        );
        add('Truck', _truck(d['truck_id']));
        add('Payment', _paymentStatus(d['payment_status']));
      case 'payments':
        add('Receipt No.', _hash(d['receipt_number']));
        add('Customer', _customer(d['customer_id']));
        add('Method', _paymentMethod(d['method']));
        add('Amount', _money(d['amount']), tone: ActivityTone.positive);
        add('Reference', _text(d['reference']));
        add('Paid On', _date(d['paid_at']));
      case 'expenses':
        add('Title', _text(d['title']));
        add('Category', _category(d['category']));
        add('Spent On', _date(d['spent_at']));
        add('Amount', _money(d['amount']), tone: ActivityTone.negative);
        add('Truck', _truck(d['truck_id']));
        add('Worker', _labour(d['labour_id']));
      case 'products':
        add('Product', _text(d['name']));
        add('Category', _text(d['category']));
        add('Unit', _unitLabel(d['unit']));
        add('Rate', _money(d['default_rate']), tone: ActivityTone.positive);
      case 'customers':
        add('Customer', _text(d['name']));
        add('Phone', _text(d['phone']));
        add('Company', _text(d['company']));
        add('Address', _text(d['address']));
        add('Credit Limit', _money(d['credit_limit']));
        add('GST No.', _text(d['gst_number']));
      case 'trucks':
        add('Truck No.', _text(d['number']));
        add('Type', _text(d['truck_type']));
        add('Owner', _text(d['owner_name']));
        add('Driver', _text(d['driver_name']));
      case 'labour':
        add('Worker', _text(d['name']));
        add('Role', _text(d['role']));
        add('Phone', _text(d['phone']));
        add('Wage', _money(d['wage_rate']));
      default:
        add('Worker', _labour(d['labour_id']));
        add('Amount', _money(d['amount']));
        add('Hours', _number(d['hours']));
        add('Status', _text(d['status']));
    }
    return fields;
  }

  // ── Value formatting ──────────────────────────────────────────────────────

  static String _capitalise(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  static String? _text(Object? value) {
    if (value is! String) return null;
    final s = value.trim();
    return s.isEmpty ? null : s;
  }

  static String? _hash(Object? value) {
    final s = _text(value);
    if (s == null) return null;
    return s.startsWith('#') ? s : '#$s';
  }

  static num? _num(Object? value) => switch (value) {
    num n => n,
    String s => num.tryParse(s),
    _ => null,
  };

  static String? _money(Object? value) {
    final n = _num(value);
    return n == null ? null : Fmt.rupees(n);
  }

  static String? _number(Object? value) {
    final n = _num(value);
    return n == null || n == 0 ? null : Fmt.qty(n);
  }

  static String? _date(Object? value) {
    if (value is! String) return null;
    final at = DateTime.tryParse(value);
    return at == null ? null : Fmt.quarryDate(at);
  }

  static String? _unitLabel(Object? unit) =>
      unit is String ? MeasurementUnit.fromName(unit).label : null;

  static String? _unitSingular(Object? unit) =>
      unit is String ? MeasurementUnit.fromName(unit).singular : null;

  static String? _quantity(Map<String, dynamic> d) {
    final qty = _num(d['quantity']);
    if (qty == null) return null;
    final unit = d['unit'];
    final noun = unit is String ? MeasurementUnit.fromName(unit).noun(qty) : '';
    return noun.isEmpty ? Fmt.qty(qty) : '${Fmt.qty(qty)} $noun';
  }

  static String? _category(Object? value) =>
      value is String ? ExpenseCategory.fromName(value).label : null;

  static String? _paymentMethod(Object? value) =>
      value is String ? PaymentMethod.fromName(value).label : null;

  static String? _paymentStatus(Object? value) =>
      value is String ? PaymentStatus.fromName(value).label : null;

  String? _customer(Object? id) =>
      id is String ? lookups.customerName?.call(id) : null;
  String? _product(Object? id) =>
      id is String ? lookups.productName?.call(id) : null;
  String? _truck(Object? id) =>
      id is String ? lookups.truckNumber?.call(id) : null;
  String? _labour(Object? id) =>
      id is String ? lookups.labourName?.call(id) : null;
}
