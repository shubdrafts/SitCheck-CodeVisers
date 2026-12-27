-- =====================================================================
--  SITCHECK - COMPLETE SUPABASE SETUP  (run this FIRST, in full)
-- =====================================================================
--  Target: a BRAND NEW, EMPTY Supabase project.
--  Where:  Supabase Dashboard -> SQL Editor -> New query -> paste -> Run.
--
--  This one script replaces every loose *.sql file in the old repo root
--  (MASTER_SETUP.sql, fix_*.sql, create_*.sql, consolidated_*.sql).
--  Those older scripts contradicted each other - notably restaurants.id
--  was TEXT in one and UUID in another. This file is the single source
--  of truth. It is idempotent: safe to re-run.
--
--  Column names below intentionally match what the Flutter code sends
--  EXACTLY - including the quoted camelCase "phoneNumber"/"profilePhoto"
--  in profiles, which Profile.toJson() emits. Do not "tidy" those to
--  snake_case without also changing profile.dart.
-- =====================================================================


-- =====================================================================
--  0. LEGACY RECONCILIATION  (safe on a brand-new project - does nothing)
-- =====================================================================
--  Everything below exists because "create table if not exists" and
--  "create policy" are NOT actually idempotent against a project where
--  the OLD loose scripts (MASTER_SETUP.sql, table_occupancy_setup.sql,
--  create_*.sql, fix_*.sql) were run first:
--
--   * "create table if not exists" sees the old table and SKIPS it, so
--     columns added in section 1 below never appear. The old
--     table_occupancy_setup.sql, for example, has NO restaurant_id
--     column at all - which is why 02_seed_demo_restaurant.sql then
--     fails with:
--        column "restaurant_id" of relation "table_occupancy" does not exist
--
--   * section 4 drops policies BY NAME, and every old script used
--     different names. So the old permissive policies survive - including
--     "Enable anon insert on table_occupancy" ... with check (true),
--     which reopens the exact hole this setup is built to close.
--
--  This section reconciles both. It is safe to re-run.
-- =====================================================================

-- ---------- 0a. Refuse to continue on a fundamentally wrong schema ----
-- create_restaurants_table.sql used "id text" and jsonb array columns.
-- That cannot be reconciled with an ALTER; it needs a clean project.
do $legacy_guard$
declare
  v_id_type   text;
  v_spec_type text;
begin
  select data_type into v_id_type
  from information_schema.columns
  where table_schema = 'public' and table_name = 'restaurants' and column_name = 'id';

  select data_type into v_spec_type
  from information_schema.columns
  where table_schema = 'public' and table_name = 'restaurants' and column_name = 'specialties';

  if v_id_type is not null and v_id_type <> 'uuid' then
    raise exception
      'public.restaurants.id is % but this setup needs uuid. That table came from the old create_restaurants_table.sql. Either start a fresh Supabase project, or drop the old tables first: drop table if exists public.reviews, public.bookings, public.restaurants cascade;',
      v_id_type;
  end if;

  if v_spec_type = 'jsonb' then
    raise exception
      'public.restaurants.specialties is jsonb but this setup needs text[]. Same cause as above - see the message in 0a.';
  end if;
end $legacy_guard$;

-- ---------- 0b. Wipe every existing policy on our five tables ---------
-- Section 4 recreates the full correct set immediately after.
do $legacy_policies$
declare
  r record;
begin
  for r in
    select policyname, tablename
    from pg_policies
    where schemaname = 'public'
      and tablename in ('profiles','restaurants','bookings','reviews','table_occupancy')
  loop
    execute format('drop policy if exists %I on public.%I', r.policyname, r.tablename);
  end loop;
end $legacy_policies$;

-- ---------- 0c. Drop the old storage.objects policies by name ---------
-- Scoped to the known legacy names on purpose: dropping every policy on
-- storage.objects would also break buckets unrelated to this project.
drop policy if exists "Public can view avatars"                     on storage.objects;
drop policy if exists "Authenticated users can upload avatars"       on storage.objects;
drop policy if exists "Users can update own avatars"                 on storage.objects;
drop policy if exists "Public can view restaurant images"            on storage.objects;
drop policy if exists "Authenticated users can upload restaurant images" on storage.objects;
drop policy if exists "Users can update own restaurant images"       on storage.objects;

