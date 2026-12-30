// POST list-quarries
//
// Request   {}  (optionally { includeInactive: false })
// Response  { data: { quarries: [{ id, name, ..., userCount, activeUserCount,
//                                 superuserCount, todayLogCount, todaySales }] } }
//
// Backs the admin home screen. Reads v_admin_quarry_overview, which is granted
// to service_role only.

import { ApiError, serve } from '../_shared/http.ts';
import { requireAdmin } from '../_shared/admin.ts';

serve(async (body, req) => {
  const { admin } = await requireAdmin(req);

  const includeInactive = body.includeInactive !== false; // default: show all

  let query = admin
    .from('v_admin_quarry_overview')
    .select(
      'id, name, address, phone, gstin, challan_prefix, is_active, created_at, user_count, active_user_count, superuser_count, today_log_count, today_sales, owner_name, month_sales, month_load_count, month_expenses, month_expense_categories',
    )
    .order('name', { ascending: true });

  if (!includeInactive) {
    query = query.eq('is_active', true);
  }

  const { data, error } = await query;

  if (error) {
    console.error('list-quarries failed', error.message);
    throw new ApiError('server_error', 'Could not load quarries');
  }

  return {
    quarries: (data ?? []).map((q) => ({
      id: q.id,
      name: q.name,
      address: q.address,
      phone: q.phone,
      gstin: q.gstin,
      challanPrefix: q.challan_prefix,
      isActive: q.is_active,
      createdAt: q.created_at,
      userCount: Number(q.user_count ?? 0),
      activeUserCount: Number(q.active_user_count ?? 0),
      superuserCount: Number(q.superuser_count ?? 0),
      todayLogCount: Number(q.today_log_count ?? 0),
      todaySales: Number(q.today_sales ?? 0),
      ownerName: q.owner_name ?? '',
      monthSales: Number(q.month_sales ?? 0),
      monthLoadCount: Number(q.month_load_count ?? 0),
      monthExpenses: Number(q.month_expenses ?? 0),
      monthExpenseCategories: q.month_expense_categories ?? [],
    })),
  };
});
