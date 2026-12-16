import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/list_filter_bar.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_provider.dart';
import '../model/labour.dart';
import 'labour_detail_page.dart';
import '../model/labour_filters.dart';
import 'labour_form_page.dart';

/// Labour / workers list with a pay total, search and filter chips, grouped
/// under "More".
class LabourPage extends StatefulWidget {
  const LabourPage({super.key, this.clock});

  /// The current time, for the "Not paid this month" chip. Defaults to the
  /// device clock; tests pass their own.
  final DateTime Function()? clock;

  @override
  State<LabourPage> createState() => _LabourPageState();
}

class _LabourPageState extends State<LabourPage> {
  final _search = TextEditingController();
  String _query = '';
  LabourFilter _filter = LabourFilter.all;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _clearFilters() {
    _search.clear();
    setState(() {
      _query = '';
      _filter = LabourFilter.all;
    });
  }

  /// Pull-to-refresh. A failed reload keeps the list on screen (the repository
  /// only swaps its data in once everything has been read) and shows ONE toast.
  Future<void> _refresh() async {
    try {
      await RepositoryScope.read(context).refresh();
    } catch (error) {
      if (mounted) {
        ToastificationHelper.showError(context, friendlyErrorMessage(error));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;
    final labour = LabourFilters.apply(
      workers: repo.labour,
      query: _query,
      filter: _filter,
      now: (widget.clock ?? DateTime.now)(),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Labour')),
      floatingActionButton: (!canWrite || repo.labour.isEmpty)
          ? null
          : FloatingActionButton.extended(
              heroTag: 'fab_add_labour',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const LabourFormPage()),
              ),
              icon: const Icon(Icons.add),
              label: const Text('Labour'),
            ),
      body: repo.labour.isEmpty
          ? RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  EmptyState(
                    icon: Icons.engineering_outlined,
                    title: 'No labour yet',
                    message: canWrite
                        ? 'Add workers with their salary and overtime details.'
                        : null,
                    action: canWrite
                        ? ElevatedButton.icon(
                            onPressed: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const LabourFormPage(),
                              ),
                            ),
                            icon: const Icon(Icons.add),
                            label: const Text('Add Labour'),
                          )
                        : null,
                  ),
                ],
              ),
            )
          : Column(
              children: [
                Container(
                  width: double.infinity,
                  margin: EdgeInsets.fromLTRB(
                    (Dimensions.width10 * 1.6),
                    (Dimensions.height10 * 0.8),
                    (Dimensions.width10 * 1.6),
                    0,
                  ),
                  padding: EdgeInsets.all((Dimensions.width10 * 1.6)),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [AppColors.primary, AppColors.primaryLight],
                    ),
                    borderRadius: BorderRadius.circular(
                      (Dimensions.radius15 * 0.933333),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Total payout (salary + OT)',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.85),
                          fontSize: (Dimensions.font16 * 0.82),
                        ),
                      ),
                      SizedBox(height: (Dimensions.height10 * 0.3)),
                      Text(
                        Fmt.money(repo.totalLabourPay),
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: (Dimensions.font26 * 0.95),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        '${repo.labour.length} '
                        '${repo.labour.length == 1 ? 'worker' : 'workers'}',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.85),
                          fontSize: (Dimensions.font16 * 0.75),
                        ),
                      ),
                    ],
                  ),
                ),
                ListFilterBar<LabourFilter>(
                  searchHint: 'Search name or number',
                  query: _query,
                  searchController: _search,
                  onSearchChanged: (v) => setState(() => _query = v),
                  options: const [
                    FilterOption(value: LabourFilter.all, label: 'All'),
                    FilterOption(
                      value: LabourFilter.hasOvertime,
                      label: 'Has overtime',
                    ),
                    FilterOption(
                      value: LabourFilter.notPaidThisMonth,
                      label: 'Not paid this month',
                    ),
                  ],
                  selected: _filter,
                  allValue: LabourFilter.all,
                  onSelected: (v) => setState(() => _filter = v),
                  onClear: _clearFilters,
                  shownCount: labour.length,
                  totalCount: repo.labour.length,
                ),
                Expanded(
                  child: labour.isEmpty
                      ? RefreshIndicator(
                          onRefresh: _refresh,
                          child: ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            children: [
                              NoMatchesState(
                                message: LabourFilters.noMatchesMessage(
                                  _query,
                                  _filter,
                                ),
                                onClear: _clearFilters,
                              ),
                            ],
                          ),
                        )
                      : RefreshIndicator(
                          onRefresh: _refresh,
                          child: ListView.separated(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: EdgeInsets.fromLTRB(
                              (Dimensions.width10 * 1.6),
                              (Dimensions.height10 * 0.4),
                              (Dimensions.width10 * 1.6),
                              (Dimensions.height10 * 9.6),
                            ),
                            itemCount: labour.length,
                            separatorBuilder: (_, _) =>
                                SizedBox(height: Dimensions.height10),
                            itemBuilder: (context, i) =>
                                _LabourTile(labour: labour[i]),
                          ),
                        ),
                ),
              ],
            ),
    );
  }
}

String _subtitle(Labour labour) {
  final parts = [
    if (labour.phone.isNotEmpty) labour.phone,
    if (labour.overtime > 0) 'OT ${Fmt.money(labour.overtime)}',
  ];
  return parts.isEmpty ? 'No contact' : parts.join(' · ');
}

class _LabourTile extends StatelessWidget {
  const _LabourTile({required this.labour});

  final Labour labour;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return InkWell(
      borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.933333)),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => LabourDetailPage(labourId: labour.id),
        ),
      ),
      child: SectionCard(
        padding: EdgeInsets.symmetric(
          horizontal: (Dimensions.width10 * 1.4),
          vertical: (Dimensions.height10 * 1.2),
        ),
        child: Row(
          children: [
            InitialsAvatar(name: labour.name),
            SizedBox(width: (Dimensions.width10 * 1.2)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    labour.name,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: colors.textPrimary,
                    ),
                  ),
                  SizedBox(height: (Dimensions.height10 * 0.2)),
                  Text(
                    _subtitle(labour),
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: (Dimensions.font16 * 0.78125),
                    ),
                  ),
                ],
              ),
            ),
            Text(
              Fmt.money(labour.totalPay),
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: colors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
