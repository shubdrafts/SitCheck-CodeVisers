-- =====================================================================
--  SITCHECK - REPAIR STORAGE POLICIES  (run if image upload is denied)
-- =====================================================================
--  Symptom this fixes:
--      "new row violates row-level security policy" when an OWNER tries to
--      upload a restaurant banner or menu image, while the profile-photo
--      upload works fine.
--
--  Cause: the four restaurant-media policies from 01_setup.sql section 6
--  are missing from storage.objects. Avatar uploads keep working because
--  their policies are separate. Verified against a live project: uploading
--  with the service_role key (which bypasses RLS) succeeds, so the bucket
--  and the paths are correct - only the policy is absent.
--
--  Safe to run repeatedly. Running the whole of 01_setup.sql again also
--  works; this file is the narrow version.
-- =====================================================================

-- What's there right now (run this first if you want to see the gap):
select policyname, cmd
from pg_policies
where schemaname = 'storage' and tablename = 'objects'
order by policyname;


-- ---------------------------------------------------------------------
--  Recreate the restaurant-media policies
-- ---------------------------------------------------------------------
--  Paths come from StorageService:
--      bucket 'restaurants', object name
--      restaurants/<restaurantId>/banner_<timestamp>.jpg
--      restaurants/<restaurantId>/menu_<timestamp>.jpg
--
--  storage.foldername() strips the filename, so for the name above it
--  returns {restaurants, <restaurantId>} - hence [1] and [2] below.
--  Postgres arrays are 1-indexed.

drop policy if exists "restaurant_media_public_read" on storage.objects;
create policy "restaurant_media_public_read"
  on storage.objects for select
  using (bucket_id = 'restaurants');

drop policy if exists "restaurant_media_write_own" on storage.objects;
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

drop policy if exists "restaurant_media_update_own" on storage.objects;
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

drop policy if exists "restaurant_media_delete_own" on storage.objects;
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


-- ---------------------------------------------------------------------
--  Avatar policies, for completeness
-- ---------------------------------------------------------------------
--  Paths: bucket 'avatars', name profiles/<userId>/<timestamp>.jpg

drop policy if exists "avatars_public_read" on storage.objects;
create policy "avatars_public_read"
  on storage.objects for select
  using (bucket_id = 'avatars');

drop policy if exists "avatars_write_own" on storage.objects;
create policy "avatars_write_own"
  on storage.objects for insert to authenticated
  with check (
    bucket_id = 'avatars'
    and (storage.foldername(name))[1] = 'profiles'
    and (storage.foldername(name))[2] = auth.uid()::text
  );

drop policy if exists "avatars_update_own" on storage.objects;
create policy "avatars_update_own"
  on storage.objects for update to authenticated
  using (
    bucket_id = 'avatars'
    and (storage.foldername(name))[1] = 'profiles'
    and (storage.foldername(name))[2] = auth.uid()::text
  );

drop policy if exists "avatars_delete_own" on storage.objects;
create policy "avatars_delete_own"
  on storage.objects for delete to authenticated
  using (
    bucket_id = 'avatars'
    and (storage.foldername(name))[1] = 'profiles'
    and (storage.foldername(name))[2] = auth.uid()::text
  );


-- =====================================================================
--  Confirm - all eight should be listed
-- =====================================================================
select policyname, cmd
from pg_policies
where schemaname = 'storage' and tablename = 'objects'
  and (policyname like 'restaurant_media%' or policyname like 'avatars%')
order by policyname;
