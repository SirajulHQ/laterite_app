# Phone Retest Instructions: Batch F Step 2 - Sales History Pagination

## ⚠️ Important: LOCAL Database Only
**These seeding instructions are for LOCAL Supabase instances ONLY. Never run this seed script in production - you would never do this in a real quarry.**

## Prerequisites
- Flutter app connected to LOCAL Supabase (check Settings > Developer Options)
- Supabase running locally: `supabase start`

## Step 1: Seed Test Data (LOCAL ONLY)

Run this script to generate 45 test loads with varied data:

```dart
// Run this in Dart DevTools console or create a temporary button
final repo = context.read<QuarryRepository>();

// Create test customer
final customer = Customer(
  id: Uuid().v4(),
  quarryId: repo.activeQuarry!.id,
  name: 'Test Pagination Customer',
  phone: '9999999999',
  padhaarPercent: 0,
);
await repo.saveCustomer(customer);

// Create test product
final product = Product(
  id: Uuid().v4(),
  quarryId: repo.activeQuarry!.id,
  name: 'Test Stone',
  unit: MeasurementUnit.truckLoad,
  rate: 5000,
);
await repo.saveProduct(product);

// Generate 45 loads spanning multiple days with varied attributes
final now = DateTime.now();
for (int i = 0; i < 45; i++) {
  // Spread across 5 days
  final loadedAt = now.subtract(Duration(
    days: i ~/ 9,
    hours: (i % 9) * 2,
    minutes: i % 60,
  ));
  
  final load = Load(
    id: Uuid().v4(),
    quarryId: repo.activeQuarry!.id,
    customerId: customer.id,
    productId: product.id,
    quantity: 1,
    unit: MeasurementUnit.truckLoad,
    rate: 5000,
    amount: 5000,
    loadedAt: loadedAt,
    paymentStatus: i % 3 == 0 ? PaymentStatus.paid : PaymentStatus.credit,
    // Vary searchable fields
    challanNumber: null, // Auto-assigned
    truckNumber: i % 2 == 0 ? 'TN${(i ~/ 2).toString().padLeft(2, '0')}AB1234' : null,
    driverName: i % 3 == 0 ? 'Driver ${String.fromCharCode(65 + (i % 26))}' : null,
  );
  
  await repo.saveLoad(load);
  
  // Add payment for every third load
  if (i % 3 == 0) {
    final payment = Payment(
      id: Uuid().v4(),
      quarryId: repo.activeQuarry!.id,
      loadId: load.id,
      customerId: customer.id,
      amount: 5000,
      paidAt: loadedAt.add(Duration(hours: 2)),
    );
    await repo.savePayment(payment);
  }
}

print('Seeded 45 test loads');
```

## Step 2: Test Pagination Behavior

### 2.1 Initial Load (Page 0)
- Navigate to Sales History
- **Verify**: List shows 20 loads (most recent first)
- **Verify**: Scroll indicator shows more items available
- **Verify**: No loading spinner initially visible

### 2.2 Load More (Page 1)
- Scroll to bottom
- **Verify**: Loading row appears ("Loading more...")
- **Verify**: Next 20 loads appear
- **Verify**: Scroll continues smoothly
- **Verify**: No duplicate loads

### 2.3 Last Page (Page 2)
- Scroll to bottom again
- **Verify**: Remaining 5 loads appear
- **Verify**: Loading row disappears
- **Verify**: Total count = 45 loads

### 2.4 Pull to Refresh
- Pull down from top
- **Verify**: List clears
- **Verify**: Re-fetches from page 0
- **Verify**: 20 loads appear
- **Verify**: Scroll to load more still works

## Step 3: Test Filters

### 3.1 Search - Challan Number
- Type "LQ" in search box
- **Verify**: Results update automatically (debounced)
- **Verify**: Only loads matching challan pattern shown
- **Verify**: Pagination still works with filtered results
- Clear search
- **Verify**: Returns to full list (page 0)

### 3.2 Search - Driver Name
- Type "Driver A" in search box
- **Verify**: Shows loads with matching driver
- **Verify**: Case-insensitive match
- **Verify**: Empty state if no match

