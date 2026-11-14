import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_provider.dart';
import '../model/labour.dart';
import 'labour_detail_page.dart';
import 'labour_form_page.dart';

/// Labour / workers list with a pay total and search, grouped under "More".
class LabourPage extends StatefulWidget {
  const LabourPage({super.key});

  @override
  State<LabourPage> createState() => _LabourPageState();
}

class _LabourPageState extends State<LabourPage> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;
    final q = _query.trim().toLowerCase();
    final labour = repo.labour.where((l) {
      if (q.isEmpty) return true;
      return l.name.toLowerCase().contains(q) ||
          l.phone.toLowerCase().contains(q);
    }).toList();
    final colors = context.colors;

    return Scaffold(
      appBar: AppBar(title: const Text('Labour')),
      // Only show the bottom-right FAB once there are labours to add more to;
      // when the list is empty the centered EmptyState button is the single
      // call to action.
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
              onRefresh: () async {
                try {
                  await RepositoryScope.read(context).refresh();
                } catch (error) {
                  if (context.mounted) {
                    ToastificationHelper.showError(
                      context,
                      friendlyErrorMessage(error),
                    );
                  }
                }
              },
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
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    (Dimensions.width10 * 1.6),
                    (Dimensions.height10 * 1.0),
                    (Dimensions.width10 * 1.6),
                    (Dimensions.height10 * 0.4),
                  ),
                  child: TextField(
                    decoration: const InputDecoration(
                      hintText: 'Search name or number',
                      prefixIcon: Icon(Icons.search),
                    ),
                    onChanged: (v) => setState(() => _query = v),
                  ),
                ),
                Expanded(
                  child: labour.isEmpty
                      ? Center(
                          child: Text(
                            'No matches',
                            style: TextStyle(color: colors.textSecondary),
                          ),
                        )
                      : RefreshIndicator(
                          onRefresh: () async {
                            try {
                              await RepositoryScope.read(context).refresh();
                            } catch (error) {
                              if (context.mounted) {
                                ToastificationHelper.showError(
                                  context,
                                  friendlyErrorMessage(error),
                                );
                              }
                            }
                          },
                          child: ListView.separated(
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
