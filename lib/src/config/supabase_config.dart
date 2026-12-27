/// Supabase project connection details for the Flutter app.
///
/// ---------------------------------------------------------------------
///  DO NOT EDIT THESE VALUES BY HAND.
///
///  Put them in  keys.properties  (repo root) and run:
///      python tool/apply_keys.py
/// ---------------------------------------------------------------------
///
/// These ship inside the compiled app, so only ever the "anon" public key
/// here - never the service_role key. The anon key is designed to be public
/// and is only as safe as your Row Level Security policies, which
/// supabase/01_setup.sql sets up.
class SupabaseConfig {
  static const url = 'https://your-project-ref.supabase.co';
  static const anonKey = 'PASTE_YOUR_SUPABASE_ANON_KEY_HERE';
}