### 3.3 Search - Customer Name (Client-side)
- Type "Pagination" in search box
- **Verify**: Filters to "Test Pagination Customer" loads
- **Note**: Customer search is client-side (already loaded master data)

### 3.4 Payment Status Filter
- Tap filter icon
- Select "Credit" only
- **Verify**: Shows only unpaid loads (~30 loads)
- **Verify**: Active filter chip appears above list
- Tap chip to remove
- **Verify**: Returns to full list

### 3.5 Date Range Filter
- Tap filter icon
- Select "Today"
- **Verify**: Shows only today's loads
- Select "This Week"
- **Verify**: Shows last 7 days
- Select custom date range (last 3 days)
- **Verify**: Shows loads within range
- **Verify**: End date is EXCLUSIVE (23:59:59.999 of selected day)
- Clear filter
- **Verify**: Returns to full list

### 3.6 Multiple Filters Combined
- Search: "Driver"
- Status: Credit
- Date: Last 7 days
- **Verify**: Results satisfy ALL conditions (AND logic)
- **Verify**: Active chips show all filters
- Clear individual chips
- **Verify**: Each chip removal updates results

## Step 4: Test Edge Cases

### 4.1 Empty State
- Apply filters that return 0 results
- **Verify**: Shows empty state message
- **Verify**: No loading spinner stuck
- **Verify**: Can clear filters and return

### 4.2 Error Recovery
- Turn off WiFi/mobile data
- Pull to refresh
- **Verify**: Error message shown
- **Verify**: "Retry" button appears
- Turn data back on
- Tap "Retry"
- **Verify**: Loads successfully

### 4.3 Stable Sort with Identical Timestamps
- **Note**: Two loads with same loaded_at timestamp should appear in consistent order
- **Verify**: Order determined by `loaded_at DESC, id DESC`
- **Verify**: Repeated refresh shows same order

### 4.4 Scroll Position
- Scroll to load page 1
- Navigate away (e.g., tap a load to view details)
- Navigate back to Sales History
- **Verify**: List starts fresh at page 0 (not preserving scroll)
- **Note**: Scroll preservation not implemented in this step

## Step 5: Test IST Date Boundary

### 5.1 Load at End of Day (23:50 IST)
- Use seed script to create a load at 2024-11-14 23:50 IST
- Filter by date: 2024-11-14 to 2024-11-15 (exclusive end)
- **Verify**: Load at 23:50 on Nov 14 is INCLUDED
- **Verify**: Load at 00:01 on Nov 15 is EXCLUDED
- **Note**: Date filter uses IST timezone for proper boundary computation

## Step 6: Performance Check

### 6.1 Smooth Scrolling
- Scroll quickly through multiple pages
- **Verify**: No jank or stuttering
- **Verify**: List view recycles cells efficiently

### 6.2 Search Debouncing
- Type quickly in search box
- **Verify**: Search waits 300ms after last keystroke before querying
- **Verify**: No excessive queries during typing

## Clean Up (LOCAL ONLY)

After testing, you can:
1. Delete the test customer (cascades to loads/payments)
2. OR reset local database: `supabase db reset`

**Remember: These test loads would never be created in a real quarry. This is purely for pagination testing on LOCAL database.**

## Expected Behavior Summary

✅ **Pagination**
- 20 items per page
- Automatic load-more on scroll
- Smooth append (no flicker)
- Correct hasMore detection (limit+1 sentinel)

✅ **Filters**
- Server-side: challan_number, driver_name (case-insensitive, pg_trgm indexed)
- Client-side: customer name, product name (from in-memory master data)
- Date range: IST timezone, exclusive end
- Payment status: paid/credit/both

✅ **UX**
- Pull-to-refresh clears and reloads
- Active filter chips
- Empty state handling
- Error retry

✅ **Stable Sort**
- Primary: loaded_at DESC
- Secondary: id DESC
- Consistent across pages and refreshes

## Notes for Later Steps

⚠️ **TODO in future batches**: Remove eager loading of all loads from `QuarryRepository.init()` once:
- All screens using loads are migrated to paged reads OR
- Dashboard/reporting uses server-side totals instead of in-memory aggregation

Currently, `init()` still calls `readLoads()` to populate the in-memory list for compatibility with existing screens. Sales History now bypasses this and reads directly from server with pagination.
