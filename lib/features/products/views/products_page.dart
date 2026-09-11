import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_widgets.dart';
import '../models/product.dart';
import '../../loading/controllers/repository_provider.dart';
import 'product_form_page.dart';

/// Products / Quality management: list of products with default rate + unit.
class ProductsPage extends StatelessWidget {
  const ProductsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final products = repo.products;

    return Scaffold(
      appBar: AppBar(title: const Text('Products / Quality')),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'fab_add_product',
        onPressed: () => _openForm(context),
        icon: const Icon(Icons.add),
        label: const Text('Product'),
      ),
      body: products.isEmpty
          ? EmptyState(
              icon: Icons.category_outlined,
              title: 'No products yet',
              message: 'Add the materials you sell with their unit and rate.',
              action: ElevatedButton.icon(
                onPressed: () => _openForm(context),
                icon: const Icon(Icons.add),
                label: const Text('Add Product'),
              ),
            )
          : ListView.separated(
              padding: EdgeInsets.all(Dimensions.w(16)),
              itemCount: products.length,
              separatorBuilder: (_, _) => SizedBox(height: Dimensions.h(10)),
              itemBuilder: (context, i) => _ProductTile(product: products[i]),
            ),
    );
  }

  static void _openForm(BuildContext context, {Product? product}) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ProductFormPage(product: product)),
    );
  }
}

class _ProductTile extends StatelessWidget {
  const _ProductTile({required this.product});

  final Product product;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return InkWell(
      borderRadius: BorderRadius.circular(Dimensions.r(14)),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => ProductFormPage(product: product)),
      ),
      child: SectionCard(
        padding: EdgeInsets.symmetric(
          horizontal: Dimensions.w(16),
          vertical: Dimensions.h(14),
        ),
        child: Row(
          children: [
            Container(
              width: Dimensions.r(44),
              height: Dimensions.r(44),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(Dimensions.r(12)),
              ),
              child: const Icon(Icons.landscape, color: AppColors.primary),
            ),
            SizedBox(width: Dimensions.w(14)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    product.name,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: colors.textPrimary,
                    ),
                  ),
                  SizedBox(height: Dimensions.h(3)),
                  Text(
                    'Sold by ${product.unit.label}',
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: Dimensions.sp(12.5),
                    ),
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  Fmt.money(product.defaultRate),
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary,
                  ),
                ),
                Text(
                  'per ${product.unit.shortLabel}',
                  style: TextStyle(
                    color: colors.textTertiary,
                    fontSize: Dimensions.sp(11.5),
                  ),
                ),
                if (!product.active)
                  Padding(
                    padding: EdgeInsets.only(top: Dimensions.h(2)),
                    child: Text(
                      'Inactive',
                      style: TextStyle(
                        color: AppColors.warn,
                        fontSize: Dimensions.sp(11),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
