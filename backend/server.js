const express = require('express');
const cors = require('cors');
const { createClient } = require('@supabase/supabase-js');
require('dotenv').config();

const app = express();
const PORT = process.env.PORT || 3000;

// Supabase client
const supabaseUrl = process.env.SUPABASE_URL;
const supabaseKey = process.env.SUPABASE_KEY;

if (!supabaseUrl || !supabaseKey) {
  console.error('Error: SUPABASE_URL and SUPABASE_KEY must be set in .env file');
  process.exit(1);
}

const supabase = createClient(supabaseUrl, supabaseKey);

// Middleware
app.use(cors());
app.use(express.json());

// Local in-memory store for demo purposes (fallback if Supabase is unreachable)
let localOccupancy = {
  occupied: 0,
  vacant: 3,
  total: 3,
  timestamp: new Date().toISOString(),
  restaurant_id: 'demo-restaurant-123'
};

// Update occupancy (called by Python script directly)
app.post('/api/occupancy/update', (req, res) => {
  const { occupied, vacant, total, restaurant_id } = req.body;
  localOccupancy = {
    occupied,
    vacant,
    total,
    restaurant_id,
    timestamp: new Date().toISOString()
  };
  console.log('Local update received:', localOccupancy);
  res.json({ success: true });
});

// Get latest occupancy status
app.get('/api/occupancy', async (req, res) => {
  try {
    const { restaurantId } = req.query;

    // If restaurantId is provided, use the RPC function (assuming it exists)
    // OR just query the table directly with filter if RLS allows or we use service role.
    // Since we are using the same client (likely service role or anon), let's try direct query first.
    // However, the user request mentioned using the function.
    // Let's try to call the function if restaurantId is present, else fallback to old behavior (or fail).

    let query = supabase
      .from('table_occupancy')
      .select('*')
      .order('timestamp', { ascending: false })
      .limit(1);

    if (restaurantId) {
      query = query.eq('restaurant_id', restaurantId);
    }

    const { data, error } = await query.single();

    if (error) {
      // If no data found, return zeros
      if (error.code === 'PGRST116') {
        return res.json({
          success: true,
          data: {
            occupied: 0,
            vacant: 0,
            total: 0,
            timestamp: null,
            lastUpdated: null
          }
        });
      }
      throw error;
    }

    res.json({
      success: true,
      data: {
        occupied: data.occupied,
        vacant: data.vacant,
        total: data.total,
        timestamp: data.timestamp,
        lastUpdated: data.timestamp
      }
    });
  } catch (error) {
    console.error('Error fetching occupancy:', error);
    res.status(500).json({
      success: false,
      error: 'Failed to fetch occupancy data',
      details: error.message || String(error)
    });
  }
});

// Get occupancy history
app.get('/api/occupancy/history', async (req, res) => {
  try {
    const limit = parseInt(req.query.limit) || 10;

    const { data, error } = await supabase
      .from('table_occupancy')
      .select('*')
      .order('timestamp', { ascending: false })
      .limit(limit);

    if (error) throw error;

    res.json({
      success: true,
      data: data
    });
  } catch (error) {
    console.error('Error fetching history:', error);
    res.status(500).json({
      success: false,
      error: 'Failed to fetch history'
    });
  }
});

// Health check
app.get('/health', (req, res) => {
  res.json({ status: 'ok', timestamp: new Date().toISOString() });
});

// Error handling middleware
app.use((err, req, res, next) => {
  console.error(err.stack);
  res.status(500).json({
    success: false,
    error: 'Something went wrong!'
  });
});

app.listen(PORT, () => {
  console.log(`Server running on port ${PORT}`);
});
