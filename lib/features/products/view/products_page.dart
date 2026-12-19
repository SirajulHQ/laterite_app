import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/coalescer.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/app_search_field.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/quarry_repository.dart';
import '../../loading/controller/repository_scope.dart';
import '../../reports/model/product_report.dart';
import '../../reports/model/report_range.dart';
import '../model/product.dart';
import '../model/product_filters.dart';
import '../model/product_labels.dart';
import 'product_form_page.dart';

/// Products list styled to the Quarry Manager reference: a search pill and one
/// card per product with its status, this month's sold quantity and its rate.
///
/// The quantity comes from one bounded product report for the current IST
/// month (the same read the Reports screen uses). The app does not track
/// stock, so the card shows what was sold rather than what is on hand.
class ProductsPage extends StatefulWidget {
  const ProductsPage({super.key, this.clock});

  /// Source of "now" for the month's report. Defaults to [DateTime.now].
  final DateTime Function()? clock;

  @override
  State<ProductsPage> createState() => _ProductsPageState();
}

class _ProductsPageState extends State<ProductsPage> {
  /// How long a burst of repository notifications is gathered into one report
  /// read (the same window the Customers and Trucks pages use).
  static const _repoChangeWindow = Duration(seconds: 1);

  final _search = TextEditingController();
  String _query = '';

  /// This month's per-product totals. Null until the first read answers; once
  /// loaded it is only replaced by a newer read.
  ProductReport? _report;
  bool _reportFailed = false;
  bool _refreshing = false;
  int _reportSeq = 0;

  QuarryRepository? _repository;
  late final Coalescer _reloadOnChange = Coalescer(
    window: _repoChangeWindow,
    onFire: _reloadQuietly,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final repo = RepositoryScope.read(context);
    if (!identical(repo, _repository)) {
      _repository?.removeListener(_onRepositoryChanged);
      _repository = repo..addListener(_onRepositoryChanged);
      _loadReport();
    }
  }

  void _onRepositoryChanged() {
    if (!_refreshing) _reloadOnChange.trigger();
  }

  void _reloadQuietly() {
    if (!mounted) return;
    _loadReport();
  }

  @override
  void dispose() {
    _reloadOnChange.dispose();
    _repository?.removeListener(_onRepositoryChanged);
    _search.dispose();
    super.dispose();
  }

  Future<Object?> _loadReport() async {
    final seq = ++_reportSeq;
    final repo = RepositoryScope.read(context);
    final now = (widget.clock ?? DateTime.now)();
    try {
      final report = await repo.fetchProductReport(
        ReportRange.preset(ReportPreset.thisMonth, now: now),
      );
      if (!mounted || seq != _reportSeq) return null;
      setState(() {
        _report = report;
        _reportFailed = false;
      });
      return null;
    } catch (error) {
      if (!mounted || seq != _reportSeq) return null;
      // Keep the last figures visible but mark them stale. Presenting an old
      // total as current would be worse than acknowledging the failed reload.
      setState(() => _reportFailed = true);
      return error;
    }
  }

  Future<void> _refresh() async {
    final repo = RepositoryScope.read(context);
    // refresh() notifies this page after reloading master data. Suppress and
    // cancel that delayed listener path because this gesture awaits one report
    // read explicitly; otherwise one pull can start two competing reads.
    _reloadOnChange.cancel();
    _refreshing = true;
    try {
      await repo.refresh();
    } catch (error) {
      if (mounted) {
        ToastificationHelper.showError(context, friendlyErrorMessage(error));
      }
      return;
    } finally {
      _refreshing = false;
    }
    final reportError = await _loadReport();
    if (reportError != null && mounted) {
      ToastificationHelper.showError(
        context,
        friendlyErrorMessage(reportError),
      );
    }
  }

  void _clearSearch() {
    _search.clear();
    setState(() => _query = '');
  }

  void _openForm({Product? product}) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ProductFormPage(product: product)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final repo = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;
    final all = repo.products;
    final products = ProductFilters.apply(
      products: all,
      query: _query,
      filter: ProductFilter.all,
    );

