import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/enums/enums.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/paged_list_controller.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../../core/widgets/by_id_loader.dart';
import '../../auth/model/permissions.dart';
import '../../challan/view/challan_page.dart';
import '../../loading/controller/repository_scope.dart';
import '../../loading/model/load_entry.dart';
import '../../main_navigation/view/main_navigation_page.dart';
import '../../main_navigation/widgets/floating_nav_bar.dart';
import '../../payments/model/payment.dart';
import '../../payments/view/payment_form_page.dart';
import 'load_form_page.dart';

/// Full detail of a single load / sale transaction.
class LoadDetailPage extends StatelessWidget {
  const LoadDetailPage({super.key, required this.loadId, this.initial});

  final String loadId;
  final LoadEntry? initial;

  @override
  Widget build(BuildContext context) {
    return ByIdLoader<LoadEntry>(
      title: 'Load Details',
      notFoundMessage: 'This load no longer exists',
      initial: initial,
      fetch: (repo) => repo.fetchLoad(loadId),
      equals: (a, b) => mapEquals(a.toJson(), b.toJson()),
      appBarBuilder: (context, title) => SlateAppBar(
        title: title,
        toolbarHeight: context.dimensions.touchHeight(56),
      ),
      builder: (context, load, handle) => _content(context, load, handle),
    );
  }

