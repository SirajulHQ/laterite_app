import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../loading/controller/repository_provider.dart';

/// Daily sales report: pick any date and see loads, product movement, sales
/// and the collections mix for that day.
///
/// Totals come from v_daily_summary and v_product_daily_breakdown via the
/// repository's server-read wrappers so they stay correct even once transaction
/// lists are paginated.
class ReportsPage extends StatefulWidget {
  const ReportsPage({super.key});

  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> {
  DateTime _day = DateTime.now();

  Map<String, dynamic>? _summary;
  List<Map<String, dynamic>> _products = const [];
  String? _error;
  bool _loading = false;

  /// Bumped by every [_fetchDay]; a reply whose number is no longer the latest
  /// is stale and is discarded.
  int _requestSeq = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _fetchDay(_day);
  }

  /// Loads the report for [day]. Returns the error if it failed (null on
  /// success, or if a newer request has taken over), so a pull-to-refresh can
  /// tell the user while the quiet reloads ignore it. The figures already on
  /// screen are kept when a reload fails.
  ///
  /// The latest request wins: picking another date while one is still loading
  /// used to be dropped, leaving the screen on the previous day's figures.
  /// Now the newer request starts at once and the older reply is discarded.
  Future<Object?> _fetchDay(DateTime day) async {
    final seq = ++_requestSeq;
    setState(() {
      _loading = true;
      _error = null;
    });
    final repo = RepositoryScope.read(context);
    try {
      final results = await Future.wait([
        repo.fetchDailySummary(day),
        repo.fetchProductBreakdown(day),
      ]);
      if (!mounted || seq != _requestSeq) return null;
      setState(() {
        _summary = results[0] as Map<String, dynamic>;
        _products = results[1] as List<Map<String, dynamic>>;
        _loading = false;
      });
      return null;
    } catch (e) {
      if (!mounted || seq != _requestSeq) return null;
      setState(() {
        _loading = false;
        _error = friendlyErrorMessage(e);
      });
      return e;
    }
  }

  /// Pull-to-refresh: keeps the figures on screen on a failure and shows ONE
  /// toast.
  Future<void> _refresh() async {
    final error = await _fetchDay(_day);
    if (error != null && mounted) {
      ToastificationHelper.showError(context, friendlyErrorMessage(error));
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (picked != null) {
      setState(() {
        _day = picked;
        _summary = null; // show loading state for the new day
        _products = const [];
      });
      _fetchDay(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final colors = context.colors;

    return Scaffold(
      appBar: AppBar(title: const Text('Daily Report')),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: _loading && _summary == null
            ? const Center(child: CircularProgressIndicator())
            : _error != null && _summary == null
            ? ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  SizedBox(height: Dimensions.height10 * 6),
                  EmptyState(
                    icon: Icons.error_outline,
                    title: 'Could not load',
                    message: _error,
                  ),
                ],
              )
            : _buildContent(context, repo, colors),
      ),
    );
  }

