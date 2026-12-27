// NOTE: no 'dart:io' import here on purpose. It was unused (uploads go
// through XFile.readAsBytes(), which is byte-based and works everywhere),
// and importing dart:io breaks the Flutter web build even when unused.
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class StorageService {
  SupabaseClient get _client => Supabase.instance.client;
  final _picker = ImagePicker();

  /// Same base URL as the occupancy and directions calls: 'localhost' works
  /// on desktop/web and on a phone with `adb reverse tcp:3000 tcp:3000`.
  static const _backendBaseUrl = 'http://localhost:3000';

  Future<XFile?> pickImage(ImageSource source) async {
    try {
      final XFile? image = await _picker.pickImage(
        source: source,
        imageQuality: 85,
        maxWidth: 1920,
        maxHeight: 1080,
      );

      return image;
    } catch (e) {
      return null;
    }
  }

  Future<String> uploadImage({
    required XFile file,
    required String bucket,
    required String fileName,
  }) async {
    final bytes = await file.readAsBytes();

    try {
      await _client.storage.from(bucket).uploadBinary(
            fileName,
            bytes,
            fileOptions: const FileOptions(
              upsert: true,
              contentType: 'image/jpeg',
            ),
          );
    } on StorageException catch (e) {
      if (e.message.contains('Bucket not found') || e.statusCode == '404') {
        // Try to create the bucket and retry
        try {
          await _client.storage.createBucket(bucket, const BucketOptions(public: true));
          // Retry upload
          await _client.storage.from(bucket).uploadBinary(
                fileName,
                bytes,
                fileOptions: const FileOptions(
                  upsert: true,
                  contentType: 'image/jpeg',
                ),
              );
        } catch (createError) {
          // If creation fails or retry fails, rethrow the original or new error
          rethrow;
        }
      } else {
        rethrow;
      }
    }

    final response = _client.storage.from(bucket).getPublicUrl(fileName);
    return response;
  }

  Future<String> uploadProfilePhoto(XFile file, String userId) async {
    final fileName = 'profiles/$userId/${DateTime.now().millisecondsSinceEpoch}.jpg';
    return uploadImage(
      file: file,
      bucket: 'avatars',
      fileName: fileName,
    );
  }

  Future<String> uploadRestaurantBanner(XFile file, String restaurantId) =>
      _uploadRestaurantImage(file, restaurantId, 'banner');

  Future<String> uploadMenuImage(XFile file, String restaurantId) =>
      _uploadRestaurantImage(file, restaurantId, 'menu');

  /// Restaurant images go through the SitCheck backend rather than straight
  /// to Supabase Storage.
  ///
  /// A direct upload needs the `restaurant_media_write_own` storage policy,
  /// and when that policy is missing every attempt dies with an opaque
  /// "new row violates row-level security policy". The backend holds the
  /// service role key so the write always succeeds, and it verifies the
  /// caller's Supabase JWT and restaurant ownership before storing anything -
  /// so this is not a hole, just a different place to enforce the same rule.
  ///
  /// Avatars still upload directly: their policy is separate and works.
  Future<String> _uploadRestaurantImage(
    XFile file,
    String restaurantId,
    String kind,
  ) async {
    final session = _client.auth.currentSession;
    if (session == null) {
      throw Exception('Sign in as the restaurant owner to upload images.');
    }

    final bytes = await file.readAsBytes();
    final uri = Uri.parse('$_backendBaseUrl/api/uploads/restaurant-image')
        .replace(queryParameters: {'restaurantId': restaurantId, 'kind': kind});

    late final http.Response response;
    try {
      response = await http
          .post(uri,
              headers: {
                'Authorization': 'Bearer ${session.accessToken}',
                'Content-Type': 'image/jpeg',
              },
              body: bytes)
          .timeout(const Duration(seconds: 45));
    } catch (e) {
      throw Exception(
          'Could not reach the SitCheck backend on port 3000. Is it running?');
    }

    Map<String, dynamic> body;
    try {
      body = json.decode(response.body) as Map<String, dynamic>;
    } catch (_) {
      throw Exception('Upload failed (${response.statusCode}).');
    }

    if (response.statusCode != 200 || body['success'] != true) {
      throw Exception((body['error'] as String?) ?? 'Upload failed.');
    }

    final url = (body['data'] as Map<String, dynamic>?)?['url'] as String?;
    if (url == null || url.isEmpty) {
      throw Exception('Upload succeeded but no URL was returned.');
    }
    return url;
  }

  Future<void> deleteImage(String bucket, String fileName) async {
    await _client.storage.from(bucket).remove([fileName]);
  }
}

