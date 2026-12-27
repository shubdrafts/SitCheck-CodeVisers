-- =====================================================================
--  SITCHECK - DEMO RESTAURANT SEED (Hotel Samruddhi)  (run this SECOND)
-- =====================================================================
--  Run 01_setup.sql first, then:
--    1. Launch the app and SIGN UP as an OWNER (pick "Restaurant Owner"
--       on the role screen). Use a real email you'll remember.
--    2. Come back here, put that email in the line below, and Run.
--
--  WHY THIS EXISTS
--  ---------------
--  The app has a fallback in RestaurantController that tries to
--  auto-seed three mock restaurants when it finds the table empty.
--  Those mock rows carry made-up owner_ids, so with the corrected RLS
--  in 01_setup.sql the insert is REJECTED (as it should be - it was
--  only ever working because the old policy let anyone write a
--  restaurant owned by anyone). The app then quietly falls back to
--  showing mock data from memory, and nothing is actually saved.
--
--  So: seed one real restaurant here, owned by a real account.
-- =====================================================================

do $fn$
declare
  -- vvv  PUT YOUR OWNER ACCOUNT'S EMAIL HERE  vvv
  owner_email  text := 'owner@example.com';
  -- ^^^                                      ^^^

  v_owner_id   uuid;
  v_restaurant uuid;
begin
  select id into v_owner_id
  from auth.users
  where lower(email) = lower(owner_email)
  limit 1;

  if v_owner_id is null then
    if lower(owner_email) = 'owner@example.com' then
      raise exception
        'Edit line 25 of this file first - owner_email is still the placeholder "owner@example.com". Put the email you signed up with in the app there, then Run again.';
    end if;
    raise exception
      'No account found for "%". Sign up in the app as an owner first, then re-run this.',
      owner_email;
  end if;

  -- Make sure the profile says "owner" so the app routes to OwnerShell.
  -- INSERT ... ON CONFLICT, not a bare UPDATE: accounts created BEFORE
  -- 01_setup.sql installed the on_auth_user_created trigger have no
  -- profiles row at all, and an UPDATE would silently match zero rows -
  -- leaving the app stuck on the diner UI and the verification query at
  -- the bottom of this file returning nothing.
  insert into public.profiles (id, email, name, role, updated_at)
  select v_owner_id, u.email, coalesce(u.raw_user_meta_data ->> 'name', u.email),
         'owner', now()
    from auth.users u
   where u.id = v_owner_id
  on conflict (id) do update
     set role = 'owner', updated_at = now();

  -- Reuse this owner's existing restaurant if they already have one.
  select id into v_restaurant
  from public.restaurants
  where owner_id = v_owner_id
  limit 1;

  if v_restaurant is null then
    insert into public.restaurants (
      owner_id, name, description, cuisine, price_range, address,
      location_lat, location_lng, specialties, occupancy_status, tables
    )
    values (
      v_owner_id,
      'Hotel Samruddhi',
      'Live table availability powered by an in-house camera feed.',
      'South Indian',
      '$$',
      'VXXQ+J2W, Farengipet-Benjan Padavu Rd, Ammunje, Karnataka 574219',
      -- Decoded from the Plus Code VXXQ+J2W (full: 7J4PVXXQ+J2W), which
      -- resolves to the Farangipete / Ammunje area near Mangaluru.
      -- The map screens and the distance calculation both use these, not
      -- the address string - the address is only ever displayed.
      12.899112, 74.987578,
      array['Live Occupancy', 'Walk-ins Welcome'],
      'empty',
      -- 5 tables, matching the Hotel Samruddhi camera view and the
      -- detector's --total-tables 5: four four-seaters and one six-seater.
      -- Keys here must match TableSlot in table_slot.dart.
      '[
        {"id":"t1","label":"T1","seats":4,"status":"available"},
        {"id":"t2","label":"T2","seats":4,"status":"available"},
        {"id":"t3","label":"T3","seats":4,"status":"available"},
        {"id":"t4","label":"T4","seats":4,"status":"available"},
        {"id":"t5","label":"T5","seats":6,"status":"available"}
      ]'::jsonb
    )
    returning id into v_restaurant;

    raise notice 'Created restaurant %', v_restaurant;
  else
    -- The owner already has a restaurant, so the INSERT above was skipped.
    -- Re-point that existing row at this venue instead, otherwise editing
    -- the details above and re-running would appear to do nothing.
    --
    -- Only identity/location fields are touched. Tables, occupancy_status,
    -- banner and menu images are left alone, so anything set up through the
    -- app survives a re-run.
    update public.restaurants
       set name         = 'Hotel Samruddhi',
           description  = 'Live table availability powered by an in-house camera feed.',
           cuisine      = 'South Indian',
           address      = 'VXXQ+J2W, Farengipet-Benjan Padavu Rd, Ammunje, Karnataka 574219',
           location_lat = 12.899112,
           location_lng = 74.987578,
           updated_at   = now()
     where id = v_restaurant;

    raise notice 'Updated existing restaurant % to Hotel Samruddhi.', v_restaurant;
  end if;

  -- Seed one occupancy reading so the Demo screen shows something
  -- before you start the detector. 'demo-restaurant-123' is the feed id
  -- the detector posts under by default.
  -- Only if this feed has no readings yet, so re-running the script does
  -- not push a stale all-vacant row on top of live detector data.
  if not exists (select 1 from public.table_occupancy
                  where restaurant_id = 'demo-restaurant-123') then
    insert into public.table_occupancy (restaurant_id, occupied, vacant, total)
    values ('demo-restaurant-123', 0, 3, 3);
  end if;

  -- A few reviews so the diner feed shows a real rating instead of "New".
  -- user_id is left NULL deliberately: reviews.user_id is nullable, and
  -- Postgres treats NULLs as distinct in the one-review-per-user unique
  -- index, so several anonymous demo reviews can coexist. The app renders
  -- them as "Anonymous".
  if not exists (select 1 from public.reviews where restaurant_id = v_restaurant) then
    insert into public.reviews (restaurant_id, user_id, rating, comment)
    values
      (v_restaurant, null, 4.5, 'Great ambience, and the live table availability saved us a wait.'),
      (v_restaurant, null, 5.0, 'Booked a table in seconds. Food was excellent.'),
      (v_restaurant, null, 4.0, 'Good food, slightly slow service on a busy evening.');
    raise notice 'Seeded 3 reviews.';
  end if;

  raise notice 'Seed complete. Owner=%  Restaurant=%', v_owner_id, v_restaurant;
end $fn$;


-- Check what you just created:
select r.id, r.name, r.address, r.location_lat, r.location_lng,
       r.occupancy_status, p.email as owner_email, p.role,
       coalesce(rr.avg_rating, 0) as rating, coalesce(rr.review_count, 0) as reviews
from public.restaurants r
left join public.profiles p          on p.id = r.owner_id
left join public.restaurant_ratings rr on rr.restaurant_id = r.id;