  Widget _buildContent(BuildContext context, repo, AppThemeColors colors) {
    final summary = _summary!;
    final num totalLoads = summary['total_loads'] as num? ?? 0;
    final double totalSales = (summary['total_sales'] as num?)?.toDouble() ?? 0;
    final double totalExpenses =
        (summary['total_expenses'] as num?)?.toDouble() ?? 0;
    final double netProfit = (summary['net_profit'] as num?)?.toDouble() ?? 0;
    final double cash = (summary['cash_collected'] as num?)?.toDouble() ?? 0;
    final double upi = (summary['upi_collected'] as num?)?.toDouble() ?? 0;
    final double bank = (summary['bank_collected'] as num?)?.toDouble() ?? 0;
    final double cheque =
        (summary['cheque_collected'] as num?)?.toDouble() ?? 0;
    final double totalCollected = cash + upi + bank + cheque;
    final double credit =
        (summary['credit_outstanding'] as num?)?.toDouble() ?? 0;

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.all((Dimensions.width10 * 1.6)),
      children: [
        // Date picker row
        InkWell(
          borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.8)),
          onTap: _pickDate,
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: (Dimensions.width10 * 1.6),
              vertical: (Dimensions.height10 * 1.4),
            ),
            decoration: BoxDecoration(
              color: colors.card,
              borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.8)),
              border: Border.all(color: colors.border),
            ),
            child: Row(
              children: [
                const Icon(Icons.event, color: AppColors.primary),
                SizedBox(width: (Dimensions.width10 * 1.2)),
                Expanded(
                  child: Text(
                    Fmt.date(_day),
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: colors.textPrimary,
                    ),
                  ),
                ),
                Icon(Icons.arrow_drop_down, color: colors.textSecondary),
              ],
            ),
          ),
        ),
        SizedBox(height: (Dimensions.height10 * 1.2)),
        Row(
          children: [
            Expanded(child: _stat(context, 'Loads', '${totalLoads.toInt()}')),
            SizedBox(width: (Dimensions.width10 * 1.2)),
            Expanded(child: _stat(context, 'Sales', Fmt.money(totalSales))),
          ],
        ),
        SizedBox(height: (Dimensions.height10 * 1.2)),
        Row(
          children: [
            Expanded(
              child: _stat(
                context,
                'Expenses',
                Fmt.money(totalExpenses),
                valueColor: totalExpenses > 0 ? AppColors.warn : null,
              ),
            ),
            SizedBox(width: (Dimensions.width10 * 1.2)),
            Expanded(
              child: _stat(
                context,
                'Net profit',
                Fmt.money(netProfit),
                valueColor: netProfit < 0 ? AppColors.warn : AppColors.ok,
              ),
            ),
          ],
        ),
        SizedBox(height: (Dimensions.height10 * 1.2)),
        SectionCard(
          title: 'Product report',
          child: _products.isEmpty
              ? Text(
                  'No loads on this day.',
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: (Dimensions.font16 * 0.875),
                  ),
                )
              : Column(
                  children: _products.map((row) {
                    final productId = row['product_id'] as String?;
                    final product = productId != null
                        ? repo.productById(productId)
                        : null;
                    final loads = (row['loads'] as num?)?.toInt() ?? 0;
                    final qty = (row['quantity'] as num?)?.toDouble() ?? 0;
                    final amount = (row['amount'] as num?)?.toDouble() ?? 0;
                    return Padding(
                      padding: EdgeInsets.symmetric(
                        vertical: (Dimensions.height10 * 0.5),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  product?.name ?? 'Product',
                                  style: TextStyle(
                                    color: colors.textPrimary,
                                    fontSize: (Dimensions.font16 * 0.84375),
                                  ),
                                ),
                                Text(
                                  '$loads loads · ${Fmt.qty(qty)} ${product?.unit.shortLabel ?? ''}',
                                  style: TextStyle(
                                    color: colors.textSecondary,
                                    fontSize: (Dimensions.font16 * 0.75),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(width: Dimensions.width10),
                          Text(
                            Fmt.money(amount),
                            textAlign: TextAlign.right,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.visible,
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: colors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
        ),
        SizedBox(height: (Dimensions.height10 * 1.2)),
        SectionCard(
          title: 'Payment mix (collections)',
          child: Column(
            children: [
              _row(context, 'Cash', cash),
              _row(context, 'UPI', upi),
              _row(context, 'Bank transfer', bank),
              _row(context, 'Cheque', cheque),
              Divider(height: Dimensions.height20),
              _row(context, 'Total collected', totalCollected, bold: true),
              _row(
                context,
                'Credit (outstanding)',
                credit,
                color: AppColors.warn,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _stat(
    BuildContext context,
    String label,
    String value, {
    Color? valueColor,
  }) {
    final colors = context.colors;
    return SectionCard(
      padding: EdgeInsets.all((Dimensions.width10 * 1.4)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: (Dimensions.font16 * 0.78125),
            ),
          ),
          SizedBox(height: (Dimensions.height10 * 0.4)),
          Text(
            value,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: (Dimensions.font16 * 1.125),
              color: valueColor ?? colors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context,
    String label,
    double value, {
    bool bold = false,
    Color? color,
  }) {
    final colors = context.colors;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: (Dimensions.height10 * 0.4)),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: (Dimensions.font16 * 0.8125),
                fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
          Text(
            Fmt.money(value),
            style: TextStyle(
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              color: color ?? colors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
