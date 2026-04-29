const { createClient } = require('@supabase/supabase-js');
require('dotenv').config();

const supabaseUrl = process.env.SUPABASE_URL;
const supabaseKey = process.env.SUPABASE_KEY;

if (!supabaseUrl || !supabaseKey) {
    console.error('Error: SUPABASE_URL and SUPABASE_KEY must be set in .env file');
    process.exit(1);
}

const supabase = createClient(supabaseUrl, supabaseKey);

async function testQuery() {
    console.log('Testing Supabase query...');

    try {
        const restaurantId = 'demo-restaurant-123';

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
            console.error('Supabase Error:', error);
            console.error('Error Code:', error.code);
            console.error('Error Message:', error.message);
            console.error('Error Details:', error.details);
            console.error('Error Hint:', error.hint);
        } else {
            console.log('Query Successful!');
            console.log('Data:', data);
        }
    } catch (err) {
        console.error('Unexpected Error:', err);
    }
}

testQuery();