-- ---------- 0d. Backfill columns the old scripts never created -------
-- No-ops when the table is about to be created fresh in section 1.
alter table if exists public.table_occupancy
  add column if not exists restaurant_id text;

-- The backfill + NOT NULL live inside a DO block because a bare UPDATE
-- against a table that does not exist yet fails at PARSE time - "alter
-- table if exists" above would not save it on a brand-new project.
do $legacy_cols$
begin
  if to_regclass('public.table_occupancy') is null then
    return;
  end if;

  -- Old single-camera installs had no feed id; they were all the demo feed.
  update public.table_occupancy
     set restaurant_id = 'demo-restaurant-123'
   where restaurant_id is null;

  alter table public.table_occupancy alter column restaurant_id set not null;
end $legacy_cols$;

alter table if exists public.restaurants
  add column if not exists created_at timestamptz default now();

-- Razorpay demo payment columns (added after the first release).
alter table if exists public.bookings
  add column if not exists payment_id     text,
  add column if not exists payment_status text default 'unpaid',
  add column if not exists amount_paise   int;

alter table if exists public.profiles
  add column if not exists bio            text,
  add column if not exists "phoneNumber"  text,
  add column if not exists "profilePhoto" text,
  add column if not exists updated_at     timestamptz default now();

-- ---------- 0e. Drop the superseded helper function -------------------
-- table_occupancy_setup.sql's get_latest_occupancy() has no restaurant_id
-- filter, so it returns another venue's reading once a second camera runs.
-- The backend queries the table directly instead.
drop function if exists public.get_latest_occupancy();


-- =====================================================================
--  1. TABLES
-- =====================================================================

-- ---------- profiles -------------------------------------------------
create table if not exists public.profiles (
  id            uuid primary key references auth.users on delete cascade,
  email         text,
  name          text,
  role          text default 'user' check (role in ('user', 'owner')),
  bio           text,
  "phoneNumber" text,   -- quoted camelCase: matches Profile.toJson()
  "profilePhoto" text,  -- quoted camelCase: matches Profile.toJson()
  updated_at    timestamptz default now()
);

-- ---------- restaurants ----------------------------------------------
create table if not exists public.restaurants (
  id               uuid primary key default gen_random_uuid(),
  owner_id         uuid not null references auth.users on delete cascade,
  name             text not null,
  description      text,
  cuisine          text,
  price_range      text,
  address          text,
  location_lat     double precision,
  location_lng     double precision,
  banner_image     text,
  menu_images      text[]  default '{}',
  specialties      text[]  default '{}',
  tables           jsonb   default '[]'::jsonb,
  occupancy_status text    default 'empty'
                     check (occupancy_status in ('empty', 'partial', 'full')),
  created_at       timestamptz default now(),
  updated_at       timestamptz default now()
);

-- ---------- bookings --------------------------------------------------
-- user_id is nullable on purpose: the app supports guest bookings
-- (BookingService.createBooking takes a nullable userId).
create table if not exists public.bookings (
  id            bigint generated by default as identity primary key,
  user_id       uuid references auth.users on delete cascade,
  restaurant_id uuid references public.restaurants on delete cascade,
  table_id      text not null,
  guest_name    text,
  guest_phone   text,
  guest_count   int check (guest_count is null or guest_count > 0),
  booking_date  text not null,        -- 'yyyy-MM-dd' (app formats it)
  booking_time  text not null,        -- 'HH:mm'
  slot_key      text not null,        -- 'yyyy-MM-dd|HH:mm'
  status        text default 'pending'
                  check (status in ('pending','confirmed','checkedIn',
                                    'checked_in','reserved','occupied',
                                    'cancelled','completed')),
  image_path    text,
  notes         text,
  -- Razorpay demo payment. payment_id is Razorpay's 'pay_XXXX' reference.
  -- amount_paise because Razorpay works in the smallest currency unit -
  -- Rs.200 is 20000. Storing paise avoids float rounding on money.
  payment_id     text,
  payment_status text default 'unpaid'
                   check (payment_status in ('unpaid','pending','paid','failed')),
  amount_paise   int check (amount_paise is null or amount_paise >= 0),
  created_at    timestamptz default now(),
  updated_at    timestamptz default now()
);

