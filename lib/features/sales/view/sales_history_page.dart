import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/enums/enums.dart';
import '../../auth/model/permissions.dart';
import '../../loading/model/load_entry.dart';
import '../../loading/controller/repository_provider.dart';
import '../../loading/view/load_form_page.dart';
import 'load_detail_page.dart';

/// Searchable, filterable history of every load / sale.
class SalesHistoryPage extends StatefulWidget {
  const SalesHistoryPage({super.key});

  @override
  State<SalesHistoryPage> createState() => _SalesHistoryPageState();
}

class _SalesHistoryPageState extends State<SalesHistoryPage> {
  String _query = '';
  PaymentStatus? _statusFilter;
  String? _productFilter;
  DateTimeRange? _dateRange;

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;
    final q = _query.trim().toLowerCase();

    final loads = repo.loads.where((l) {
      if (_statusFilter != null && l.paymentStatus != _statusFilter) {
        return false;
      }
      if (_productFilter != null && l.productId != _productFilter) return false;
      if (_dateRange != null) {
        final d = DateTime(l.loadedAt.year, l.loadedAt.month, l.loadedAt.day);
        if (d.isBefore(_dateRange!.start) || d.isAfter(_dateRange!.end)) {
          return false;
        }
      }
      if (q.isNotEmpty) {
        final customer =
            repo.customerById(l.customerId)?.name.toLowerCase() ?? '';
        final truck = repo.truckById(l.truckId)?.number.toLowerCase() ?? '';
        final product = repo.productById(l.productId)?.name.toLowerCase() ?? '';
        if (!customer.contains(q) &&
            !truck.contains(q) &&
            !product.contains(q) &&
            !l.challanNumber.toLowerCase().contains(q)) {
          return false;
        }
      }
      return true;
    }).toList();

    final total = loads.fold(0.0, (sum, l) => sum + l.totalAmount);

