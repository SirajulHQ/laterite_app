import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../loading/controller/quarry_repository.dart';
import '../../loading/model/load_entry.dart';
import '../model/payment_target.dart';

/// Opens the paged list of unpaid challans for [customerId].
Future<PaymentTarget?> showUnpaidLoadPicker(
  BuildContext context, {
  required QuarryRepository repository,
  required String customerId,
  String currentLoadId = '',
  bool currentOnAccount = false,
}) => showModalBottomSheet<PaymentTarget>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => UnpaidLoadPickerSheet(
    repository: repository,
    customerId: customerId,
    currentLoadId: currentLoadId,
    currentOnAccount: currentOnAccount,
  ),
);

/// Bounded, paged picker for assigning a payment to one challan, or explicitly
/// leaving it on account. Loads/payments themselves are never read unbounded.
class UnpaidLoadPickerSheet extends StatefulWidget {
  const UnpaidLoadPickerSheet({
    super.key,
    required this.repository,
    required this.customerId,
    this.currentLoadId = '',
    this.currentOnAccount = false,
  });

  final QuarryRepository repository;
  final String customerId;
  final String currentLoadId;
  final bool currentOnAccount;

  @override
  State<UnpaidLoadPickerSheet> createState() => _UnpaidLoadPickerSheetState();
}

class _UnpaidLoadPickerSheetState extends State<UnpaidLoadPickerSheet> {
  static const _pageSize = 20;

  final _loads = <LoadEntry>[];
  bool _loading = false;
  bool _hasMore = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loading || !_hasMore) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final raw = await widget.repository.fetchUnpaidLoadsPage(
        customerId: widget.customerId,
        offset: _loads.length,
        limit: _pageSize,
      );
      if (!mounted) return;
      final hasMore = raw.length > _pageSize;
      final page = hasMore ? raw.take(_pageSize) : raw;
      setState(() {
        _loads.addAll(page);
        _hasMore = hasMore;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = friendlyErrorMessage(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return FractionallySizedBox(
      heightFactor: 0.78,
      child: Column(
        children: [
          Center(
            child: Container(
              margin: EdgeInsets.only(top: dimensions.height(12)),
              width: dimensions.width(40),
              height: 4,
              decoration: BoxDecoration(
                color: colors.border,
                borderRadius: BorderRadius.circular(AppRadii.full),
              ),
            ),
          ),
          Padding(
            padding: dimensions.insets(left: 16, top: 12, right: 6, bottom: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Apply payment to',
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: dimensions.font(18),
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: colors.border),
          Expanded(
            child: ListView(
              padding: dimensions.insets(
                left: 16,
                top: 12,
                right: 16,
                bottom: 24,
              ),
              children: [
                _OnAccountTile(
                  selected: widget.currentOnAccount,
                  onTap: () =>
                      Navigator.pop(context, const PaymentTarget.onAccount()),
                ),
                SizedBox(height: dimensions.height(12)),
                if (_loads.isEmpty && _loading)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_loads.isEmpty && _error == null)
                  Padding(
                    padding: EdgeInsets.symmetric(
                      vertical: dimensions.height(24),
                    ),
                    child: Text(
                      'No unpaid challans for this customer.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: colors.textSecondary),
                    ),
                  )
                else
                  for (final load in _loads) ...[
                    _UnpaidLoadTile(
                      load: load,
                      selected: load.id == widget.currentLoadId,
                      onTap: () =>
                          Navigator.pop(context, PaymentTarget.forLoad(load)),
                    ),
                    SizedBox(height: dimensions.height(10)),
                  ],
                if (_error != null)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Text(
                          _error!,
                          style: TextStyle(color: AppColors.error),
                        ),
                      ),
                      TextButton(
                        onPressed: _loadMore,
                        child: const Text('Retry'),
                      ),
                    ],
                  )
                else if (_hasMore && !_loading)
                  Center(
                    child: TextButton(
                      onPressed: _loadMore,
                      child: const Text('Load more'),
                    ),
                  )
                else if (_loading && _loads.isNotEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _OnAccountTile extends StatelessWidget {
  const _OnAccountTile({required this.selected, required this.onTap});

  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return _PickerCard(
      selected: selected,
      onTap: onTap,
      child: Row(
        children: [
          Icon(
            Icons.account_balance_wallet_outlined,
            color: selected ? AppColors.primary : colors.textSecondary,
          ),
          SizedBox(width: dimensions.width(12)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'On account / Advance',
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                SizedBox(height: dimensions.height(3)),
                Text(
                  'Lowers the customer balance; does not mark a challan paid.',
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: dimensions.font(12),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _UnpaidLoadTile extends StatelessWidget {
  const _UnpaidLoadTile({
    required this.load,
    required this.selected,
    required this.onTap,
  });

  final LoadEntry load;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final remaining = (load.totalAmount - load.paidAmount)
        .clamp(0, double.infinity)
        .toDouble();
    final challan = load.challanNumber.startsWith('#')
        ? load.challanNumber
        : '#${load.challanNumber}';
    return _PickerCard(
      selected: selected,
      onTap: onTap,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$challan · ${load.productName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                SizedBox(height: dimensions.height(4)),
                Text(
                  '${Fmt.quarryDate(load.loadedAt)} · ${load.paymentStatus.label}',
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: dimensions.font(12),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(width: dimensions.width(10)),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                'Due',
                style: TextStyle(
                  color: AppColors.error,
                  fontSize: dimensions.font(11.5),
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                Fmt.moneyExact(remaining),
                style: TextStyle(
                  color: AppColors.error,
                  fontSize: dimensions.font(14),
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PickerCard extends StatelessWidget {
  const _PickerCard({
    required this.selected,
    required this.onTap,
    required this.child,
  });

  final bool selected;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final radius = BorderRadius.circular(dimensions.scale(10));
    return Material(
      color: selected ? AppColors.brandSofter : colors.card,
      borderRadius: radius,
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: Container(
          padding: dimensions.insets(left: 14, top: 12, right: 14, bottom: 12),
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(
              color: selected ? AppColors.primary : colors.border,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}