-- Stops the same table being double-booked for the same slot.
create unique index if not exists bookings_no_double_booking
  on public.bookings (restaurant_id, table_id, slot_key)
  where status not in ('cancelled', 'completed');

-- ---------- reviews ---------------------------------------------------
-- id has a default, but the Flutter app sends its own Uuid().v4() value;
-- both work because the column is a real uuid.
create table if not exists public.reviews (
  id            uuid primary key default gen_random_uuid(),
  restaurant_id uuid references public.restaurants on delete cascade,
  user_id       uuid references auth.users on delete cascade,
  rating        double precision check (rating >= 0 and rating <= 5),
  comment       text,
  created_at    timestamptz default now()
);

-- One review per user per restaurant.
create unique index if not exists reviews_one_per_user_per_restaurant
  on public.reviews (restaurant_id, user_id);

-- ---------- table_occupancy  (the YOLO / live occupancy feed) ---------
-- restaurant_id is TEXT, not a FK to restaurants. This is deliberate:
-- it identifies a CAMERA FEED / venue, which may not correspond to a
-- restaurants row (the demo feed uses the literal 'demo-restaurant-123').
-- You can also store a real restaurants.id UUID here as text.
create table if not exists public.table_occupancy (
  id            uuid primary key default gen_random_uuid(),
  restaurant_id text not null,
  occupied      int not null check (occupied >= 0),
  vacant        int not null check (vacant   >= 0),
  total         int not null check (total    >= 0),
  "timestamp"   timestamptz default now()
);


-- =====================================================================
--  2. INDEXES
-- =====================================================================
create index if not exists restaurants_owner_id_idx
  on public.restaurants (owner_id);
create index if not exists restaurants_updated_at_idx
  on public.restaurants (updated_at desc);

create index if not exists bookings_restaurant_date_idx
  on public.bookings (restaurant_id, booking_date);
create index if not exists bookings_user_idx
  on public.bookings (user_id);

create index if not exists reviews_restaurant_idx
  on public.reviews (restaurant_id);

-- This composite index is the important one: the backend's hot query is
-- "latest row for one restaurant" = filter restaurant_id + order by
-- timestamp desc limit 1. Without it, that query table-scans and gets
-- slower every second the detector runs.
create index if not exists table_occupancy_restaurant_time_idx
  on public.table_occupancy (restaurant_id, "timestamp" desc);