  Widget _content(BuildContext context, LoadEntry load, ByIdHandle handle) {
    final dimensions = context.dimensions;
    final repo = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;
    final customer = repo.customerById(load.customerId);
    final truck = repo.truckById(load.truckId);
    final unit = MeasurementUnit.fromName(load.unit);
    final balance = (load.totalAmount - load.paidAmount).clamp(
      0,
      double.infinity,
    );
    final colors = context.colors;
    final challan = _challanLabel(load.challanNumber);

    return Scaffold(
      backgroundColor: colors.background,
      appBar: SlateAppBar(
        title: 'Load $challan',
        toolbarHeight: dimensions.touchHeight(56),
        actions: canWrite
            ? [
                IconButton(
                  tooltip: 'Edit',
                  icon: Icon(Icons.edit_outlined, size: dimensions.scale(22)),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => LoadFormPage.edit(load)),
                  ),
                ),
                SizedBox(width: dimensions.width(4)),
              ]
            : null,
      ),
      body: RefreshIndicator(
        onRefresh: handle.refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: dimensions.insets(left: 16, top: 16, right: 16, bottom: 20),
          children: [
            _ReferenceCard(
              child: _challanSummary(context, load: load, challan: challan),
            ),
            SizedBox(height: dimensions.height(16)),
            _ReferenceCard(
              child: _partyAndTruck(
                context,
                customerName: customer?.name ?? '—',
                customerPhone: customer?.phone ?? '',
                customerLocation: _customerLocation(
                  customer?.company ?? '',
                  customer?.address ?? '',
                ),
                truckNumber: truck?.number ?? '—',
                truckType: truck?.truckType ?? '',
                driverName: load.driverName.isNotEmpty
                    ? load.driverName
                    : truck?.driverName ?? '',
                driverPhone: load.driverPhone.isNotEmpty
                    ? load.driverPhone
                    : truck?.driverPhone ?? '',
                labourNames: load.labourAssignments
                    .map((item) => item.name)
                    .where((name) => name.isNotEmpty)
                    .toList(),
              ),
            ),
            SizedBox(height: dimensions.height(16)),
            _ReferenceCard(
              child: _materialAndBilling(context, load: load, unit: unit),
            ),
            SizedBox(height: dimensions.height(16)),
            _ReferenceCard(
              child: _paymentHistory(
                context,
                load: load,
                balance: balance.toDouble(),
                canWrite: canWrite,
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _bottomActions(
            context,
            load: load,
            balance: balance.toDouble(),
            canWrite: canWrite,
            handle: handle,
          ),
          FloatingNavBar(
            selectedIndex: 1,
            onDestinationSelected: (index) =>
                _selectDestination(context, index, canWrite),
            items: const [
              FloatingNavItem(
                icon: Icons.dashboard_outlined,
                selectedIcon: Icons.dashboard_rounded,
                label: 'Dashboard',
              ),
              FloatingNavItem(
                icon: Icons.receipt_long_outlined,
                selectedIcon: Icons.receipt_long_rounded,
                label: 'Sales',
              ),
              FloatingNavItem(
                icon: Icons.local_shipping_outlined,
                selectedIcon: Icons.local_shipping_rounded,
                label: 'Load',
                emphasized: true,
              ),
              FloatingNavItem(
                icon: Icons.groups_outlined,
                selectedIcon: Icons.groups_rounded,
                label: 'Customers',
              ),
              FloatingNavItem(
                icon: Icons.more_horiz_rounded,
                selectedIcon: Icons.more_horiz_rounded,
                label: 'More',
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _challanSummary(
    BuildContext context, {
    required LoadEntry load,
    required String challan,
  }) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _fieldLabel(context, 'Challan Number'),
                  SizedBox(height: dimensions.height(4)),
                  Text(
                    challan,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: dimensions.font(24),
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.3,
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(width: dimensions.width(12)),
            PaymentStatusChip(
              status: load.paymentStatus,
              dense: true,
              referenceStyle: true,
            ),
          ],
        ),
        SizedBox(height: dimensions.height(6)),
        Text(
          Fmt.istDateTime(load.loadedAt).replaceFirst(',', ' ·'),
          style: TextStyle(
            color: colors.textSecondary,
            fontSize: dimensions.font(15),
          ),
        ),
      ],
    );
  }

  Widget _partyAndTruck(
    BuildContext context, {
    required String customerName,
    required String customerPhone,
    required String customerLocation,
    required String truckNumber,
    required String truckType,
    required String driverName,
    required String driverPhone,
    required List<String> labourNames,
  }) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _iconHeading(context, label: 'Customer', icon: Icons.apartment_rounded),
        SizedBox(height: dimensions.height(6)),
        Text(
          customerName,
          style: TextStyle(
            color: colors.textPrimary,
            fontSize: dimensions.font(17),
            fontWeight: FontWeight.w700,
          ),
        ),
        if (customerPhone.isNotEmpty || customerLocation.isNotEmpty) ...[
          SizedBox(height: dimensions.height(4)),
          Text(
            [
              if (customerPhone.isNotEmpty) customerPhone,
              if (customerLocation.isNotEmpty) customerLocation,
            ].join(' · '),
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: dimensions.font(14.5),
            ),
          ),
        ],
        Padding(
          padding: EdgeInsets.symmetric(vertical: dimensions.height(14)),
          child: Divider(height: 1, color: colors.border),
        ),
        _iconHeading(
          context,
          label: 'Truck & Crew',
          icon: Icons.local_shipping_outlined,
        ),
        SizedBox(height: dimensions.height(6)),
        Text(
          [truckNumber, if (truckType.isNotEmpty) truckType].join(' · '),
          style: TextStyle(
            color: colors.textPrimary,
            fontSize: dimensions.font(17),
            fontWeight: FontWeight.w700,
          ),
        ),
        if (driverName.isNotEmpty || driverPhone.isNotEmpty) ...[
          SizedBox(height: dimensions.height(4)),
          Text(
            [
              if (driverName.isNotEmpty) 'Driver: $driverName',
              if (driverPhone.isNotEmpty) driverPhone,
            ].join(' · '),
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: dimensions.font(14.5),
            ),
          ),
        ],
        if (labourNames.isNotEmpty) ...[
          SizedBox(height: dimensions.height(4)),
          Text(
            'Labour: ${labourNames.join(', ')}',
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: dimensions.font(14.5),
            ),
          ),
        ],
      ],
    );
  }

  Widget _materialAndBilling(
    BuildContext context, {
    required LoadEntry load,
    required MeasurementUnit unit,
  }) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Material & Billing',
          style: TextStyle(
            color: colors.textPrimary,
            fontSize: dimensions.font(18),
            fontWeight: FontWeight.w700,
          ),
        ),
        SizedBox(height: dimensions.height(12)),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _billingCell(
                context,
                label: 'Product',
                value: load.productName,
              ),
            ),
            SizedBox(width: dimensions.width(16)),
            Expanded(
              child: _billingCell(
                context,
                label: 'Quantity',
                value: '${Fmt.qty(load.quantity)} ${_quantityUnit(unit)}',
              ),
            ),
          ],
        ),
        SizedBox(height: dimensions.height(12)),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _billingCell(
                context,
                label: 'Rate',
                value: '${Fmt.money(load.rate)} / ${_rateUnit(unit)}',
              ),
            ),
            SizedBox(width: dimensions.width(16)),
            Expanded(
              child: _billingCell(
                context,
                label: 'Total Amount',
                value: Fmt.money(load.totalAmount),
                bold: true,
              ),
            ),
          ],
        ),
        if (load.notes.isNotEmpty) ...[
          Padding(
            padding: EdgeInsets.symmetric(vertical: dimensions.height(12)),
            child: Divider(height: 1, color: colors.border),
          ),
          _billingCell(context, label: 'Notes', value: load.notes),
        ],
      ],
    );
  }

  Widget _paymentHistory(
    BuildContext context, {
    required LoadEntry load,
    required double balance,
    required bool canWrite,
  }) {
    return _LoadPaymentHistory(
      loadId: loadId,
      paidAmount: load.paidAmount,
      balance: balance,
      canWrite: canWrite,
      onRecord: canWrite && balance > 0.5
          ? () => _openPayment(context, load, balance)
          : null,
    );
  }

  Widget _bottomActions(
    BuildContext context, {
    required LoadEntry load,
    required double balance,
    required bool canWrite,
    required ByIdHandle handle,
  }) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return Container(
      color: colors.background,
      padding: dimensions.insets(left: 16, top: 10, right: 16, bottom: 10),
      child: Column(
        children: [
          SizedBox(
            width: double.infinity,
            height: dimensions.touchHeight(48),
            child: ElevatedButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ChallanPage(loadId: loadId, initial: load),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.print_outlined, size: dimensions.scale(19)),
                  SizedBox(width: dimensions.width(9)),
                  Text(
                    'Print / Share ',
                    style: TextStyle(fontSize: dimensions.font(15)),
                  ),
                  Text(
                    'Challan',
                    style: TextStyle(fontSize: dimensions.font(15)),
                  ),
                ],
              ),
            ),
          ),
          if (canWrite) ...[
            SizedBox(height: dimensions.height(8)),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: dimensions.touchHeight(48),
                    child: OutlinedButton.icon(
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => LoadFormPage.edit(load),
                        ),
                      ),
                      icon: Icon(
                        Icons.edit_outlined,
                        size: dimensions.scale(18),
                      ),
                      label: const Text('Edit'),
                    ),
                  ),
                ),
                SizedBox(width: dimensions.width(9)),
                Expanded(
                  child: SizedBox(
                    height: dimensions.touchHeight(48),
                    child: OutlinedButton.icon(
                      onPressed: () => _delete(context, handle),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.error,
                        side: const BorderSide(color: AppColors.error),
                      ),
                      icon: Icon(
                        Icons.delete_outline,
                        size: dimensions.scale(18),
                      ),
                      label: const Text('Delete'),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _billingCell(
    BuildContext context, {
    required String label,
    required String value,
    bool bold = false,
  }) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _fieldLabel(context, label),
        SizedBox(height: dimensions.height(4)),
        Text(
          value,
          maxLines: label == 'Notes' ? null : 2,
          overflow: label == 'Notes' ? null : TextOverflow.ellipsis,
          style: TextStyle(
            color: colors.textPrimary,
            fontSize: dimensions.font(14.5),
            fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
          ),
        ),
      ],
    );
  }

  Widget _fieldLabel(BuildContext context, String label) {
    final dimensions = context.dimensions;
    return Text(
      label,
      style: TextStyle(
        color: context.colors.textSecondary,
        fontSize: dimensions.font(12.5),
        fontWeight: FontWeight.w700,
      ),
    );
  }

  Widget _iconHeading(
    BuildContext context, {
    required String label,
    required IconData icon,
  }) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return Row(
      children: [
        Expanded(child: _fieldLabel(context, label)),
        Icon(icon, size: dimensions.scale(20), color: colors.textPrimary),
      ],
    );
  }

  Future<void> _openPayment(
    BuildContext context,
    LoadEntry load,
    double balance,
  ) {
    return Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PaymentFormPage(
          customerId: load.customerId,
          loadId: loadId,
          suggestedAmount: balance,
        ),
      ),
    );
  }

  Future<void> _delete(BuildContext context, ByIdHandle handle) async {
    final ok = await confirmActionDialog(
      context,
      title: 'Delete load?',
      message:
          'This load and its linked payments will be moved to Recently Deleted. '
          'You can restore within 30 days.',
      confirmLabel: 'Delete Load',
    );
    if (!ok || !context.mounted) return;
    try {
      final repository = RepositoryScope.read(context);
      await handle.closeAfter(() => repository.deleteLoad(loadId));
      if (context.mounted) Navigator.pop(context);
    } catch (error) {
      if (context.mounted) {
        ToastificationHelper.showError(context, friendlyErrorMessage(error));
      }
    }
  }

  void _selectDestination(BuildContext context, int index, bool canWrite) {
    if (index == 2) {
      if (!canWrite) return;
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const LoadFormPage()),
      );
      return;
    }

    final pageIndex = index > 2 ? index - 1 : index;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (_) => MainNavigationPage(initialIndex: pageIndex),
      ),
      (_) => false,
    );
  }

  static String _quantityUnit(MeasurementUnit unit) => switch (unit) {
    MeasurementUnit.tonnes => 'tons',
    MeasurementUnit.truckLoad => 'loads',
    _ => unit.shortLabel,
  };

  static String _rateUnit(MeasurementUnit unit) => switch (unit) {
    MeasurementUnit.tonnes => 'ton',
    MeasurementUnit.truckLoad => 'load',
    _ => unit.shortLabel,
  };

  static String _challanLabel(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return '#—';
    return trimmed.startsWith('#') ? trimmed : '#$trimmed';
  }

  static String _customerLocation(String company, String address) {
    if (company.trim().isNotEmpty) return company.trim();
    return address.trim();
  }
}