    return Scaffold(
      backgroundColor: colors.background,
      appBar: SlateAppBar(
        title: 'Products',
        actions: [
          if (all.isNotEmpty)
            Center(
              child: Padding(
                padding: EdgeInsets.only(right: d.width(16)),
                child: Text(
                  ProductLabels.count(
                    shown: products.length,
                    total: all.length,
                  ),
                  key: const ValueKey('products-count'),
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.7),
                    fontSize: d.font(13),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
        ],
      ),
      floatingActionButton: (!canWrite || all.isEmpty)
          ? null
          : FloatingActionButton(
              heroTag: 'fab_add_product',
              tooltip: 'Add product',
              backgroundColor: AppColors.accent,
              foregroundColor: AppColors.onAccent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(d.scale(18)),
              ),
              onPressed: _openForm,
              child: const Icon(Icons.add_rounded),
            ),
      body: Column(
        children: [
          if (all.isNotEmpty)
            Padding(
              padding: d.insets(left: 16, top: 16, right: 16, bottom: 4),
              child: AppSearchField(
                controller: _search,
                hint: 'Search product or category...',
                onChanged: (v) => setState(() => _query = v),
              ),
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
                                  onPressed: _openForm,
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
                            ProductFilter.all,
                          ),
                          onClear: _clearSearch,
                        ),
                      ],
                    )
                  : ListView.separated(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: d.insets(
                        left: 16,
                        top: 12,
                        right: 16,
                        bottom: 96,
                      ),
                      itemCount: products.length,
                      separatorBuilder: (_, _) =>
                          SizedBox(height: d.height(12)),
                      itemBuilder: (context, i) {
                        final product = products[i];
                        return _ProductCard(
                          key: ValueKey('product-card-${product.id}'),
                          product: product,
                          soldLabel: ProductLabels.soldThisMonth(
                            product,
                            _report,
                            failed: _reportFailed,
                          ),
                          onTap: canWrite
                              ? () => _openForm(product: product)
                              : null,
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProductCard extends StatelessWidget {
  const _ProductCard({
    super.key,
    required this.product,
    required this.soldLabel,
    required this.onTap,
  });

  final Product product;
  final String soldLabel;

  /// Null for a read-only session: the card is not tappable.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final radius = BorderRadius.circular(d.scale(12));

    return Material(
      color: colors.card,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: colors.textTertiary.withValues(alpha: 0.6)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: d.insets(left: 16, top: 14, right: 16, bottom: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      product.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: d.font(16),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  SizedBox(width: d.width(8)),
                  _StatusBadge(active: product.active),
                ],
              ),
              SizedBox(height: d.height(6)),
              Divider(height: d.height(1), thickness: 1, color: colors.border),
              SizedBox(height: d.height(10)),
              // The rate keeps its natural size up to 60% of the row and
              // scales down beyond that (a very large rate or text scale), so
              // it never overflows; the sold line ellipsizes in what is left.
              LayoutBuilder(
                builder: (context, constraints) => Row(
                  children: [
                    Expanded(
                      child: Text(
                        soldLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: d.font(14),
                        ),
                      ),
                    ),
                    SizedBox(width: d.width(8)),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: constraints.maxWidth * 0.6,
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Text(
                          ProductLabels.rate(product),
                          maxLines: 1,
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: d.font(16),
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Green "Active" pill, or a grey "Inactive" one for a product hidden from
/// Load Entry.
class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.active});

  final bool active;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return Container(
      padding: d.insets(left: 10, top: 3, right: 10, bottom: 3),
      decoration: BoxDecoration(
        color: active ? AppColors.successContainer : colors.surfaceLight,
        borderRadius: BorderRadius.circular(AppRadii.full),
      ),
      child: Text(
        active ? 'Active' : 'Inactive',
        style: TextStyle(
          color: active ? AppColors.onSuccessContainer : colors.textSecondary,
          fontSize: d.font(12),
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