-- =====================================================================
--  3. AUTO-CREATE A PROFILE ON SIGN-UP
-- =====================================================================
-- Without this trigger, sign-up succeeds but the app can't find a
-- profile row and login appears broken.
-- 'set search_path' is a security hardening step required for any
-- SECURITY DEFINER function.
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, email, name, role)
  values (
    new.id,
    new.email,
    coalesce(new.raw_user_meta_data ->> 'name', new.email),
    case when new.raw_user_meta_data ->> 'role' = 'owner' then 'owner' else 'user' end
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();


-- =====================================================================
--  4. ROW LEVEL SECURITY
-- =====================================================================
alter table public.profiles        enable row level security;
alter table public.restaurants     enable row level security;
alter table public.bookings        enable row level security;
alter table public.reviews         enable row level security;
alter table public.table_occupancy enable row level security;

-- ---------- profiles --------------------------------------------------
-- Private: rows hold email and phone. Names for reviews come from the
-- review_authors view. (04_private_profiles.sql fixes existing databases.)
drop policy if exists "profiles_public_read"  on public.profiles;
drop policy if exists "profiles_read_own"     on public.profiles;
create policy "profiles_read_own"
  on public.profiles for select to authenticated
  using (auth.uid() = id);

drop policy if exists "profiles_insert_own"   on public.profiles;
create policy "profiles_insert_own"
  on public.profiles for insert to authenticated
  with check (auth.uid() = id);

drop policy if exists "profiles_update_own"   on public.profiles;
create policy "profiles_update_own"
  on public.profiles for update to authenticated
  using       (auth.uid() = id)
  with check  (auth.uid() = id);   -- WITH CHECK stops you re-pointing the row at someone else

-- ---------- restaurants -----------------------------------------------
drop policy if exists "restaurants_public_read" on public.restaurants;
create policy "restaurants_public_read"
  on public.restaurants for select
  using (true);

-- NOTE: the old repo used `with check (auth.role() = 'authenticated')`
-- here, which let ANY signed-in user create a restaurant owned by
-- somebody else. Ownership is enforced properly now.
drop policy if exists "restaurants_insert_own" on public.restaurants;
create policy "restaurants_insert_own"
  on public.restaurants for insert to authenticated
  with check (auth.uid() = owner_id);

drop policy if exists "restaurants_update_own" on public.restaurants;
create policy "restaurants_update_own"
  on public.restaurants for update to authenticated
  using       (auth.uid() = owner_id)
  with check  (auth.uid() = owner_id);

drop policy if exists "restaurants_delete_own" on public.restaurants;
create policy "restaurants_delete_own"
  on public.restaurants for delete to authenticated
  using (auth.uid() = owner_id);

-- ---------- bookings ---------------------------------------------------
drop policy if exists "bookings_insert" on public.bookings;
create policy "bookings_insert"
  on public.bookings for insert
  with check (
    -- a signed-in diner may only book as themselves ...
    (auth.uid() is not null and auth.uid() = user_id)
    -- ... and guest bookings (no account) are allowed with a null user_id.
    -- To DISABLE guest booking entirely, delete the line below.
    or user_id is null
  );

drop policy if exists "bookings_select_own" on public.bookings;
create policy "bookings_select_own"
  on public.bookings for select to authenticated
  using (auth.uid() = user_id);

drop policy if exists "bookings_update_own" on public.bookings;
create policy "bookings_update_own"
  on public.bookings for update to authenticated
  using      (auth.uid() = user_id)
  with check (auth.uid() = user_id);

drop policy if exists "bookings_select_owner" on public.bookings;
create policy "bookings_select_owner"
  on public.bookings for select to authenticated
  using (exists (
    select 1 from public.restaurants r
    where r.id = bookings.restaurant_id and r.owner_id = auth.uid()
  ));

drop policy if exists "bookings_update_owner" on public.bookings;
create policy "bookings_update_owner"
  on public.bookings for update to authenticated
  using (exists (
    select 1 from public.restaurants r
    where r.id = bookings.restaurant_id and r.owner_id = auth.uid()
  ));

-- ---------- reviews ----------------------------------------------------
drop policy if exists "reviews_public_read" on public.reviews;
create policy "reviews_public_read"
  on public.reviews for select
  using (true);

drop policy if exists "reviews_insert_own" on public.reviews;
create policy "reviews_insert_own"
  on public.reviews for insert to authenticated
  with check (auth.uid() = user_id);   -- was 'any authenticated user' = impersonation hole

drop policy if exists "reviews_update_own" on public.reviews;
create policy "reviews_update_own"
  on public.reviews for update to authenticated
  using      (auth.uid() = user_id)
  with check (auth.uid() = user_id);

drop policy if exists "reviews_delete_own" on public.reviews;
create policy "reviews_delete_own"
  on public.reviews for delete to authenticated
  using (auth.uid() = user_id);

-- ---------- table_occupancy --------------------------------------------
-- Anyone may READ live occupancy (that is the whole point of the app).
drop policy if exists "occupancy_public_read" on public.table_occupancy;
create policy "occupancy_public_read"
  on public.table_occupancy for select
  using (true);

-- There is deliberately NO insert policy.
--
-- The old setup used `with check (true)`, meaning anyone holding the
-- public anon key (which ships inside the installed app and can be read
-- out of it) could inject fake occupancy readings for any venue.
--
-- Writes now go through the Spring Boot backend, which authenticates to
-- Supabase with the SERVICE ROLE key. The service role bypasses RLS by
-- design, so it can insert while the public cannot. Keep that key on the
-- server only - never in the Flutter app or the Python detector.


-- =====================================================================
--  4b. REALTIME
-- =====================================================================
--  RestaurantService.getRestaurantsStream() uses Supabase Realtime
--  (.stream(primaryKey: ['id'])). Realtime only broadcasts changes for
--  tables that belong to the supabase_realtime publication, and nothing
--  added restaurants to it - so the app received the initial snapshot and
--  then never heard about another change. Owner edits appeared to "not
--  save" until the screen was manually refreshed.
--
--  RLS still applies to realtime messages, so restaurants_public_read
--  above is what makes these broadcasts visible to clients.
do $realtime$
begin
  if not exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    raise notice 'supabase_realtime publication not found - skipping realtime setup.';
    return;
  end if;

  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'restaurants'
  ) then
    alter publication supabase_realtime add table public.restaurants;
    raise notice 'Added public.restaurants to supabase_realtime.';
  end if;
