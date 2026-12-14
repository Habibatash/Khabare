import 'package:flutter_contacts/flutter_contacts.dart';

import 'app_backend.dart';

class ContactMatch {
  const ContactMatch({
    required this.id,
    required this.contactName,
    required this.profileName,
    required this.phone,
    this.avatarUrl,
  });

  final String id;
  final String contactName;
  final String profileName;
  final String phone;
  final String? avatarUrl;

  Map<String, dynamic> toChatProfile() => {
        'id': id,
        'name': profileName.isNotEmpty ? profileName : contactName,
        'phone': phone,
        'avatar_url': avatarUrl,
        'contact_name': contactName,
      };
}

class ContactDiscoveryService {
  ContactDiscoveryService(this.backend, this.userId, {this.demo = false});

  final KhabareBackend backend;
  final String userId;
  final bool demo;

  /// Returns digits in international form without a leading plus.
  /// Numbers saved with an explicit + or 00 country prefix are preserved.
  /// National Afghan mobile numbers use +93 as the default country code.
  static String normalizePhone(String raw) {
    final trimmed = raw.trim();
    var digits = trimmed.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.startsWith('00')) {
      digits = digits.substring(2);
    } else if (!trimmed.startsWith('+')) {
      if (digits.startsWith('0') && digits.length == 10) {
        digits = '93${digits.substring(1)}';
      } else if (digits.length == 9) {
        digits = '93$digits';
      }
    }
    if (digits.length < 7 || digits.length > 15) return '';
    return digits;
  }

  Future<List<ContactMatch>> findRegisteredContacts({
    void Function(int completed, int total)? onProgress,
  }) async {
    if (demo || !backend.isReady) {
      throw StateError('د تماسونو خوندي لټون د اصلي حساب او انټرنېټ اړتیا لري.');
    }

    final permission = await FlutterContacts.permissions.request(PermissionType.read);
    if (permission != PermissionStatus.granted) {
      throw StateError('د موبایل د تماسونو د لوستلو اجازه ورنه کړل شوه.');
    }

    final contacts = await FlutterContacts.getAll(
      properties: {
        ContactProperty.name,
        ContactProperty.phone,
      },
    );

    // Contact names remain in this device's memory. They are never sent
    // to Supabase; only normalized phone strings are submitted in batches.
    final localNamesByPhone = <String, String>{};
    for (final contact in contacts) {
      final localName = (contact.displayName ?? '').trim();
      if (localName.isEmpty) continue;
      for (final phone in contact.phones) {
        final normalized = normalizePhone(phone.number);
        if (normalized.isNotEmpty) {
          localNamesByPhone.putIfAbsent(normalized, () => localName);
        }
      }
    }

    final numbers = localNamesByPhone.keys.toList(growable: false);
    if (numbers.isEmpty) return const [];

    const batchSize = 200;
    final matches = <ContactMatch>[];
    final seen = <String>{};
    final totalBatches = (numbers.length / batchSize).ceil();

    for (var offset = 0; offset < numbers.length; offset += batchSize) {
      final end = (offset + batchSize < numbers.length)
          ? offset + batchSize
          : numbers.length;
      final batch = numbers.sublist(offset, end);
      final rows = await backend.client!.rpc(
        'match_contacts',
        params: {'p_phone_numbers': batch.map((number) => '+$number').toList()},
      ) as List<dynamic>;

      for (final raw in rows) {
        final row = Map<String, dynamic>.from(raw as Map);
        final phone = (row['phone'] ?? '').toString();
        final normalized = normalizePhone(phone);
        final id = (row['id'] ?? '').toString();
        if (id.isEmpty || !seen.add(id)) continue;

        matches.add(ContactMatch(
          id: id,
          contactName: localNamesByPhone[normalized] ?? (row['name'] ?? '').toString(),
          profileName: (row['name'] ?? '').toString(),
          phone: phone,
          avatarUrl: row['avatar_url']?.toString(),
        ));
      }
      onProgress?.call((offset ~/ batchSize) + 1, totalBatches);
    }

    matches.sort((a, b) => a.contactName.toLowerCase().compareTo(b.contactName.toLowerCase()));
    return matches;
  }
}
