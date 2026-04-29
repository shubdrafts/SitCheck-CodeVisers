const { createClient } = require('@supabase/supabase-js');
require('dotenv').config();

const supabaseUrl = process.env.SUPABASE_URL;
const supabaseKey = process.env.SUPABASE_KEY; // Use SERVICE_ROLE_KEY if available for admin tasks, otherwise anon key might fail for user creation if not allowed

if (!supabaseUrl || !supabaseKey) {
    console.error('Error: SUPABASE_URL and SUPABASE_KEY must be set in .env file');
    process.exit(1);
}

const supabase = createClient(supabaseUrl, supabaseKey);

async function setupDemo() {
    console.log('Starting demo setup...');

    // 1. Create/Get Demo User
    const email = 'demo@gmail.com';
    const password = 'demo@123';
    let userId;

    console.log(`Checking for user ${email}...`);

    // Try to sign in to see if user exists
    const { data: signInData, error: signInError } = await supabase.auth.signInWithPassword({
        email,
        password,
    });

    if (signInData.user) {
        console.log('User already exists.');
        userId = signInData.user.id;
    } else {
        console.log('User does not exist (or wrong password), attempting to create...');
        const { data: signUpData, error: signUpError } = await supabase.auth.signUp({
            email,
            password,
        });

        if (signUpError) {
            console.error('Error creating user:', signUpError.message);
            // If error is "User already registered", we might need to handle it, but signIn should have caught it.
            // If it's rate limit or other, we stop.
            return;
        }
        userId = signUpData.user.id;
        console.log('User created successfully.');
    }

    console.log(`User ID: ${userId}`);

    // 2. Create Demo Restaurant
    const restaurantId = 'demo-restaurant-123';
    const restaurantData = {
        id: restaurantId,
        owner_id: userId,
        name: 'Demo Restaurant',
        cuisine: 'Fusion',
        description: 'A demo restaurant for occupancy tracking.',
        price_range: '$$',
        address: '123 Demo St, Tech City',
        occupancy_status: 'Open',
        tables: JSON.stringify([{ id: 1, capacity: 4 }, { id: 2, capacity: 2 }, { id: 3, capacity: 6 }])
    };

    console.log('Upserting restaurant...');
    const { error: restError } = await supabase
        .from('restaurants')
        .upsert(restaurantData)
        .select();

    if (restError) {
        console.error('Error upserting restaurant:', restError.message);
    } else {
        console.log('Restaurant upserted successfully.');
    }

    // 3. Update table_occupancy table (Add restaurant_id if not exists)
    // Note: Schema changes via JS client are limited. We might need to run raw SQL if possible, 
    // or assume the user runs the SQL manually. 
    // However, we can try to insert a row with restaurant_id and see if it fails.
    // If the column doesn't exist, we can't easily add it via standard client without RPC or raw SQL.
    // Let's try to use RPC to run SQL if a function exists, otherwise we'll log instructions.

    console.log('NOTE: Ensure "table_occupancy" table has "restaurant_id" column.');
    console.log('If not, run this SQL in Supabase Dashboard:');
    console.log(`
    ALTER TABLE table_occupancy ADD COLUMN IF NOT EXISTS restaurant_id TEXT;
    CREATE INDEX IF NOT EXISTS idx_table_occupancy_restaurant_id ON table_occupancy(restaurant_id);
  `);

    // 4. Update get_latest_occupancy function
    console.log('NOTE: Update "get_latest_occupancy" function to filter by restaurant_id.');
    console.log('Run this SQL in Supabase Dashboard:');
    console.log(`
    DROP FUNCTION IF EXISTS get_latest_occupancy();
    CREATE OR REPLACE FUNCTION get_latest_occupancy(target_restaurant_id TEXT)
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
      WHERE t.restaurant_id = target_restaurant_id
      ORDER BY t.timestamp DESC
      LIMIT 1;
    END;
    $$ LANGUAGE plpgsql;
  `);

}

setupDemo();