class _ReferenceCard extends StatelessWidget {
  const _ReferenceCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(dimensions.width(18)),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(dimensions.scale(12)),
        border: Border.all(color: colors.border),
      ),
      child: child,
    );
  }
}

class _LoadPaymentHistory extends StatefulWidget {
  const _LoadPaymentHistory({
    required this.loadId,
    required this.paidAmount,
    required this.balance,
    required this.canWrite,
    required this.onRecord,
  });

  final String loadId;
  final double paidAmount;
  final double balance;
  final bool canWrite;
  final Future<void> Function()? onRecord;

  @override
  State<_LoadPaymentHistory> createState() => _LoadPaymentHistoryState();
}

class _LoadPaymentHistoryState extends State<_LoadPaymentHistory> {
  late PagedListController<Payment> _controller;
  bool _initialised = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialised) return;
    _initialised = true;
    final repo = RepositoryScope.read(context);
    _controller = PagedListController<Payment>(
      idOf: (payment) => payment.id,
      fetch: ({required offset, required limit}) => repo.fetchLoadPaymentsPage(
        loadId: widget.loadId,
        offset: offset,
        limit: limit,
      ),
    )..loadFirst();
  }

  @override
  void didUpdateWidget(covariant _LoadPaymentHistory oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_initialised &&
        (oldWidget.loadId != widget.loadId ||
            oldWidget.paidAmount != widget.paidAmount)) {
      _controller.loadFirst();
    }
  }

  @override
  void dispose() {
    if (_initialised) _controller.dispose();
    super.dispose();
  }

  Future<void> _record() async {
    await widget.onRecord?.call();
    if (mounted) await _controller.loadFirst();
  }

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final payments = _controller.items;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Payment History',
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: dimensions.font(18),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (widget.balance > 0.5)
                  InkWell(
                    borderRadius: BorderRadius.circular(dimensions.scale(6)),
                    onTap: widget.canWrite ? _record : null,
                    child: Padding(
                      padding: dimensions.insets(left: 6, top: 4, bottom: 4),
                      child: Text(
                        'Balance: ${Fmt.money(widget.balance)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppColors.error,
                          fontSize: dimensions.font(13),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            Padding(
              padding: EdgeInsets.symmetric(vertical: dimensions.height(12)),
              child: Divider(height: 1, color: colors.border),
            ),
            if (_controller.isLoadingFirst)
              Center(
                child: SizedBox(
                  width: dimensions.scale(22),
                  height: dimensions.scale(22),
                  child: const CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else if (payments.isEmpty && _controller.error != null)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Could not load payments',
                      style: TextStyle(color: colors.textSecondary),
                    ),
                  ),
                  TextButton(
                    onPressed: _controller.retry,
                    child: const Text('Retry'),
                  ),
                ],
              )
            else if (payments.isEmpty)
              Text(
                'No payments recorded',
                style: TextStyle(
                  color: colors.textSecondary,
                  fontSize: dimensions.font(14),
                ),
              )
            else ...[
              for (var index = 0; index < payments.length; index++) ...[
                if (index > 0) Divider(height: 1, color: colors.border),
                _paymentRow(context, payments[index]),
              ],
              if (_controller.isLoading)
                Padding(
                  padding: EdgeInsets.only(top: dimensions.height(10)),
                  child: const Center(child: CircularProgressIndicator()),
                )
              else if (_controller.error != null)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: _controller.retry,
                    child: const Text('Retry'),
                  ),
                )
              else if (_controller.hasMore)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: _controller.loadMore,
                    child: const Text('Load more'),
                  ),
                ),
            ],
          ],
        );
      },
    );
  }

  Widget _paymentRow(BuildContext context, Payment payment) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final detail = [
      Fmt.quarryDate(payment.paidAt),
      payment.method.label,
      if (payment.receiptNumber.isNotEmpty) 'Receipt #${payment.receiptNumber}',
      if (payment.reference.isNotEmpty) 'Ref #${payment.reference}',
    ].join(' · ');
    return Padding(
      padding: EdgeInsets.symmetric(vertical: dimensions.height(10)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  payment.notes.isEmpty ? 'Payment Received' : payment.notes,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: dimensions.font(15),
                    fontWeight: FontWeight.w700,
                  ),
                ),
                SizedBox(height: dimensions.height(3)),
                Text(
                  detail,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: dimensions.font(13),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(width: dimensions.width(10)),
          Text(
            '+ ${Fmt.moneyExact(payment.amount)}',
            style: TextStyle(
              color: AppColors.success,
              fontSize: dimensions.font(16),
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}
