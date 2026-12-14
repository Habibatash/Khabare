import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

@pragma('vm:entry-point')
Future<void> khabareFirebaseBackgroundHandler(RemoteMessage message) async {
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp();
    }
  } catch (_) {
    // Firebase is optional until the owner configures the Khabare Firebase app.
  }
}

class PushNotificationService {
  FirebaseMessaging? _messaging;
  StreamSubscription<String>? _refreshSubscription;
  bool _initialized = false;

  bool get isInitialized => _initialized;

  Future<bool> initializeAndRegister(SupabaseClient client) async {
    if (client.auth.currentUser == null) return false;
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      FirebaseMessaging.onBackgroundMessage(khabareFirebaseBackgroundHandler);
      final messaging = FirebaseMessaging.instance;
      _messaging = messaging;

      final permission = await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
        provisional: false,
      );
      if (permission.authorizationStatus == AuthorizationStatus.denied) {
        _initialized = true;
        return false;
      }

      final token = await messaging.getToken();
      if (token != null && token.isNotEmpty) {
        await _saveToken(client, token);
      }

      await _refreshSubscription?.cancel();
      _refreshSubscription = messaging.onTokenRefresh.listen((newToken) {
        unawaited(_saveToken(client, newToken).catchError((Object _) {}));
      });
      _initialized = true;
      return token != null && token.isNotEmpty;
    } on FirebaseException {
      _initialized = false;
      return false;
    } on MissingPluginException {
      _initialized = false;
      return false;
    } catch (_) {
      _initialized = false;
      return false;
    }
  }

  Future<void> _saveToken(SupabaseClient client, String token) async {
    if (client.auth.currentUser == null || token.trim().isEmpty) return;
    final platform = Platform.isIOS ? 'ios' : 'android';
    try {
      await client.rpc('register_device_push_token', params: {
        'p_token': token,
        'p_platform': platform,
      });
    } catch (_) {
      // Token registration is optional until migration 006 is applied.
    }
  }

  Future<void> unregisterCurrentDevice(SupabaseClient client) async {
    try {
      final messaging = _messaging ?? FirebaseMessaging.instance;
      final token = await messaging.getToken();
      if (token != null && token.isNotEmpty && client.auth.currentUser != null) {
        await client.rpc('unregister_device_push_token', params: {
          'p_token': token,
        });
      }
      await _refreshSubscription?.cancel();
      _refreshSubscription = null;
      _messaging = null;
      _initialized = false;
    } catch (_) {
      // Sign-out must remain possible when Firebase has not been configured.
    }
  }
}
