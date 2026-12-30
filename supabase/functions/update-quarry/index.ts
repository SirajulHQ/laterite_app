// POST update-quarry
//
// Request   { quarryId, name?, address?, phone?, ownerName?, gstin?, challanPrefix? }
// Response  { data: { quarry: {...} } }
//
// is_active is not settable here — that is set-quarry-active, because turning a
// quarry off has to take its users' sessions down with it and should not be a
// side effect of an edit form.

import { ApiError, badRequest, notFound, serve } from '../_shared/http.ts';
import { requireAdmin } from '../_shared/admin.ts';
import {
  optionalGstin,
  optionalString,
  requireChallanPrefix,
  requireString,
  requireUuid,
} from '../_shared/validate.ts';

serve(async (body, req) => {
  const { admin } = await requireAdmin(req);

  const quarryId = requireUuid(body, 'quarryId', 'Quarry');

  const patch: Record<string, string> = {};
  if (body.name !== undefined) {
    patch.name = requireString(body, 'name', { label: 'Quarry name', max: 120 });
  }
  if (body.address !== undefined) {
    patch.address = optionalString(body, 'address', 300);
  }
  if (body.phone !== undefined) {
    patch.phone = optionalString(body, 'phone', 20);
  }
  if (body.ownerName !== undefined) {
    patch.owner_name = optionalString(body, 'ownerName', 120);
  }
  if (body.gstin !== undefined) {
    patch.gstin = optionalGstin(body);
  }
  if (body.challanPrefix !== undefined) {
    // Allowed mid-year. The sequence carries on, so numbering reads
    // LQ-2026-0041 then NEW-2026-0042: visibly mixed, but still unique and
    // still never reused.
    patch.challan_prefix = requireChallanPrefix(body);
  }

  if (Object.keys(patch).length === 0) {
    throw badRequest('Nothing to update');
  }

  const { data: quarry, error } = await admin
    .from('quarries')
    .update(patch)
    .eq('id', quarryId)
    .select('id, name, address, phone, gstin, challan_prefix, is_active, created_at, owner_name')
    .maybeSingle();

  if (error) {
    console.error('quarry update failed', error.message);
    throw new ApiError('server_error', 'Could not update the quarry');
  }
  if (!quarry) {
    throw notFound('That quarry no longer exists');
  }

  return { quarry };
});
