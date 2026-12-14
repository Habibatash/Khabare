import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Stores per-device locked chat identifiers in Android Keystore-backed
/// encrypted storage. Message contents remain in Supabase and are not E2EE.
class SecureChatLockService {
  SecureChatLockService({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'khabare_locked_chat_ids';
  final FlutterSecureStorage _storage;

  Future<Set<String>> getLockedChatIds() async {
    final raw = await _storage.read(key: _key);
    if (raw == null || raw.isEmpty) return <String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <String>{};
      return decoded
          .whereType<String>()
          .where((id) => id.trim().isNotEmpty)
          .toSet();
    } on FormatException {
      return <String>{};
    }
  }

  Future<void> setLocked(String chatId, bool locked) async {
    final id = chatId.trim();
    if (id.isEmpty) throw ArgumentError.value(chatId, 'chatId');
    final ids = await getLockedChatIds();
    if (locked) {
      ids.add(id);
    } else {
      ids.remove(id);
    }
    await _storage.write(key: _key, value: jsonEncode(ids.toList()..sort()));
  }

  Future<bool> isLocked(String chatId) async {
    return (await getLockedChatIds()).contains(chatId);
  }
}
