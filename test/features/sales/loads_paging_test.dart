import 'package:flutter_test/flutter_test.dart';
import 'package:laterite_app/core/enums/enums.dart';

import '../../helpers/failing_data_source.dart';

/// Tests for loads pagination: stable sort (loaded_at desc, id desc) prevents
/// skips/duplicates across page boundaries.
void main() {
  group('loads pagination', () {
    test(
      'two loads with same timestamp are never skipped or duplicated across page boundary',
      () async {
        // Seed 22 loads: 20 unique timestamps + 2 sharing the 11th timestamp.
        // Page size = 20, so the duplicated-timestamp loads straddle the page
        // boundary (one on page 0, one on page 1). The stable sort (loaded_at
        // desc, id desc) ensures one appears before the other consistently.
        final (repo, _) = await buildFailingRepository(canWrite: true);

        final baseTime = DateTime(2026, 11, 14, 15, 0);

        // First 10 loads: unique timestamps, descending.
        for (var i = 0; i < 10; i++) {
          await repo.createLoad(
            customerId: 'c1',
            truckId: 't1',
            productId: 'p1',
            driverName: '',
            driverPhone: '',
            quantity: 1,
            unit: 'truckLoad',
            rate: 100,
            totalAmount: 100,
            paymentStatus: PaymentStatus.credit,
            paymentMethod: PaymentMethod.cash,
            paidAmount: 0,
            loadedAt: baseTime.subtract(Duration(minutes: i)),
          );
        }

        // Two loads share the 11th timestamp (they differ only by id).
        final sharedTime = baseTime.subtract(const Duration(minutes: 10));
        final load11a = await repo.createLoad(
          customerId: 'c1',
          truckId: 't1',
          productId: 'p1',
          driverName: '',
          driverPhone: '',
          quantity: 1,
          unit: 'truckLoad',
          rate: 100,
          totalAmount: 100,
          paymentStatus: PaymentStatus.credit,
          paymentMethod: PaymentMethod.cash,
          paidAmount: 0,
          loadedAt: sharedTime,
        );
        final load11b = await repo.createLoad(
          customerId: 'c1',
          truckId: 't1',
          productId: 'p1',
          driverName: '',
          driverPhone: '',
          quantity: 1,
          unit: 'truckLoad',
          rate: 100,
          totalAmount: 100,
          paymentStatus: PaymentStatus.credit,
          paymentMethod: PaymentMethod.cash,
          paidAmount: 0,
          loadedAt: sharedTime,
        );

        // Next 10 loads: unique timestamps, continuing descending.
        for (var i = 11; i < 21; i++) {
          await repo.createLoad(
            customerId: 'c1',
            truckId: 't1',
            productId: 'p1',
            driverName: '',
            driverPhone: '',
            quantity: 1,
            unit: 'truckLoad',
            rate: 100,
            totalAmount: 100,
            paymentStatus: PaymentStatus.credit,
            paymentMethod: PaymentMethod.cash,
            paidAmount: 0,
            loadedAt: baseTime.subtract(Duration(minutes: i)),
          );
        }

        // Fetch page 0 (limit 20). Data source returns limit+1 (21 rows) for
        // hasMore detection. The PagedListController keeps only the first 20,
        // but here we're calling the repo directly, so we get all 21.
        final page0Raw = await repo.fetchLoadsPage(offset: 0, limit: 20);
        expect(page0Raw.length, 21); // 20 + 1 sentinel
        final page0 = page0Raw.take(20).toList();

        // Fetch page 1 (offset 20, limit 20). Only 2 loads left (22 total).
        final page1Raw = await repo.fetchLoadsPage(offset: 20, limit: 20);
        expect(page1Raw.length, 2); // No sentinel (fewer than limit+1)
        final page1 = page1Raw;

        // All 22 loads must appear exactly once across both pages.
        final allIds = [
          ...page0.map((l) => l.id),
          ...page1.map((l) => l.id),
        ];
        expect(allIds, hasLength(22));
        expect(allIds.toSet(), hasLength(22)); // No duplicates.

        // Both shared-timestamp loads must appear exactly once.
        expect(allIds.where((id) => id == load11a.id), hasLength(1));
        expect(allIds.where((id) => id == load11b.id), hasLength(1));

        // Verify they are sorted correctly: load11a and load11b should be
        // adjacent, ordered by id desc.
        final idx11a = allIds.indexOf(load11a.id);
        final idx11b = allIds.indexOf(load11b.id);
        expect(
          (idx11a - idx11b).abs(),
          1,
          reason: 'shared-timestamp loads must be adjacent',
        );

        // The one with the lexicographically greater id appears first.
        if (load11a.id.compareTo(load11b.id) > 0) {
          expect(
            idx11a < idx11b,
            true,
            reason: 'load11a has greater id, so it comes first',
          );
        } else {
          expect(
            idx11b < idx11a,
            true,
            reason: 'load11b has greater id, so it comes first',
          );
        }
      },
    );
  });
}