    return Scaffold(
      appBar: AppBar(title: const Text('Sales History')),
      body: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              (Dimensions.width10 * 1.6),
              (Dimensions.height10 * 0.8),
              (Dimensions.width10 * 1.6),
              (Dimensions.height10 * 0.4),
            ),
            child: TextField(
              decoration: const InputDecoration(
                hintText: 'Search customer, truck, product, challan',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          SizedBox(
            height: (Dimensions.height10 * 4.4),
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(
                horizontal: (Dimensions.width10 * 1.6),
              ),
              children: [
                _dateChip(context),
                SizedBox(width: (Dimensions.width10 * 0.8)),
                ...PaymentStatus.values.map((s) {
                  return Padding(
                    padding: EdgeInsets.only(right: (Dimensions.width10 * 0.8)),
                    child: FilterChip(
                      label: Text(s.label),
                      selected: _statusFilter == s,
                      onSelected: (v) =>
                          setState(() => _statusFilter = v ? s : null),
                    ),
                  );
                }),
                ...repo.products.map((p) {
                  return Padding(
                    padding: EdgeInsets.only(right: (Dimensions.width10 * 0.8)),
                    child: FilterChip(
                      label: Text(p.name.split(' ').first),
                      selected: _productFilter == p.id,
                      onSelected: (v) =>
                          setState(() => _productFilter = v ? p.id : null),
                    ),
                  );
                }),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: (Dimensions.width10 * 1.6),
              vertical: (Dimensions.height10 * 0.6),
            ),
            child: Row(
              children: [
                Text(
                  '${loads.length} loads',
                  style: TextStyle(
                    color: context.colors.textSecondary,
                    fontSize: (Dimensions.font16 * 0.8125),
                  ),
                ),
                const Spacer(),
                Text(
                  Fmt.money(total),
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: loads.isEmpty
                ? RefreshIndicator(
                    onRefresh: () async {
                      try {
                        await RepositoryScope.read(context).refresh();
                      } catch (error) {
                        if (context.mounted) {
                          ToastificationHelper.showError(
                            context,
                            friendlyErrorMessage(error),
                          );
                        }
                      }
                    },
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        EmptyState(
                          icon: Icons.history,
                          title: 'No matching loads',
                          message: canWrite
                              ? 'Adjust filters or record a new load.'
                              : 'Adjust filters to see other loads.',
                          action: canWrite
                              ? ElevatedButton.icon(
                                  onPressed: () => Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => const LoadFormPage(),
                                    ),
                                  ),
                                  icon: const Icon(Icons.add),
                                  label: const Text('New Load'),
                                )
                              : null,
                        ),
                      ],
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: () async {
                      try {
                        await RepositoryScope.read(context).refresh();
                      } catch (error) {
                        if (context.mounted) {
                          ToastificationHelper.showError(
                            context,
                            friendlyErrorMessage(error),
                          );
                        }
                      }
                    },
                    child: ListView.separated(
                      padding: EdgeInsets.fromLTRB(
                        (Dimensions.width10 * 1.6),
                        (Dimensions.height10 * 0.4),
                        (Dimensions.width10 * 1.6),
                        (Dimensions.height10 * 9.6),
                      ),
                      itemCount: loads.length,
                      separatorBuilder: (_, _) =>
                          SizedBox(height: Dimensions.height10),
                      itemBuilder: (_, i) => LoadListTile(load: loads[i]),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _dateChip(BuildContext context) {
    final selected = _dateRange != null;
    return FilterChip(
      avatar: Icon(Icons.event, size: (Dimensions.radius15 * 1.2)),
      label: Text(
        selected
            ? '${Fmt.shortDay(_dateRange!.start)}–${Fmt.shortDay(_dateRange!.end)}'
            : 'Date',
      ),
      selected: selected,
      onSelected: (_) async {
        if (selected) {
          setState(() => _dateRange = null);
          return;
        }
        final now = DateTime.now();
        final picked = await showDateRangePicker(
          context: context,
          firstDate: DateTime(2020),
          lastDate: now.add(const Duration(days: 1)),
          initialDateRange: DateTimeRange(
            start: now.subtract(const Duration(days: 7)),
            end: now,
          ),
        );
        if (picked != null) {
          setState(() {
            _dateRange = DateTimeRange(
              start: DateTime(
                picked.start.year,
                picked.start.month,
                picked.start.day,
              ),
              end: DateTime(picked.end.year, picked.end.month, picked.end.day),
            );
          });
        }
      },
    );
  }
}

/// Reusable list tile for a load (used in history and dashboard).
class LoadListTile extends StatelessWidget {
  const LoadListTile({super.key, required this.load});

  final LoadEntry load;

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final colors = context.colors;
    final customer = repo.customerById(load.customerId);
    final truck = repo.truckById(load.truckId);
    final product = repo.productById(load.productId);
    final unit = MeasurementUnit.fromName(load.unit);

    return InkWell(
      borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.933333)),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => LoadDetailPage(loadId: load.id)),
      ),
      child: SectionCard(
        padding: EdgeInsets.symmetric(
          horizontal: (Dimensions.width10 * 1.4),
          vertical: (Dimensions.height10 * 1.2),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          customer?.name ?? 'Customer',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: colors.textPrimary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      SizedBox(width: (Dimensions.width10 * 0.8)),
                      PaymentStatusChip(
                        status: load.paymentStatus,
                        dense: true,
                      ),
                    ],
                  ),
                  SizedBox(height: (Dimensions.height10 * 0.3)),
                  Text(
                    '${product?.name ?? ''} · ${Fmt.qty(load.quantity)} ${unit.shortLabel} · ${truck?.number ?? ''}',
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: (Dimensions.font16 * 0.78125),
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  SizedBox(height: (Dimensions.height10 * 0.3)),
                  Text(
                    Fmt.dateTime(load.loadedAt),
                    style: TextStyle(
                      color: colors.textTertiary,
                      fontSize: (Dimensions.font16 * 0.71875),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(width: Dimensions.width10),
            Text(
              Fmt.money(load.totalAmount),
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: colors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
