import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../loading/controllers/repository_provider.dart';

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
        padding: EdgeInsets.all(Dimensions.w(16)),
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(Dimensions.r(12)),
            onTap: _pickDate,
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: Dimensions.w(16),
                vertical: Dimensions.h(14),
              ),
              decoration: BoxDecoration(
                color: colors.card,
                borderRadius: BorderRadius.circular(Dimensions.r(12)),
                border: Border.all(color: colors.border),
              ),
              child: Row(
                children: [
                  const Icon(Icons.event, color: AppColors.primary),
                  SizedBox(width: Dimensions.w(12)),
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
          SizedBox(height: Dimensions.h(12)),
          Row(
            children: [
              Expanded(child: _stat(context, 'Loads', '${summary.totalLoads}')),
              SizedBox(width: Dimensions.w(12)),
              Expanded(
                child: _stat(context, 'Sales', Fmt.money(summary.totalSales)),
              ),
            ],
          ),
          SizedBox(height: Dimensions.h(12)),
          SectionCard(
            title: 'Product report',
            child: summary.byProduct.isEmpty
                ? Text(
                    'No loads on this day.',
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: Dimensions.sp(14),
                    ),
                  )
                : Column(
                    children: summary.byProduct.entries.map((e) {
                      final product = repo.productById(e.key);
                      final b = e.value;
                      return Padding(
                        padding: EdgeInsets.symmetric(
                          vertical: Dimensions.h(5),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                product?.name ?? 'Product',
                                style: TextStyle(
                                  color: colors.textPrimary,
                                  fontSize: Dimensions.sp(13.5),
                                ),
                              ),
                            ),
                            Text(
                              '${b.loads} loads · ${Fmt.qty(b.quantity)} ${product?.unit.shortLabel ?? ''}',
                              style: TextStyle(
                                color: colors.textSecondary,
                                fontSize: Dimensions.sp(12),
                              ),
                            ),
                            SizedBox(width: Dimensions.w(10)),
                            SizedBox(
                              width: Dimensions.w(80),
                              child: Text(
                                Fmt.money(b.amount),
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: colors.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
          ),
          SizedBox(height: Dimensions.h(12)),
          SectionCard(
            title: 'Payment mix (collections)',
            child: Column(
              children: [
                _row(context, 'Cash', summary.cashCollected),
                _row(context, 'UPI', summary.upiCollected),
                _row(context, 'Bank transfer', summary.bankCollected),
                _row(context, 'Cheque', summary.chequeCollected),
                Divider(height: Dimensions.h(20)),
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

  Widget _stat(BuildContext context, String label, String value) {
    final colors = context.colors;
    return SectionCard(
      padding: EdgeInsets.all(Dimensions.w(14)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: Dimensions.sp(12.5),
            ),
          ),
          SizedBox(height: Dimensions.h(4)),
          Text(
            value,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: Dimensions.sp(18),
              color: colors.textPrimary,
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
      padding: EdgeInsets.symmetric(vertical: Dimensions.h(4)),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: Dimensions.sp(13),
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
