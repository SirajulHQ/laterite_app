import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/list_filter_bar.dart';
import '../model/product.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_provider.dart';
import '../model/product_filters.dart';
import 'product_form_page.dart';

/// Products / Quality management: list of products with default rate + unit,
/// with search and an Active / Inactive filter.
class ProductsPage extends StatefulWidget {
  const ProductsPage({super.key});

  @override
  State<ProductsPage> createState() => _ProductsPageState();

  static void _openForm(BuildContext context, {Product? product}) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ProductFormPage(product: product)),
    );
  }
}

class _ProductsPageState extends State<ProductsPage> {
  final _search = TextEditingController();
  String _query = '';
  ProductFilter _filter = ProductFilter.all;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      await RepositoryScope.read(context).refresh();
    } catch (error) {
      if (mounted) {
        ToastificationHelper.showError(context, friendlyErrorMessage(error));
      }
    }
  }

  void _clearFilters() {
    _search.clear();
    setState(() {
      _query = '';
      _filter = ProductFilter.all;
    });
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;
    final all = repo.products;
    final products = ProductFilters.apply(
      products: all,
      query: _query,
      filter: _filter,
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Products / Quality')),
      floatingActionButton: (!canWrite || all.isEmpty)
          ? null
          : FloatingActionButton.extended(
              heroTag: 'fab_add_product',
              onPressed: () => ProductsPage._openForm(context),
              icon: const Icon(Icons.add),
              label: const Text('Product'),
            ),
      body: Column(
        children: [
          if (all.isNotEmpty)
            ListFilterBar<ProductFilter>(
              searchHint: 'Search products',
              query: _query,
              searchController: _search,
              onSearchChanged: (v) => setState(() => _query = v),
              options: const [
                FilterOption(value: ProductFilter.all, label: 'All'),
                FilterOption(value: ProductFilter.active, label: 'Active'),
                FilterOption(value: ProductFilter.inactive, label: 'Inactive'),
              ],
              selected: _filter,
              allValue: ProductFilter.all,
              onSelected: (v) => setState(() => _filter = v),
              onClear: _clearFilters,
              shownCount: products.length,
              totalCount: all.length,
            ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _refresh,
              child: all.isEmpty
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        EmptyState(
                          icon: Icons.category_outlined,
                          title: 'No products yet',
                          message: canWrite
                              ? 'Add the materials you sell with their unit and rate.'
                              : null,
                          action: canWrite
                              ? ElevatedButton.icon(
                                  onPressed: () =>
                                      ProductsPage._openForm(context),
                                  icon: const Icon(Icons.add),
                                  label: const Text('Add Product'),
                                )
                              : null,
                        ),
                      ],
                    )
                  : products.isEmpty
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        NoMatchesState(
                          message: ProductFilters.noMatchesMessage(
                            _query,
                            _filter,
                          ),
                          onClear: _clearFilters,
                        ),
                      ],
                    )
                  : ListView.separated(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.all((Dimensions.width10 * 1.6)),
                      itemCount: products.length,
                      separatorBuilder: (_, _) =>
                          SizedBox(height: Dimensions.height10),
                      itemBuilder: (context, i) => _ProductTile(
                        product: products[i],
                        canWrite: canWrite,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProductTile extends StatelessWidget {
  const _ProductTile({required this.product, required this.canWrite});

  final Product product;
  final bool canWrite;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return InkWell(
      borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.933333)),
      onTap: canWrite
          ? () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => ProductFormPage(product: product),
              ),
            )
          : null,
      child: SectionCard(
        padding: EdgeInsets.symmetric(
          horizontal: (Dimensions.width10 * 1.6),
          vertical: (Dimensions.height10 * 1.4),
        ),
        child: Row(
          children: [
            Container(
              width: (Dimensions.radius15 * 2.933333),
              height: (Dimensions.radius15 * 2.933333),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(
                  (Dimensions.radius15 * 0.8),
                ),
              ),
              child: const Icon(Icons.landscape, color: AppColors.primary),
            ),
            SizedBox(width: (Dimensions.width10 * 1.4)),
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
                  SizedBox(height: (Dimensions.height10 * 0.3)),
                  Text(
                    'Sold by ${product.unit.label}',
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: (Dimensions.font16 * 0.78125),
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
                    fontSize: (Dimensions.font16 * 0.71875),
                  ),
                ),
                if (!product.active)
                  Padding(
                    padding: EdgeInsets.only(top: (Dimensions.height10 * 0.2)),
                    child: Text(
                      'Inactive',
                      style: TextStyle(
                        color: AppColors.warn,
                        fontSize: (Dimensions.font16 * 0.6875),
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
