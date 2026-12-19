import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/features/customers/model/customer.dart';
import 'package:laterite_app/features/customers/model/customer_filters.dart';

Customer c(
  String id,
  String name, {
  String phone = '',
  String company = '',
  double opening = 0,
}) => Customer(
  id: id,
  name: name,
  phone: phone,
  company: company,
  openingBalance: opening,
  createdAt: DateTime(2026, 1, 1),
);

List<String> names(List<Customer> list) => list.map((e) => e.name).toList();

void main() {
  List<Customer> apply(
    List<Customer> customers, {
    Map<String, double>? balances,
    String query = '',
    CustomerFilter filter = CustomerFilter.all,
  }) => CustomerFilters.apply(
    customers: customers,
    balances: balances,
    query: query,
    filter: filter,
  );

  group('the 0.5 threshold', () {
    final people = [c('a', 'A'), c('b', 'B'), c('c', 'C'), c('d', 'D')];
    final balances = {'a': 0.51, 'b': 0.5, 'c': 0.49, 'd': 1000.0};

    test('owing is strictly more than 0.5', () {
      expect(
        names(apply(people, balances: balances, filter: CustomerFilter.owing)),
        ['D', 'A'],
      );
    });

    test('settled is 0.5 or less, so exactly 0.5 is settled', () {
      expect(
        names(
          apply(people, balances: balances, filter: CustomerFilter.settled),
        ),
        ['B', 'C'],
      );
    });

    test('owing and settled never overlap and together are everyone', () {
      final owing = apply(
        people,
        balances: balances,
        filter: CustomerFilter.owing,
      );
      final settled = apply(
        people,
        balances: balances,
        filter: CustomerFilter.settled,
      );
      expect(owing.length + settled.length, people.length);
      expect(
        owing
            .map((e) => e.id)
            .toSet()
            .intersection(settled.map((e) => e.id).toSet()),
        isEmpty,
      );
    });

    test('isOwing is the same rule', () {
      expect(CustomerFilters.isOwing(0.5), isFalse);
      expect(CustomerFilters.isOwing(0.5001), isTrue);
      expect(CustomerFilters.isOwing(0), isFalse);
      expect(CustomerFilters.isOwing(-1), isFalse);
    });
  });

  group('advances count as settled', () {
    final people = [c('a', 'Alpha'), c('b', 'Beta')];
    final balances = {'a': -300.0, 'b': 120.0};

    test('a negative balance is settled, not owing', () {
      expect(
        names(
          apply(people, balances: balances, filter: CustomerFilter.settled),
        ),
        ['Alpha'],
      );
      expect(
        names(apply(people, balances: balances, filter: CustomerFilter.owing)),
        ['Beta'],
      );
    });
  });

  group('a customer the last read does not know', () {
    test('falls back to their opening balance', () {
      final people = [
        c('known', 'Known', opening: 0),
        c('fresh-owing', 'Fresh owing', opening: 500),
        c('fresh-clear', 'Fresh clear', opening: 0),
      ];
      final balances = {'known': 0.0};

      expect(
        names(apply(people, balances: balances, filter: CustomerFilter.owing)),
        ['Fresh owing'],
      );
      expect(
        names(
          apply(people, balances: balances, filter: CustomerFilter.settled),
        ),
        ['Fresh clear', 'Known'],
      );
      expect(CustomerFilters.outstandingFor(people[1], balances), 500);
    });
  });

  group('balances not loaded', () {
    final people = [c('b', 'Beta'), c('a', 'Alpha')];

    test('a balance filter is ignored rather than hiding everyone', () {
      expect(names(apply(people, filter: CustomerFilter.owing)), [
        'Alpha',
        'Beta',
      ]);
      expect(names(apply(people, filter: CustomerFilter.settled)), [
        'Alpha',
        'Beta',
      ]);
    });

    test('search still applies', () {
      expect(names(apply(people, query: 'be', filter: CustomerFilter.owing)), [
        'Beta',
      ]);
    });
  });

  group('search', () {
    final people = [
      c('1', 'Alpha Traders', phone: '9847012345', company: 'Alpha Co'),
      c('2', 'Beta Movers', phone: '9000011111', company: ''),
      c('3', 'Sai-Ram', phone: '', company: 'Ram Stones'),
      c('4', 'Gamma', phone: '98470 99999', company: ''),
    ];

    test('matches name, phone and company, case-insensitively', () {
      expect(names(apply(people, query: 'ALPHA')), ['Alpha Traders']);
      expect(names(apply(people, query: 'movers')), ['Beta Movers']);
      expect(names(apply(people, query: '90000')), ['Beta Movers']);
      expect(names(apply(people, query: 'ram stones')), ['Sai-Ram']);
      expect(names(apply(people, query: ' ram ')), ['Sai-Ram']);
    });

    test('a blank query matches everyone', () {
      expect(apply(people, query: '').length, 4);
      expect(apply(people, query: '   ').length, 4);
    });

    test('finds a phone typed with +91, spaces or dashes', () {
      expect(names(apply(people, query: '+91 98470 12345')), ['Alpha Traders']);
      expect(names(apply(people, query: '98470-12345')), ['Alpha Traders']);
      expect(names(apply(people, query: '+919847012345')), ['Alpha Traders']);
    });

    test('finds a phone that is stored with a space', () {
      expect(names(apply(people, query: '9847099999')), ['Gamma']);
      expect(names(apply(people, query: '98470 99999')), ['Gamma']);
    });

    test('a partial digit run matches every phone that has it', () {
      expect(names(apply(people, query: '98470')), ['Alpha Traders', 'Gamma']);
    });

    test('a query like "-" does not match everything', () {
      // Its digits are empty, so the digit match is not used at all; the plain
      // match still finds the one name with a dash in it.
      expect(names(apply(people, query: '-')), ['Sai-Ram']);
      expect(names(apply(people, query: ' - ')), ['Sai-Ram']);
    });

    test('a query that normalises to nothing matches no phone', () {
      final onlyPhones = [c('1', 'Alpha', phone: '9847012345')];
      expect(apply(onlyPhones, query: '-'), isEmpty);
      expect(apply(onlyPhones, query: '+91'), isEmpty);
      expect(apply(onlyPhones, query: '+'), isEmpty);
    });

    test('a query with letters is never digit-matched', () {
      // "ram 2" would otherwise reduce to "2" and match any phone with a 2.
      final onlyPhones = [c('1', 'Zed', phone: '9847012345')];
      expect(apply(onlyPhones, query: 'ram 2'), isEmpty);
      expect(apply(onlyPhones, query: 'a1'), isEmpty);
    });

    test('a query that is in no field matches nobody', () {
      expect(apply(people, query: 'zzz'), isEmpty);
    });
  });

  group('search combined with a chip', () {
    final people = [
      c('1', 'Alpha Traders'),
      c('2', 'Alpine Stones'),
      c('3', 'Beta Movers'),
    ];
    final balances = {'1': 900.0, '2': 0.0, '3': 400.0};

    test('both must hold', () {
      expect(
        names(
          apply(
            people,
            balances: balances,
            query: 'alp',
            filter: CustomerFilter.owing,
          ),
        ),
        ['Alpha Traders'],
      );
      expect(
        names(
          apply(
            people,
            balances: balances,
            query: 'alp',
            filter: CustomerFilter.settled,
          ),
        ),
        ['Alpine Stones'],
      );
      expect(
        names(
          apply(
            people,
            balances: balances,
            query: 'beta',
            filter: CustomerFilter.settled,
          ),
        ),
        isEmpty,
      );
    });
  });

  group('order', () {
    test('alphabetical and case-insensitive by default', () {
      final people = [
        c('1', 'beta'),
        c('2', 'Alpha'),
        c('3', 'gamma'),
        c('4', 'alpha two'),
        c('5', 'Delta'),
      ];
      expect(names(apply(people)), [
        'Alpha',
        'alpha two',
        'beta',
        'Delta',
        'gamma',
      ]);
    });

    test('settled and all stay alphabetical', () {
      final people = [c('1', 'Zed'), c('2', 'Amy'), c('3', 'Bob')];
      final balances = {'1': 0.0, '2': -50.0, '3': 0.3};
      expect(
        names(
          apply(people, balances: balances, filter: CustomerFilter.settled),
        ),
        ['Amy', 'Bob', 'Zed'],
      );
    });

    test('owing is largest amount first', () {
      final people = [c('1', 'Amy'), c('2', 'Bob'), c('3', 'Cal')];
      final balances = {'1': 200.0, '2': 1500.0, '3': 0.75};
      expect(
        names(apply(people, balances: balances, filter: CustomerFilter.owing)),
        ['Bob', 'Amy', 'Cal'],
      );
    });

    test('owing ties are alphabetical, case-insensitively', () {
      final people = [
        c('1', 'zed'),
        c('2', 'Amy'),
        c('3', 'Bob'),
        c('4', 'Cal'),
      ];
      final balances = {'1': 100.0, '2': 100.0, '3': 100.0, '4': 900.0};
      expect(
        names(apply(people, balances: balances, filter: CustomerFilter.owing)),
        ['Cal', 'Amy', 'Bob', 'zed'],
      );
    });

    test('the order never depends on the input order', () {
      final people = [
        c('3', 'Ram'),
        c('1', 'ram'),
        c('2', 'Ram'),
        c('4', 'Amy'),
      ];
      final forwards = apply(people).map((e) => e.id).toList();
      final backwards = apply(
        people.reversed.toList(),
      ).map((e) => e.id).toList();
      expect(forwards, backwards);
      expect(forwards, ['4', '2', '3', '1']);
    });

    test('does not change the list it is given', () {
      final people = [c('2', 'Beta'), c('1', 'Alpha')];
      apply(people, query: 'a');
      expect(names(people), ['Beta', 'Alpha']);
    });
  });

  group('sort', () {
    final people = [c('1', 'Amy'), c('2', 'Bob'), c('3', 'Cal')];
    final balances = {'1': 200.0, '2': 1500.0, '3': 0.75};

    test('Amount due orders the whole list largest first', () {
      expect(
        names(
          CustomerFilters.apply(
            customers: people,
            balances: balances,
            query: '',
            filter: CustomerFilter.all,
            sort: CustomerSort.dueHighToLow,
          ),
        ),
        ['Bob', 'Amy', 'Cal'],
      );
    });

    test('Amount due falls back to name while balances are unknown', () {
      expect(
        names(
          CustomerFilters.apply(
            customers: [c('1', 'Bob'), c('2', 'Amy')],
            balances: null,
            query: '',
            filter: CustomerFilter.all,
            sort: CustomerSort.dueHighToLow,
          ),
        ),
        ['Amy', 'Bob'],
      );
    });
  });

  group('noMatchesMessage', () {
    test('names what is active', () {
      expect(
        CustomerFilters.noMatchesMessage('', CustomerFilter.owing),
        'No customers owe anything',
      );
      expect(
        CustomerFilters.noMatchesMessage('', CustomerFilter.settled),
        'No settled customers',
      );
      expect(
        CustomerFilters.noMatchesMessage('ram', CustomerFilter.all),
        "No customers match 'ram'",
      );
      expect(
        CustomerFilters.noMatchesMessage('ram', CustomerFilter.owing),
        "No customers owing match 'ram'",
      );
      expect(
        CustomerFilters.noMatchesMessage('ram', CustomerFilter.settled),
        "No settled customers match 'ram'",
      );
    });

    test('trims the query and ignores a blank one', () {
      expect(
        CustomerFilters.noMatchesMessage('  ram ', CustomerFilter.all),
        "No customers match 'ram'",
      );
      expect(
        CustomerFilters.noMatchesMessage('   ', CustomerFilter.owing),
        'No customers owe anything',
      );
    });
  });
}
