import '../../../core/utils/list_filter.dart';
import 'truck.dart';

/// Defaults, options and validation for the Add / Edit Truck form, as pure
/// functions so they can be tested without a widget.
abstract final class TruckFormRules {
  /// What a new truck starts with, as in the reference.
  static const defaultType = '10-Wheeler';
  static const defaultCapacity = '28';

  /// The truck types offered in the form.
  static const typeOptions = [
    '6-Wheeler',
    '10-Wheeler',
    '12-Wheeler',
    '14-Wheeler',
    'Tipper',
    '10-Wheeler Tipper',
    'Other',
  ];

  /// The database limit on `trucks.number` (0003).
  static const maxPlateLength = 32;

  /// The options to show for a truck whose saved type is [current]. A free-text
  /// type saved before the list existed is kept as the first option, so
  /// editing the truck never loses it.
  static List<String> typeOptionsFor(String current) {
    final saved = current.trim();
    if (saved.isEmpty || _canonicalType(saved) != null) return typeOptions;
    return [saved, ...typeOptions];
  }

  /// The option to select for a saved type: the matching list entry (ignoring
  /// case), the saved free-text value itself, or null when nothing is saved.
  static String? selectedType(String current) {
    final saved = current.trim();
    if (saved.isEmpty) return null;
    return _canonicalType(saved) ?? saved;
  }

  static String? _canonicalType(String value) {
    final lower = value.toLowerCase();
    for (final option in typeOptions) {
      if (option.toLowerCase() == lower) return option;
    }
    return null;
  }

  // ── Plate ───────────────────────────────────────────────────────────────

  static final _plateCharacters = RegExp(r'^[A-Za-z0-9\s\-]+$');

  /// KL10BK4821, KL71B1940, DL1C1234: state, district, an optional series of
  /// up to three letters, then up to four digits.
  static final _statePlate = RegExp(r'^[A-Z]{2}\d{1,2}[A-Z]{0,3}\d{1,4}$');

  /// Bharat series: 22BH1234AA.
  static final _bharatPlate = RegExp(r'^\d{2}BH\d{4}[A-Z]{1,2}$');

  /// The plate as it is saved: trimmed, upper case, inner spaces collapsed.
  static String cleanPlate(String value) =>
      value.trim().toUpperCase().replaceAll(RegExp(r'\s+'), ' ');

  /// Whether [plate] loosely looks like an Indian registration, ignoring
  /// dashes and spaces.
  static bool plateLooksValid(String plate) {
    if (!_plateCharacters.hasMatch(plate.trim())) return false;
    final compact = normalizeAlnum(plate).toUpperCase();
    return _statePlate.hasMatch(compact) || _bharatPlate.hasMatch(compact);
  }

  /// Whether another truck in [trucks] already has [plate], ignoring case,
  /// dashes and spaces ("KL10BK4821" equals "KL-10-BK-4821"). The truck being
  /// edited ([selfId]) is never its own duplicate.
  static bool isDuplicatePlate(
    String plate,
    Iterable<Truck> trucks, {
    String? selfId,
  }) {
    final key = normalizeAlnum(plate);
    if (key.isEmpty) return false;
    return trucks.any((t) => t.id != selfId && normalizeAlnum(t.number) == key);
  }

  /// Required; at most [maxPlateLength]; a loose Indian format; not another
  /// truck's plate.
  ///
  /// A plate that is unchanged from [original] (ignoring case, dashes and
  /// spaces) is not re-checked for format or duplicates, so a truck saved
  /// before these rules can still be edited.
  static String? validatePlate(
    String? value, {
    required Iterable<Truck> trucks,
    String original = '',
    String? selfId,
  }) {
    final plate = cleanPlate(value ?? '');
    if (plate.isEmpty) return 'Enter the plate number';
    if (plate.runes.length > maxPlateLength) {
      return 'Use $maxPlateLength characters or fewer';
    }
    final unchanged =
        original.isNotEmpty &&
        normalizeAlnum(original) == normalizeAlnum(plate);
    if (unchanged) return null;
    if (!plateLooksValid(plate)) return 'Use a format like KL-10-BK-4821';
    if (isDuplicatePlate(plate, trucks, selfId: selfId)) {
      return 'This plate number is already saved';
    }
    return null;
  }

  // ── Capacity ────────────────────────────────────────────────────────────

  /// `trucks.capacity` is numeric(12, 2): up to 10 whole digits, 2 decimals.
  static final _capacityShape = RegExp(r'^\d{1,10}(?:\.\d{1,2})?$');

  /// Required, a number above 0, at most 2 decimals.
  ///
  /// [original] is the saved capacity when editing. Older builds stored a
  /// blank capacity as 0, so for such a truck an empty field is accepted
  /// (and saved as 0 again), the same carve-out the plate and phone have.
  static String? validateCapacity(String? value, {double? original}) {
    final text = (value ?? '').trim();
    if (text.isEmpty && original == 0) return null;
    if (text.isEmpty) return 'Enter the capacity';
    final number = double.tryParse(text);
    if (number == null) return 'Enter a number';
    if (number <= 0) return 'Enter a capacity above 0';
    if (!_capacityShape.hasMatch(text)) return 'Up to 2 decimals';
    return null;
  }

  /// 28 for a whole capacity, 28.5 otherwise; never "28.0" and never rounded.
  static String capacityText(double value) =>
      value.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

  // ── Phone ───────────────────────────────────────────────────────────────

  static final _mobile = RegExp(r'^[6-9]\d{9}$');

  /// Optional. When given, a 10-digit Indian mobile (a +91, spaces or dashes
  /// are allowed). A phone unchanged from [original] is not re-checked, so a
  /// landline saved before this rule does not block an edit.
  static String? validatePhone(String? value, {String original = ''}) {
    final text = (value ?? '').trim();
    if (text.isEmpty) return null;
    final digits = normalizeDigits(text);
    if (original.isNotEmpty && normalizeDigits(original) == digits) {
      return null;
    }
    return _mobile.hasMatch(digits) ? null : 'Enter a 10-digit mobile number';
  }
}