end $realtime$;


-- =====================================================================
--  5. PUBLIC BOOKINGS VIEW
-- =====================================================================
-- Lets any client see WHICH tables are taken, without exposing guest
-- names or phone numbers. This view intentionally runs with the
-- definer's rights (security_invoker = off, the default) so it can read
-- past the bookings RLS above - that is the point of it. Only non-PII
-- columns are selected, so double-check this list before adding any.
drop view if exists public.public_bookings;
create view public.public_bookings
with (security_invoker = off) as
select
  id,
  restaurant_id,
  table_id as table_label,
  booking_date,
  booking_time,
  status
from public.bookings
where status in ('confirmed', 'checked_in', 'checkedIn', 'reserved', 'occupied');

-- Supabase grants write access on new views by default, and this one runs with
-- the owner's rights: without the revoke, outsiders could edit bookings.
revoke all on public.public_bookings from public, anon, authenticated;
grant select on public.public_bookings to anon, authenticated;


-- ---------- review_authors -------------------------------------------
-- Display names of people who wrote a review. Runs with the owner's rights
-- to get past the profiles RLS, so never add email or phone. Sign-up stores
-- the email as the name when none is given, hence the '@' check.
create or replace view public.review_authors
with (security_invoker = off) as
select p.id, p.name
from public.profiles p
where p.name not like '%@%'
  and exists (select 1 from public.reviews r where r.user_id = p.id);

revoke all on public.review_authors from public, anon, authenticated;
grant select on public.review_authors to anon, authenticated;


-- ---------- restaurant_ratings ---------------------------------------
-- Aggregated review stats, one row per restaurant.
--
-- Why a view: the diner home feed is driven by RestaurantService's
-- Realtime .stream(), and a realtime stream delivers RAW table rows - it
-- cannot carry a joined reviews[] array the way fetchRestaurantById()'s
-- select can. Without this, every card on the list showed 0.0 (0) even
-- when the restaurant had reviews. The controller reads this view once per
-- stream event and merges the numbers in.
--
-- security_invoker = on: reviews_public_read is `using (true)`, so the
-- caller's own permissions are enough - no need for definer rights here.
drop view if exists public.restaurant_ratings;
create view public.restaurant_ratings
with (security_invoker = on) as
select
  restaurant_id,
  round(avg(rating)::numeric, 2)::float8 as avg_rating,
  count(*)::int                          as review_count
from public.reviews
where restaurant_id is not null
group by restaurant_id;

grant select on public.restaurant_ratings to anon, authenticated;




-- =====================================================================
--  6. STORAGE BUCKETS + POLICIES
-- =====================================================================
insert into storage.buckets (id, name, public)
values ('avatars', 'avatars', true)
on conflict (id) do nothing;

insert into storage.buckets (id, name, public)
values ('restaurants', 'restaurants', true)
on conflict (id) do nothing;

