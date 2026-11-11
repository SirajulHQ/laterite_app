import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/core/utils/formatters.dart';

// Helper: simulates a TextInputFormatter being applied.
// [old] is the text before the edit; [next] is the raw text after (what
// the OS or paste would put in without the formatter).
TextEditingValue _apply(String old, String next, {int? cursor}) {
  final oldValue = TextEditingValue(
    text: old,
    selection: TextSelection.collapsed(offset: old.length),
  );
  final newValue = TextEditingValue(
    text: next,
    selection:
        TextSelection.collapsed(offset: cursor ?? next.length),
  );
  return const PhoneInputFormatter().formatEditUpdate(oldValue, newValue);
}

void main() {
  group('PhoneInputFormatter', () {
    // ── Normal typing ───────────────────────────────────────────────────────

    test('typing digits passes them through', () {
      final result = _apply('', '9876543210');
      expect(result.text, '9876543210');
    });

    test('typing stops at 10 digits', () {
      final result = _apply('9876543210', '98765432101');
      expect(result.text, '9876543210');
    });

    test('a non-digit character typed is stripped', () {
      final result = _apply('9876', '9876a');
      expect(result.text, '9876');
    });

    test('a space typed mid-number is stripped', () {
      final result = _apply('9876', '987 6');
      expect(result.text, '9876');
    });

    // ── Delete ──────────────────────────────────────────────────────────────

    test('deleting the last character works', () {
      final result = _apply('98765', '9876');
      expect(result.text, '9876');
    });

    test('deleting from the middle works', () {
      // Simulate the user deleting the '5' at position 4 from "98765432"
      // → "9876432"
      final result = _apply('98765432', '9876432', cursor: 4);
      expect(result.text, '9876432');
    });

    test('clearing the field gives an empty string', () {
      final result = _apply('9876543210', '');
      expect(result.text, '');
    });

    // ── Paste normalisation ─────────────────────────────────────────────────

    test('paste with +91 prefix is stripped to 10 digits', () {
      final result = _apply('', '+91 98470 11111');
      expect(result.text, '9847011111');
    });

    test('paste with 91 prefix (no +) is stripped to 10 digits', () {
      final result = _apply('', '919847011111');
      expect(result.text, '9847011111');
    });

    test('paste with leading 0 is stripped to 10 digits', () {
      final result = _apply('', '09847011111');
      expect(result.text, '9847011111');
    });

    test('paste with spaces and dashes gives only digits', () {
      final result = _apply('', '98470-11-111');
      expect(result.text, '9847011111');
      // exactly 10 so nothing truncated
    });

    test('paste with more than 10 raw digits is truncated to 10', () {
      // 12 digits that do NOT look like a +91 number (starts with 7)
      final result = _apply('', '789012345678');
      expect(result.text, '7890123456');
    });

    test('paste of a valid number already clean passes through unchanged', () {
      final result = _apply('', '9847011111');
      expect(result.text, '9847011111');
      // cursor at end
      expect(result.selection.baseOffset, 10);
    });

    // ── Cursor position ─────────────────────────────────────────────────────

    test('cursor is placed at end after a paste', () {
      final result = _apply('', '+91 98470 11111');
      expect(result.selection.baseOffset, 10);
      expect(result.selection.extentOffset, 10);
    });

    test('cursor is placed at end after normal typing', () {
      final result = _apply('123', '1234');
      expect(result.selection.baseOffset, 4);
    });

    // ── Edge cases ──────────────────────────────────────────────────────────

    test('a 12-digit string not starting with 91 is truncated to 10', () {
      // e.g. user somehow types 12 digits starting with 88
      final result = _apply('', '881234567890');
      expect(result.text, '8812345678');
    });

    test('an 11-digit string not starting with 0 is truncated to 10', () {
      final result = _apply('', '11234567890');
      expect(result.text, '1123456789');
    });

    test('empty input stays empty', () {
      final result = _apply('', '');
      expect(result.text, '');
    });
  });
}
