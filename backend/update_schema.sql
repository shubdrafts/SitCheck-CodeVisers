-- ==========================================
-- CONSOLIDATED SCHEMA & RLS SETUP SCRIPT
-- ==========================================
-- This script combines table setup, RLS policies, and functions for:
-- 1. Table Occupancy (Real-time tracking)
-- 2. Profiles, Restaurants, Bookings, Reviews (Core features)
-- Run this in the Supabase SQL Editor.

-- ==========================================
-- 1. TABLE OCCUPANCY SETUP
-- ==========================================

-- Create table if it doesn't exist
CREATE TABLE IF NOT EXISTS public.table_occupancy (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  occupied INTEGER NOT NULL,
  vacant INTEGER NOT NULL,
  total INTEGER NOT NULL,
  timestamp TIMESTAMPTZ DEFAULT NOW()
);

-- Add restaurant_id column if it doesn't exist
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name = 'table_occupancy' AND column_name = 'restaurant_id') THEN
        ALTER TABLE public.table_occupancy ADD COLUMN restaurant_id TEXT;
    END IF;
END $$;

-- Create indexes for efficient queries
CREATE INDEX IF NOT EXISTS idx_table_occupancy_timestamp ON public.table_occupancy(timestamp DESC);
CREATE INDEX IF NOT EXISTS idx_table_occupancy_restaurant_id ON public.table_occupancy(restaurant_id);

-- Enable RLS on table_occupancy
ALTER TABLE public.table_occupancy ENABLE ROW LEVEL SECURITY;

-- Policy for public read access (Occupancy)
DROP POLICY IF EXISTS "Enable read access for all users" ON public.table_occupancy;
CREATE POLICY "Enable read access for all users" ON public.table_occupancy
  FOR SELECT USING (true);

-- Policy for insert (Occupancy)
-- Note: We use 'true' to allow inserts if the user has permission (e.g. service role or authenticated).
-- If you want to restrict to only authenticated users strictly:
DROP POLICY IF EXISTS "Enable insert for authenticated users" ON public.table_occupancy;
CREATE POLICY "Enable insert for authenticated users" ON public.table_occupancy
  FOR INSERT WITH CHECK (auth.role() = 'authenticated');

-- Function: get_latest_occupancy
-- Drops the old 0-argument version if it exists to avoid confusion
DROP FUNCTION IF EXISTS public.get_latest_occupancy();
DROP FUNCTION IF EXISTS public.get_latest_occupancy(text);

CREATE OR REPLACE FUNCTION public.get_latest_occupancy(target_restaurant_id TEXT)
RETURNS TABLE (
  occupied INTEGER,
  vacant INTEGER,
  total INTEGER,
  "timestamp" TIMESTAMPTZ
) AS $$
BEGIN
  RETURN QUERY
  SELECT t.occupied, t.vacant, t.total, t.timestamp
  FROM public.table_occupancy t
  WHERE t.restaurant_id = target_restaurant_id
  ORDER BY t.timestamp DESC
  LIMIT 1;
END;
$$ LANGUAGE plpgsql;


-- ==========================================
-- 2. PROFILES
-- ==========================================
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Public profiles are viewable by everyone" ON public.profiles;
CREATE POLICY "Public profiles are viewable by everyone"
  ON public.profiles FOR SELECT
  USING ( true );

-- Allow users to insert their own profile
DROP POLICY IF EXISTS "Users can insert their own profile" ON public.profiles;
CREATE POLICY "Users can insert their own profile"
  ON public.profiles FOR INSERT
  WITH CHECK ( auth.role() = 'authenticated' );

-- Allow users to update their own profile
DROP POLICY IF EXISTS "Users can update own profile" ON public.profiles;
CREATE POLICY "Users can update own profile"
  ON public.profiles FOR UPDATE
  USING ( auth.uid() = id )
  WITH CHECK ( auth.role() = 'authenticated' );


-- ==========================================
-- 3. RESTAURANTS
-- ==========================================
ALTER TABLE public.restaurants ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Restaurants are viewable by everyone" ON public.restaurants;
CREATE POLICY "Restaurants are viewable by everyone"
  ON public.restaurants FOR SELECT
  USING ( true );

