// POST list-users
//
// Request   { quarryId }
// Response  { data: { quarry: { id, name, isActive },
//                     users: [{ id, name, phone, role, isActive, createdAt }] } }
//
// Per quarry, as the quarry detail screen needs it. Admin profiles are not in
// any quarry, so they never appear here.

import { ApiError, notFound, serve } from '../_shared/http.ts';
import { requireAdmin } from '../_shared/admin.ts';
import { requireUuid } from '../_shared/validate.ts';

serve(async (body, req) => {
  const { admin } = await requireAdmin(req);

  const quarryId = requireUuid(body, 'quarryId', 'Quarry');

  const { data: quarry, error: quarryError } = await admin
    .from('quarries')
    .select('id, name, is_active')
    .eq('id', quarryId)
    .maybeSingle();

  if (quarryError) {
    console.error('list-users quarry lookup failed', quarryError.message);
    throw new ApiError('server_error', 'Could not load the quarry');
  }
  if (!quarry) {
    throw notFound('That quarry no longer exists');
  }

  const { data, error } = await admin
    .from('profiles')
    .select('id, name, phone, role, is_active, created_at')
    .eq('quarry_id', quarryId)
    .order('name', { ascending: true });

  if (error) {
    console.error('list-users failed', error.message);
    throw new ApiError('server_error', 'Could not load users');
  }

  return {
    quarry: { id: quarry.id, name: quarry.name, isActive: quarry.is_active },
    users: (data ?? []).map((u) => ({
      id: u.id,
      name: u.name,
      phone: u.phone,
      role: u.role,
      isActive: u.is_active,
      createdAt: u.created_at,
    })),
  };
});
