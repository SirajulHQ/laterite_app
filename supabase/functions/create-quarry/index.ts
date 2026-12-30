// POST create-quarry
//
// Request   { name, address?, phone?, ownerName?, gstin?, challanPrefix?,
//             firstSuperuser?: { name, phone, password } }
// Response  { data: { quarry: {...}, firstUser: {...} | null } }
//
// Creates the quarry and initialises its challan counter. Optionally creates
// the first superuser in the same step, so a new quarry is usable immediately
// instead of needing a second trip.
//
// No products are seeded. Each quarry enters its own product list: the app has
// no built-in catalogue, and QuarryRepository.init() purges demo data and never
// re-seeds, so shipping a default catalogue would put rows in front of the
// owner that the offline app never had.

import { ApiError, badRequest, serve } from '../_shared/http.ts';
import { requireAdmin } from '../_shared/admin.ts';
import {
  optionalGstin,
  optionalString,
  requireChallanPrefix,
  requirePassword,
  requirePhone,
  requireString,
} from '../_shared/validate.ts';
import { createQuarryUser } from '../_shared/users.ts';

serve(async (body, req) => {
  const { admin } = await requireAdmin(req);

  const name = requireString(body, 'name', {
    label: 'Quarry name',
    max: 120,
  });
  const address = optionalString(body, 'address', 300);
  const phone = optionalString(body, 'phone', 20);
  const ownerName = optionalString(body, 'ownerName', 120);
  const gstin = optionalGstin(body);
  const challanPrefix = requireChallanPrefix(body);

  // Validate the optional owner before touching the database, so a typo in the
  // password does not leave a quarry behind.
  let firstSuperuser: { name: string; phone: string; password: string } | null =
    null;
  const rawFirst = body.firstSuperuser;
  if (rawFirst !== undefined && rawFirst !== null) {
    if (typeof rawFirst !== 'object' || Array.isArray(rawFirst)) {
      throw badRequest('firstSuperuser must be an object');
    }
    const o = rawFirst as Record<string, unknown>;
    firstSuperuser = {
      name: requireString(o, 'name', { label: 'Owner name', max: 120 }),
      phone: requirePhone(o),
      password: requirePassword(o),
    };
  }

  const { data: quarry, error } = await admin
    .from('quarries')
    .insert({
      name,
      address,
      phone,
      owner_name: ownerName,
      gstin,
      challan_prefix: challanPrefix,
    })
    .select('id, name, address, phone, gstin, challan_prefix, is_active, created_at, owner_name')
    .single();

  if (error || !quarry) {
    console.error('quarry insert failed', error?.message);
    throw new ApiError('server_error', 'Could not create the quarry');
  }

  // Start the counter so the quarry's first load does not race on an INSERT.
  // Calling the SQL function rather than computing the year here keeps one
  // definition of "the current year in IST".
  const { error: counterError } = await admin.rpc('ensure_quarry_counter', {
    p_quarry_id: quarry.id,
  });
  if (counterError) {
    await admin.from('quarries').delete().eq('id', quarry.id);
    console.error('counter init failed', counterError.message);
    throw new ApiError('server_error', 'Could not set up the quarry');
  }

  let firstUser = null;
  if (firstSuperuser) {
    try {
      firstUser = await createQuarryUser(admin, {
        ...firstSuperuser,
        quarryId: quarry.id,
        role: 'superuser',
      });
    } catch (err) {
      // All or nothing. A quarry nobody can sign in to is worse than no
      // quarry: it shows up in the admin list looking finished. Removing it is
      // a hard delete, which is fine here — it was created seconds ago in this
      // same request and holds no operational data. quarry_counters cascades.
      await admin.from('quarries').delete().eq('id', quarry.id);
      throw err;
    }
  }

  return { quarry, firstUser };
});