-- Owners can insert restaurant
DROP POLICY IF EXISTS "Owners can insert their own restaurant" ON public.restaurants;
CREATE POLICY "Owners can insert their own restaurant"
  ON public.restaurants FOR INSERT
  WITH CHECK ( auth.role() = 'authenticated' );

-- Owners can update their own restaurant
DROP POLICY IF EXISTS "Owners can update their own restaurant" ON public.restaurants;
CREATE POLICY "Owners can update their own restaurant"
  ON public.restaurants FOR UPDATE
  USING ( auth.uid() = owner_id )
  WITH CHECK ( auth.role() = 'authenticated' );


-- ==========================================
-- 4. BOOKINGS
-- ==========================================
ALTER TABLE public.bookings ENABLE ROW LEVEL SECURITY;

-- User: Create Booking
DROP POLICY IF EXISTS "Users can create bookings" ON public.bookings;
CREATE POLICY "Users can create bookings"
  ON public.bookings FOR INSERT
  WITH CHECK ( auth.role() = 'authenticated' );

-- User: View Own Bookings
DROP POLICY IF EXISTS "Users can view own bookings" ON public.bookings;
CREATE POLICY "Users can view own bookings"
  ON public.bookings FOR SELECT
  USING ( auth.uid() = user_id );

-- User: Update Own Bookings
DROP POLICY IF EXISTS "Users can update own bookings" ON public.bookings;
CREATE POLICY "Users can update own bookings"
  ON public.bookings FOR UPDATE
  USING ( auth.uid() = user_id );

-- Owner: View Bookings for their Restaurant
DROP POLICY IF EXISTS "Owners can view bookings for their restaurant" ON public.bookings;
CREATE POLICY "Owners can view bookings for their restaurant"
  ON public.bookings FOR SELECT
  USING ( 
    EXISTS (
      SELECT 1 FROM public.restaurants
      WHERE restaurants.id = bookings.restaurant_id
      AND restaurants.owner_id = auth.uid()
    )
  );

-- Owner: Update Bookings for their Restaurant
DROP POLICY IF EXISTS "Owners can update bookings for their restaurant" ON public.bookings;
CREATE POLICY "Owners can update bookings for their restaurant"
  ON public.bookings FOR UPDATE
  USING ( 
    EXISTS (
      SELECT 1 FROM public.restaurants
      WHERE restaurants.id = bookings.restaurant_id
      AND restaurants.owner_id = auth.uid()
    )
  );


-- ==========================================
-- 5. PUBLIC BOOKINGS VIEW
-- ==========================================
CREATE OR REPLACE VIEW public.public_bookings AS
SELECT
  id,
  restaurant_id,
  table_id AS table_label,
  booking_date,
  booking_time,
  status
FROM public.bookings
WHERE status IN ('confirmed', 'checked_in', 'reserved', 'occupied');

-- Grant access to the view
GRANT SELECT ON public.public_bookings TO authenticated;
GRANT SELECT ON public.public_bookings TO anon;


-- ==========================================
-- 6. REVIEWS
-- ==========================================
ALTER TABLE public.reviews ENABLE ROW LEVEL SECURITY;

-- Public: View Reviews
DROP POLICY IF EXISTS "Reviews are viewable by everyone" ON public.reviews;
CREATE POLICY "Reviews are viewable by everyone"
  ON public.reviews FOR SELECT
  USING ( true );

-- User: Insert Review
DROP POLICY IF EXISTS "Users can insert their own reviews" ON public.reviews;
CREATE POLICY "Users can insert their own reviews"
  ON public.reviews FOR INSERT
  WITH CHECK ( auth.role() = 'authenticated' );

-- User: Update Own Review
DROP POLICY IF EXISTS "Users can update their own reviews" ON public.reviews;
CREATE POLICY "Users can update their own reviews"
  ON public.reviews FOR UPDATE
  USING ( auth.uid() = user_id );

-- User: Delete Own Review
DROP POLICY IF EXISTS "Users can delete their own reviews" ON public.reviews;
CREATE POLICY "Users can delete their own reviews"
  ON public.reviews FOR DELETE
  USING ( auth.uid() = user_id );
