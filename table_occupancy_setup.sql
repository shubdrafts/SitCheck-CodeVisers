-- Create table
CREATE TABLE IF NOT EXISTS table_occupancy (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  occupied INTEGER NOT NULL,
  vacant INTEGER NOT NULL,
  total INTEGER NOT NULL,
  timestamp TIMESTAMPTZ DEFAULT NOW()
);

-- Create index for efficient queries
CREATE INDEX IF NOT EXISTS idx_table_occupancy_timestamp ON table_occupancy(timestamp DESC);

-- Enable RLS
ALTER TABLE table_occupancy ENABLE ROW LEVEL SECURITY;

-- Policy for public read access
CREATE POLICY "Enable read access for all users" ON table_occupancy
  FOR SELECT USING (true);

-- Policy for insert (you may want to restrict this to service role only in production)
CREATE POLICY "Enable insert for authenticated users" ON table_occupancy
  FOR INSERT WITH CHECK (true);

-- Function to get latest status
CREATE OR REPLACE FUNCTION get_latest_occupancy()
RETURNS TABLE (
  occupied INTEGER,
  vacant INTEGER,
  total INTEGER,
  timestamp TIMESTAMPTZ
) AS $$
BEGIN
  RETURN QUERY
  SELECT t.occupied, t.vacant, t.total, t.timestamp
  FROM table_occupancy t
  ORDER BY t.timestamp DESC
  LIMIT 1;
END;
$$ LANGUAGE plpgsql;
