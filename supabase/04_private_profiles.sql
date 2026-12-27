-- =====================================================================
--  SitCheck - keep user profiles private
-- =====================================================================
--  Before: anyone, even without logging in, could read every row of
--          public.profiles, including email and phone number.
--  After:  a signed-in user can read only their OWN profile. Everybody
--          can still see the display name of people who wrote a review.
--
--  HOW TO RUN: Supabase Dashboard -> SQL Editor -> paste all -> Run.
--  No rows are changed or deleted. It is one transaction: if a check at
--  the end fails, nothing is applied. Safe to run more than once.
-- =====================================================================
begin;

alter table public.profiles enable row level security;

-- ---------- 1. Remove every existing read rule ------------------------
-- Rules are OR-ed together, and older scripts created the "everyone" rule
-- under several names, so missing one would leave the table open.
do $$
declare p record;
begin
  for p in
    select policyname from pg_policies
    where schemaname = 'public' and tablename = 'profiles' and cmd = 'SELECT'
  loop
    execute format('drop policy %I on public.profiles', p.policyname);
  end loop;
end $$;

-- ---------- 2. Read your own profile only -----------------------------
create policy "profiles_read_own"
  on public.profiles for select to authenticated
  using (auth.uid() = id);

-- ---------- 3. Names shown next to reviews ----------------------------
-- Runs with the owner's rights on purpose, to get past the rule above, so
-- never add email or phone here. Sign-up stores the email as the name when
-- no name is given, hence the '@' check: those people show as Anonymous.
create or replace view public.review_authors
with (security_invoker = off) as
select p.id, p.name
from public.profiles p
where p.name not like '%@%'
  and exists (select 1 from public.reviews r where r.user_id = p.id);

-- Supabase grants write access on new views by default; allow reading only.
revoke all on public.review_authors from public, anon, authenticated;
grant select on public.review_authors to anon, authenticated;

-- ---------- 4. Checks: any failure undoes everything ------------------
do $$
declare n int;
begin
  if exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'profiles'
      and cmd in ('SELECT', 'ALL') and policyname <> 'profiles_read_own'
  ) then
    raise exception 'Another rule still allows reading profiles. Nothing was changed.';
  end if;

  set local role anon;
  select count(*) into n from public.profiles;
  reset role;
  if n > 0 then
    raise exception 'Profiles are still readable without login. Nothing was changed.';
  end if;
end $$;

commit;

-- Make the new view visible to the app straight away.
notify pgrst, 'reload schema';

-- Expected result: one row, profiles_read_own.
select policyname, cmd, roles from pg_policies
where schemaname = 'public' and tablename = 'profiles' and cmd in ('SELECT', 'ALL');
