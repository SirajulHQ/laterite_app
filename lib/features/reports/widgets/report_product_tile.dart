import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/enums/enums.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/formatters.dart';
import '../model/product_report.dart';

/// One product's totals over the range. The page resolves [name] and
/// [unitLabel] from the products master; a deleted product shows
/// "Removed product".
class ReportProductTile extends StatelessWidget {
  const ReportProductTile({
    super.key,
    required this.row,
    required this.name,
    this.unitLabel = '',
  });

  final ProductReportRow row;
  final String name;
  final String unitLabel;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final quantityLabel = row.quantityUnit == 'mixed'
        ? 'mixed units'
        : () {
            final frozenUnit = row.quantityUnit.isEmpty
                ? unitLabel
                : MeasurementUnit.fromName(row.quantityUnit).shortLabel;
            return frozenUnit.isEmpty
                ? Fmt.qty(row.quantity)
                : '${Fmt.qty(row.quantity)} $frozenUnit';
          }();

    return Padding(
      padding: EdgeInsets.symmetric(vertical: dimensions.height(6)),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: dimensions.font(13.5),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: dimensions.height(2)),
                Text(
                  '${row.loads} ${row.loads == 1 ? 'load' : 'loads'} · $quantityLabel',
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: dimensions.font(11.5),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(width: dimensions.width(10)),
          Text(
            Fmt.money(row.amount),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: dimensions.font(14),
              color: colors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