-- Old policies checked only bucket_id, which meant any signed-in user
-- could overwrite anyone else's avatar or any restaurant's banner.
-- These are scoped to the uploader's own folder path instead.
-- Paths come from StorageService:
--   avatars     -> profiles/<userId>/<timestamp>.jpg
--   restaurants -> restaurants/<restaurantId>/banner_<timestamp>.jpg

drop policy if exists "avatars_public_read"   on storage.objects;
create policy "avatars_public_read"
  on storage.objects for select
  using (bucket_id = 'avatars');

drop policy if exists "avatars_write_own"     on storage.objects;
create policy "avatars_write_own"
  on storage.objects for insert to authenticated
  with check (
    bucket_id = 'avatars'
    and (storage.foldername(name))[1] = 'profiles'
    and (storage.foldername(name))[2] = auth.uid()::text
  );

drop policy if exists "avatars_update_own"    on storage.objects;
create policy "avatars_update_own"
  on storage.objects for update to authenticated
  using (
    bucket_id = 'avatars'
    and (storage.foldername(name))[1] = 'profiles'
    and (storage.foldername(name))[2] = auth.uid()::text
  );

drop policy if exists "avatars_delete_own"    on storage.objects;
create policy "avatars_delete_own"
  on storage.objects for delete to authenticated
  using (
    bucket_id = 'avatars'
    and (storage.foldername(name))[1] = 'profiles'
    and (storage.foldername(name))[2] = auth.uid()::text
  );

drop policy if exists "restaurant_media_public_read" on storage.objects;
create policy "restaurant_media_public_read"
  on storage.objects for select
  using (bucket_id = 'restaurants');

drop policy if exists "restaurant_media_write_own"   on storage.objects;
create policy "restaurant_media_write_own"
  on storage.objects for insert to authenticated
  with check (
    bucket_id = 'restaurants'
    and (storage.foldername(name))[1] = 'restaurants'
    and exists (
      select 1 from public.restaurants r
      where r.id::text = (storage.foldername(name))[2]
        and r.owner_id = auth.uid()
    )
  );

drop policy if exists "restaurant_media_update_own"  on storage.objects;
create policy "restaurant_media_update_own"
  on storage.objects for update to authenticated
  using (
    bucket_id = 'restaurants'
    and (storage.foldername(name))[1] = 'restaurants'
    and exists (
      select 1 from public.restaurants r
      where r.id::text = (storage.foldername(name))[2]
        and r.owner_id = auth.uid()
    )
  );

drop policy if exists "restaurant_media_delete_own"  on storage.objects;
create policy "restaurant_media_delete_own"
  on storage.objects for delete to authenticated
  using (
    bucket_id = 'restaurants'
    and (storage.foldername(name))[1] = 'restaurants'
    and exists (
      select 1 from public.restaurants r
      where r.id::text = (storage.foldername(name))[2]
        and r.owner_id = auth.uid()
    )
  );


-- =====================================================================
--  7. HOUSEKEEPING FOR THE OCCUPANCY FEED
-- =====================================================================
-- The detector inserts a row every couple of seconds - roughly 30k rows
-- per day per camera. Nothing reads rows older than a day or two, so
-- prune them. Run this manually now and then, or schedule it with
-- pg_cron (Database -> Extensions -> enable pg_cron) e.g.:
--    select cron.schedule('prune-occupancy','0 4 * * *',
--                         $$select public.prune_table_occupancy(7)$$);
create or replace function public.prune_table_occupancy(keep_days int default 7)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  removed bigint;
begin
  delete from public.table_occupancy
  where "timestamp" < now() - make_interval(days => keep_days);
  get diagnostics removed = row_count;
  return removed;
end;
$$;

revoke all on function public.prune_table_occupancy(int) from public, anon, authenticated;


-- =====================================================================
--  DONE.  Sanity check - all five should say rowsecurity = true:
-- =====================================================================
select tablename, rowsecurity
from pg_tables
where schemaname = 'public'
  and tablename in ('profiles','restaurants','bookings','reviews','table_occupancy')
order by tablename;
