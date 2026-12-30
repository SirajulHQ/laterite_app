import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/utils/csv_writer.dart';

void main() {
  test('writes a header row and one row per entry', () {
    final csv = toCsv(
      ['id', 'name', 'amount'],
      [
        ['1', 'Ravi', 500],
        ['2', 'Suresh', 1200],
      ],
    );
    expect(csv, 'id,name,amount\n1,Ravi,500\n2,Suresh,1200\n');
  });

  test('a null cell becomes an empty field', () {
    final csv = toCsv(
      ['id', 'notes'],
      [
        ['1', null],
      ],
    );
    expect(csv, 'id,notes\n1,\n');
  });

  test('quotes a field containing a comma', () {
    final csv = toCsv(
      ['id', 'address'],
      [
        ['1', 'Flat 2, MG Road'],
      ],
    );
    expect(csv, 'id,address\n1,"Flat 2, MG Road"\n');
  });

  test('quotes a field containing a double quote, doubling it', () {
    final csv = toCsv(
      ['id', 'notes'],
      [
        ['1', 'He said "hello"'],
      ],
    );
    expect(csv, 'id,notes\n1,"He said ""hello"""\n');
  });

  test('quotes a field containing a newline', () {
    final csv = toCsv(
      ['id', 'notes'],
      [
        ['1', 'Line one\nLine two'],
      ],
    );
    expect(csv, 'id,notes\n1,"Line one\nLine two"\n');
  });

  test('quotes a field containing a carriage return', () {
    final csv = toCsv(
      ['id', 'notes'],
      [
        ['1', 'a\rb'],
      ],
    );
    expect(csv, 'id,notes\n1,"a\rb"\n');
  });

  test('does not quote a plain field', () {
    final csv = toCsv(
      ['id', 'name'],
      [
        ['1', 'Plain text 123'],
      ],
    );
    expect(csv, 'id,name\n1,Plain text 123\n');
  });

  test('a comma, a quote and a newline together are all handled at once', () {
    final csv = toCsv(
      ['id', 'notes'],
      [
        ['1', 'a, "b"\nc'],
      ],
    );
    expect(csv, 'id,notes\n1,"a, ""b""\nc"\n');
  });

  test('an empty row list still writes just the header', () {
    final csv = toCsv(['id', 'name'], const []);
    expect(csv, 'id,name\n');
  });

  test('numbers and booleans stringify without quoting', () {
    final csv = toCsv(
      ['qty', 'active'],
      [
        [42, true],
        [3.5, false],
      ],
    );
    expect(csv, 'qty,active\n42,true\n3.5,false\n');
  });
}
