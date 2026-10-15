import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../loading/controller/repository_provider.dart';

/// Daily sales report: pick any date and see loads, product movement, sales
/// and the collections mix for that day (product plan §7).
class ReportsPage extends StatefulWidget {
  const ReportsPage({super.key});

  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> {
  DateTime _day = DateTime.now();

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (picked != null) setState(() => _day = picked);
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final summary = repo.summaryFor(_day);
    final colors = context.colors;

    return Scaffold(
      appBar: AppBar(title: const Text('Daily Report')),
      body: ListView(
        padding: EdgeInsets.all((Dimensions.width10 * 1.6)),
        children: [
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
                borderRadius: BorderRadius.circular(
                  (Dimensions.radius15 * 0.8),
                ),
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
              Expanded(child: _stat(context, 'Loads', '${summary.totalLoads}')),
              SizedBox(width: (Dimensions.width10 * 1.2)),
              Expanded(
                child: _stat(context, 'Sales', Fmt.money(summary.totalSales)),
              ),
            ],
          ),
          SizedBox(height: (Dimensions.height10 * 1.2)),
          Row(
            children: [
              Expanded(
                child: _stat(
                  context,
                  'Expenses',
                  Fmt.money(summary.totalExpenses),
                  valueColor: summary.totalExpenses > 0 ? AppColors.warn : null,
                ),
              ),
              SizedBox(width: (Dimensions.width10 * 1.2)),
              Expanded(
                child: _stat(
                  context,
                  'Net profit',
                  Fmt.money(summary.netProfit),
                  valueColor: summary.netProfit < 0
                      ? AppColors.warn
                      : AppColors.ok,
                ),
              ),
            ],
          ),
          SizedBox(height: (Dimensions.height10 * 1.2)),
          SectionCard(
            title: 'Product report',
            child: summary.byProduct.isEmpty
                ? Text(
                    'No loads on this day.',
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: (Dimensions.font16 * 0.875),
                    ),
                  )
                : Column(
                    children: summary.byProduct.entries.map((e) {
                      final product = repo.productById(e.key);
                      final b = e.value;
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
                                    '${b.loads} loads · ${Fmt.qty(b.quantity)} ${product?.unit.shortLabel ?? ''}',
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
                              Fmt.money(b.amount),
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
                _row(context, 'Cash', summary.cashCollected),
                _row(context, 'UPI', summary.upiCollected),
                _row(context, 'Bank transfer', summary.bankCollected),
                _row(context, 'Cheque', summary.chequeCollected),
                Divider(height: Dimensions.height20),
                _row(
                  context,
                  'Total collected',
                  summary.totalCollected,
                  bold: true,
                ),
                _row(
                  context,
                  'Credit (outstanding)',
                  summary.creditOutstanding,
                  color: AppColors.warn,
                ),
              ],
            ),
          ),
        ],
      ),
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
