import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/app_config.dart';

class KhabareBackend {
  KhabareBackend._(this.client);

  final SupabaseClient? client;
  bool get isReady => client != null;

  static Future<KhabareBackend> initialize() async {
    try {
      await Supabase.initialize(
        url: AppConfig.supabaseUrl,
        publishableKey: AppConfig.supabaseAnonKey,
      );
      return KhabareBackend._(Supabase.instance.client);
    } catch (_) {
      return KhabareBackend._(null);
    }
  }

  User? get currentUser => client?.auth.currentUser;

  Future<String> upload(File file, {String? resourceType}) async {
    final endpoint = resourceType == null
        ? AppConfig.cloudinaryUploadEndpoint
        : AppConfig.cloudinaryUploadEndpoint.replaceFirst(
            '/auto/upload',
            '/$resourceType/upload',
          );
    final request = http.MultipartRequest('POST', Uri.parse(endpoint));
    request.fields['upload_preset'] = AppConfig.cloudinaryUnsignedPreset;
    request.files.add(await http.MultipartFile.fromPath('file', file.path));
    final response = await request.send();
    final body = await response.stream.bytesToString();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('Cloudinary upload failed (${response.statusCode}): $body');
    }
    final json = jsonDecode(body) as Map<String, dynamic>;
    final url = json['secure_url'] as String?;
    if (url == null || url.isEmpty) {
      throw const FormatException('Cloudinary did not return secure_url.');
    }
    return url;
  }
}
