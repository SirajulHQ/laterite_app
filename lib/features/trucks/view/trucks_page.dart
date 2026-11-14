import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../model/truck.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_provider.dart';
import 'truck_detail_page.dart';
import 'truck_form_page.dart';

/// Reusable truck & driver records.
class TrucksPage extends StatefulWidget {
  const TrucksPage({super.key});

  @override
  State<TrucksPage> createState() => _TrucksPageState();
}

class _TrucksPageState extends State<TrucksPage> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;
    final q = _query.trim().toLowerCase();
    final trucks = repo.trucks.where((t) {
      if (q.isEmpty) return true;
      return t.number.toLowerCase().contains(q) ||
          t.driverName.toLowerCase().contains(q);
    }).toList()..sort((a, b) => a.number.compareTo(b.number));

    return Scaffold(
      appBar: AppBar(title: const Text('Trucks & Drivers')),
      // Hide the bottom-right FAB only when there are no trucks at all, so the
      // centered EmptyState button is the single call to action. Gated on the
      // unfiltered list so a no-match search still shows the FAB.
      floatingActionButton: (!canWrite || repo.trucks.isEmpty)
          ? null
          : FloatingActionButton.extended(
              heroTag: 'fab_add_truck',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const TruckFormPage()),
              ),
              icon: const Icon(Icons.add),
              label: const Text('Truck'),
            ),
      body: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              (Dimensions.width10 * 1.6),
              (Dimensions.height10 * 0.8),
              (Dimensions.width10 * 1.6),
              (Dimensions.height10 * 0.8),
            ),
            child: TextField(
              decoration: const InputDecoration(
                hintText: 'Search truck number or driver',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          Expanded(
            child: trucks.isEmpty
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
                          icon: Icons.local_shipping_outlined,
                          title: 'No trucks yet',
                          message: canWrite
                              ? 'Save trucks once to reuse them on every load.'
                              : null,
                          action: canWrite
                              ? ElevatedButton.icon(
                                  onPressed: () => Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => const TruckFormPage(),
                                    ),
                                  ),
                                  icon: const Icon(Icons.add),
                                  label: const Text('Add Truck'),
                                )
                              : null,
                        ),
                      ],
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
                      itemCount: trucks.length,
                      separatorBuilder: (_, _) =>
                          SizedBox(height: Dimensions.height10),
                      itemBuilder: (context, i) => _TruckTile(
                        truck: trucks[i],
                        loadCount: repo.loadsForTruck(trucks[i].id).length,
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _TruckTile extends StatelessWidget {
  const _TruckTile({required this.truck, required this.loadCount});

  final Truck truck;
  final int loadCount;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return InkWell(
      borderRadius: BorderRadius.circular((Dimensions.radius15 * 0.933333)),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => TruckDetailPage(truckId: truck.id)),
      ),
      child: SectionCard(
        padding: EdgeInsets.symmetric(
          horizontal: (Dimensions.width10 * 1.4),
          vertical: (Dimensions.height10 * 1.2),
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
              child: const Icon(Icons.local_shipping, color: AppColors.primary),
            ),
            SizedBox(width: (Dimensions.width10 * 1.2)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    truck.number,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: colors.textPrimary,
                    ),
                  ),
                  SizedBox(height: (Dimensions.height10 * 0.2)),
                  Text(
                    truck.driverName.isNotEmpty
                        ? truck.driverName
                        : 'No driver assigned',
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: (Dimensions.font16 * 0.78125),
                    ),
                  ),
                ],
              ),
            ),
            Text(
              '$loadCount loads',
              style: TextStyle(
                color: colors.textTertiary,
                fontSize: (Dimensions.font16 * 0.78125),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
