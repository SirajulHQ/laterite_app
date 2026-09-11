import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/widgets/app_widgets.dart';
import '../models/truck.dart';
import '../../loading/controllers/repository_provider.dart';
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
    final q = _query.trim().toLowerCase();
    final trucks = repo.trucks.where((t) {
      if (q.isEmpty) return true;
      return t.number.toLowerCase().contains(q) ||
          t.driverName.toLowerCase().contains(q);
    }).toList()..sort((a, b) => a.number.compareTo(b.number));

    return Scaffold(
      appBar: AppBar(title: const Text('Trucks & Drivers')),
      floatingActionButton: FloatingActionButton.extended(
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
              Dimensions.w(16),
              Dimensions.h(8),
              Dimensions.w(16),
              Dimensions.h(8),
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
                ? EmptyState(
                    icon: Icons.local_shipping_outlined,
                    title: 'No trucks yet',
                    message: 'Save trucks once to reuse them on every load.',
                    action: ElevatedButton.icon(
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const TruckFormPage(),
                        ),
                      ),
                      icon: const Icon(Icons.add),
                      label: const Text('Add Truck'),
                    ),
                  )
                : ListView.separated(
                    padding: EdgeInsets.fromLTRB(
                      Dimensions.w(16),
                      Dimensions.h(4),
                      Dimensions.w(16),
                      Dimensions.h(96),
                    ),
                    itemCount: trucks.length,
                    separatorBuilder: (_, _) =>
                        SizedBox(height: Dimensions.h(10)),
                    itemBuilder: (context, i) => _TruckTile(
                      truck: trucks[i],
                      loadCount: repo.loadsForTruck(trucks[i].id).length,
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
      borderRadius: BorderRadius.circular(Dimensions.r(14)),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => TruckDetailPage(truckId: truck.id)),
      ),
      child: SectionCard(
        padding: EdgeInsets.symmetric(
          horizontal: Dimensions.w(14),
          vertical: Dimensions.h(12),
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
              child: const Icon(Icons.local_shipping, color: AppColors.primary),
            ),
            SizedBox(width: Dimensions.w(12)),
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
                  SizedBox(height: Dimensions.h(2)),
                  Text(
                    truck.driverName.isNotEmpty
                        ? truck.driverName
                        : 'No driver assigned',
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: Dimensions.sp(12.5),
                    ),
                  ),
                ],
              ),
            ),
            Text(
              '$loadCount loads',
              style: TextStyle(
                color: colors.textTertiary,
                fontSize: Dimensions.sp(12.5),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
