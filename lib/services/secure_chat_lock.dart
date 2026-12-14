import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Stores per-device locked chat identifiers in Android Keystore-backed
/// encrypted storage. Message contents remain in Supabase and are not E2EE.
class SecureChatLockService {
  SecureChatLockService({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  static const _keyPrefix = 'khabare_locked_chat_ids';
  final FlutterSecureStorage _storage;

  String _keyFor(String accountId) {
    final scope = accountId.trim();
    if (scope.isEmpty) throw ArgumentError.value(accountId, 'accountId');
    return '${_keyPrefix}_$scope';
  }

  Future<Set<String>> getLockedChatIds({required String accountId}) async {
    final raw = await _storage.read(key: _keyFor(accountId));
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

  Future<void> setLocked(
    String chatId,
    bool locked, {
    required String accountId,
  }) async {
    final id = chatId.trim();
    if (id.isEmpty) throw ArgumentError.value(chatId, 'chatId');
    final key = _keyFor(accountId);
    final ids = await getLockedChatIds(accountId: accountId);
    if (locked) {
      ids.add(id);
    } else {
      ids.remove(id);
    }
    await _storage.write(key: key, value: jsonEncode(ids.toList()..sort()));
  }

  Future<bool> isLocked(String chatId, {required String accountId}) async {
    return (await getLockedChatIds(accountId: accountId)).contains(chatId);
  }
}
