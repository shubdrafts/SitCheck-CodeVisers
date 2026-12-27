import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/profile.dart';
import '../models/user_role.dart';

class SupabaseService {
  SupabaseClient get _client => Supabase.instance.client;
  static const _defaultAvatar =
      'https://images.pexels.com/photos/220453/pexels-photo-220453.jpeg?auto=compress&cs=tinysrgb&w=800';

  Future<(User, Profile)> signUp({
    required String name,
    required String email,
    required String password,
    required UserRole role,
  }) async {
    final authResponse = await _client.auth.signUp(
      email: email,
      password: password,
      data: {'name': name, 'role': role.name},
    );

    final user = authResponse.user;
    if (user == null) {
      throw const AuthException('Unable to create account.');
    }

    // A null session with a non-null user means Supabase created the account
    // but did NOT sign anybody in - which is exactly what happens while
    // "Confirm email" is enabled (Authentication -> Sign In / Providers ->
    // Email). The old code ignored this and reported success, so the app
    // showed the user as signed in while auth.uid() stayed null. Every
    // RLS-protected write then failed silently - profile saves, image
    // uploads, restaurant creation, bookings - while reads kept working,
    // because those policies are `using (true)`. Fail loudly instead.
    if (authResponse.session == null) {
      throw const AuthException(
        'Account created, but not signed in. Confirm your email, or turn off '
        '"Confirm email" in Supabase (Authentication -> Sign In / Providers -> Email).',
      );
    }

    final profile = Profile(
      id: user.id,
      email: email,
      name: name,
      role: role,
      bio: 'Excited to explore new dining spots.',
      phoneNumber: '',
      profilePhoto: _defaultAvatar,
    );

    await _ensureProfileExists(profile);
    return (user, profile);
  }

  Future<(User, Profile)> signIn({
    required String email,
    required String password,
  }) async {
    final response = await _client.auth.signInWithPassword(
      email: email,
      password: password,
    );

    final user = response.user;
    if (user == null) {
      throw const AuthException('Invalid credentials');
    }

    try {
      final profile = await fetchProfile(user.id);
      return (user, profile);
    } on PostgrestException {
      final fallback = _profileFromUser(user);
      await _ensureProfileExists(fallback);
      return (user, fallback);
    }
  }

  Future<Profile> fetchProfile(String userId) async {
    final data = await _client
        .from('profiles')
        .select()
        .eq('id', userId)
        .maybeSingle();
    if (data == null) {
      throw const AuthException('Profile missing');
    }
    return Profile.fromJson(data);
  }

  Future<void> signOut() async {
    await _client.auth.signOut();
  }

  Future<void> updateProfile(Profile profile) async {
    await _client.from('profiles').upsert(profile.toJson());
  }

  /// Returns the persisted session's user + profile, or null if nobody is
  /// signed in. supabase_flutter restores the auth token from local storage
  /// on init; without this the app ignored it and sent every returning user
  /// back through role selection and sign-in on each cold start.
  Future<(User, Profile)?> restoreSession() async {
    final user = _client.auth.currentUser;
    if (user == null) return null;
    try {
      return (user, await fetchProfile(user.id));
    } catch (e) {
      // Signed in but the profile row is unreadable/missing - fall back to
      // what the auth metadata already tells us rather than dropping the
      // session on the floor.
      return (user, _profileFromUser(user));
    }
  }

  Future<void> _ensureProfileExists(Profile profile) async {
    // Deliberately swallows failures: the on_auth_user_created trigger has
    // usually created this row already, so a conflict here is expected and
    // must not block sign-up.
    try {
      await _client.from('profiles').upsert(profile.toJson());
    } catch (_) {
      // ignored - see above
    }
  }

  Profile _profileFromUser(User user) {
    final metadata = user.userMetadata ?? {};
    return Profile(
      id: user.id,
      email: user.email ?? '',
      name: (metadata['name'] as String?) ?? user.email ?? '',
      role: (metadata['role'] as String?) == UserRole.owner.name ? UserRole.owner : UserRole.user,
      bio: metadata['bio'] as String?,
      phoneNumber: metadata['phoneNumber'] as String?,
      profilePhoto: metadata['profilePhoto'] as String? ?? _defaultAvatar,
    );
  }
}