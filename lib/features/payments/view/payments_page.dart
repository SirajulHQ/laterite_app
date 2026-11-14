import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/delete_confirmation.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/repository_provider.dart';
import '../../customers/view/customer_detail_page.dart';
import 'payment_form_page.dart';

/// All payments received, newest first, with a running total.
class PaymentsPage extends StatelessWidget {
  const PaymentsPage({super.key});

  /// Lets the user pick a customer, then opens the payment form for them.
  /// A payment always belongs to a customer, so we choose one first.
  Future<void> _addPayment(BuildContext context) async {
    final repo = RepositoryScope.of(context);
    final customers = repo.customers.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    if (customers.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Add a customer first')));
      return;
    }

    final customerId = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (sheetCtx) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.6,
          maxChildSize: 0.9,
          builder: (_, scrollController) {
            return Column(
              children: [
                SizedBox(height: Dimensions.height10),
                Padding(
                  padding: EdgeInsets.all((Dimensions.width10 * 1.6)),
                  child: Text(
                    'Payment from which customer?',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: (Dimensions.font16 * 0.9375),
                      color: sheetCtx.colors.textPrimary,
                    ),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    controller: scrollController,
                    itemCount: customers.length,
                    itemBuilder: (_, i) {
                      final c = customers[i];
                      final outstanding = repo.outstandingBalance(c.id);
                      return ListTile(
                        leading: InitialsAvatar(name: c.name),
                        title: Text(c.name),
                        subtitle: Text(
                          'Outstanding: ${Fmt.money(outstanding)}',
                        ),
                        onTap: () => Navigator.pop(sheetCtx, c.id),
                      );
                    },
                  ),
                ),
              ],
            );
          },
        );
      },
    );

    if (customerId != null && context.mounted) {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => PaymentFormPage(customerId: customerId),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final canWrite = Permissions.of(context).canWrite;
    final payments = repo.payments.toList()
      ..sort((a, b) => b.paidAt.compareTo(a.paidAt));
    final total = payments.fold(0.0, (sum, p) => sum + p.amount);
    final colors = context.colors;

    return Scaffold(
      appBar: AppBar(title: const Text('Payments')),
      floatingActionButton: canWrite
          ? FloatingActionButton.extended(
              heroTag: 'fab_add_payment',
              onPressed: () => _addPayment(context),
              icon: const Icon(Icons.add),
              label: const Text('Payment'),
            )
          : null,
      body: payments.isEmpty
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
                  const EmptyState(
                    icon: Icons.payments_outlined,
                    title: 'No payments yet',
                    message: 'Payments collected on loads appear here.',
                  ),
                ],
              ),
            )
          : Column(
              children: [
                Padding(
                  padding: EdgeInsets.all((Dimensions.width10 * 1.6)),
                  child: SectionCard(
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Total collected',
                                style: TextStyle(
                                  color: colors.textSecondary,
                                  fontSize: (Dimensions.font16 * 0.8125),
                                ),
                              ),
                              Text(
                                Fmt.money(total),
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: (Dimensions.font16 * 1.375),
                                  color: AppColors.ok,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          '${payments.length} payments',
                          style: TextStyle(
                            color: colors.textTertiary,
                            fontSize: (Dimensions.font16 * 0.78125),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: RefreshIndicator(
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
                        0,
                        (Dimensions.width10 * 1.6),
                        (Dimensions.height10 * 2.4),
                      ),
                      itemCount: payments.length,
                      separatorBuilder: (_, _) =>
                          SizedBox(height: Dimensions.height10),
                      itemBuilder: (context, i) {
                        final p = payments[i];
                        final customer = repo.customerById(p.customerId);

                        final tile = InkWell(
                          borderRadius: BorderRadius.circular(
                            (Dimensions.radius15 * 0.933333),
                          ),
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) =>
                                  CustomerDetailPage(customerId: p.customerId),
                            ),
                          ),
                          child: SectionCard(
                            padding: EdgeInsets.symmetric(
                              horizontal: (Dimensions.width10 * 1.4),
                              vertical: (Dimensions.height10 * 1.2),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: (Dimensions.radius15 * 2.666667),
                                  height: (Dimensions.radius15 * 2.666667),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: AppColors.ok.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(
                                      (Dimensions.radius15 * 0.666667),
                                    ),
                                  ),
                                  child: Icon(
                                    Icons.south_west,
                                    color: AppColors.ok,
                                    size: Dimensions.radius20,
                                  ),
                                ),
                                SizedBox(width: (Dimensions.width10 * 1.2)),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        customer?.name ?? 'Customer',
                                        style: TextStyle(
                                          fontWeight: FontWeight.w600,
                                          color: colors.textPrimary,
                                        ),
                                      ),
                                      Text(
                                        '${p.method.label} · ${Fmt.date(p.paidAt)}',
                                        style: TextStyle(
                                          color: colors.textTertiary,
                                          fontSize: (Dimensions.font16 * 0.75),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Text(
                                  Fmt.money(p.amount),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.ok,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );

                        // A read-only session gets the plain tile with no
                        // Dismissible wrapper at all — not a Dismissible whose
                        // onDismissed/confirmDismiss is guarded, which would
                        // still let the swipe gesture play out before refusing
                        // it. Removing the widget from the tree is the only
                        // way to also remove the gesture itself.
                        if (!canWrite) return tile;

                        return Dismissible(
                          key: ValueKey(p.id),
                          direction: DismissDirection.endToStart,
                          confirmDismiss: (_) => confirmDialog(
                            context,
                            title: 'Delete payment?',
                            message:
                                'Delete the ${Fmt.money(p.amount)} payment from '
                                '${customer?.name ?? 'this customer'}? Their '
                                'outstanding balance will increase accordingly. '
                                '$recentlyDeletedNote',
                          ),
                          onDismissed: (_) async {
                            // Dismissible has already animated the row away by
                            // the time this runs. If the delete is refused
                            // (server rejects it, or a network drop), nothing
                            // removed the row from `repo.payments` — the next
                            // rebuild brings it back rather than silently
                            // losing data — but the owner still needs to be
                            // told why the swipe didn't actually do anything.
                            try {
                              await RepositoryScope.read(
                                context,
                              ).deletePayment(p.id);
                            } catch (error) {
                              if (context.mounted) {
                                ToastificationHelper.showError(
                                  context,
                                  friendlyErrorMessage(error),
                                );
                              }
                            }
                          },
                          background: Container(
                            alignment: Alignment.centerRight,
                            padding: EdgeInsets.only(
                              right: (Dimensions.width10 * 2),
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.warn.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(
                                (Dimensions.radius15 * 0.933333),
                              ),
                            ),
                            child: const Icon(
                              Icons.delete_outline,
                              color: AppColors.warn,
                            ),
                          ),
                          child: tile,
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
