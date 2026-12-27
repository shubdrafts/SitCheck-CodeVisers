-- =====================================================================
--  SitCheck - stop outsiders changing bookings
-- =====================================================================
--  public_bookings is the list of booked tables that everyone may see. It
--  runs with the owner's rights, and Supabase grants write access on new
--  views by default, so anyone - even without logging in - could change or
--  delete real bookings through it. The app only ever reads it.
--
--  HOW TO RUN: Supabase Dashboard -> SQL Editor -> paste all -> Run.
--  No rows are changed or deleted. Safe to run more than once.
-- =====================================================================
revoke all on public.public_bookings from public, anon, authenticated;
grant select on public.public_bookings to anon, authenticated;

-- Expected result: can_read = true, can_change = false, can_delete = false.
select has_table_privilege('anon', 'public.public_bookings', 'SELECT') as can_read,
       has_table_privilege('anon', 'public.public_bookings', 'UPDATE') as can_change,
       has_table_privilege('anon', 'public.public_bookings', 'DELETE') as can_delete;
