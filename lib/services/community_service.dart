import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_backend.dart';

class CommunityService {
  CommunityService(this.backend, this.userId, {this.demo = false});

  final KhabareBackend backend;
  final String userId;
  final bool demo;

  SupabaseClient get _client {
    if (demo || !backend.isReady) {
      throw StateError('د ټولنو لپاره اصلي حساب او د ډیټابېس migration ته اړتیا ده.');
    }
    return backend.client!;
  }

  Future<List<Map<String, dynamic>>> listCommunities() async {
    final rows = await _client
        .from('communities')
        .select(
          'id,owner_id,title,description,avatar_url,is_public,created_at,community_members(user_id,role)',
        )
        .order('created_at', ascending: false);

    return rows.map((raw) {
      final row = Map<String, dynamic>.from(raw);
      final members = (row['community_members'] as List<dynamic>? ?? const []);
      final own = members.where((entry) {
        final member = Map<String, dynamic>.from(entry as Map);
        return member['user_id']?.toString() == userId;
      });
      final ownMembership = own.isEmpty
          ? null
          : Map<String, dynamic>.from(own.first as Map);
      row['is_member'] = ownMembership != null;
      row['role'] = ownMembership?['role'];
      row['is_admin'] = ownMembership?['role'] == 'owner' ||
          ownMembership?['role'] == 'admin';
      return row;
    }).toList();
  }

  Future<String> createCommunity({
    required String title,
    String description = '',
    bool isPublic = true,
  }) async {
    final id = await _client.rpc('create_community', params: {
      'p_title': title.trim(),
      'p_description': description.trim(),
      'p_avatar_url': null,
      'p_is_public': isPublic,
    });
    return id.toString();
  }

  Future<void> joinCommunity(String communityId) async {
    await _client.rpc('join_community', params: {
      'p_community_id': communityId,
    });
  }

  Future<void> leaveCommunity(String communityId) async {
    await _client.rpc('leave_community', params: {
      'p_community_id': communityId,
    });
  }

  Future<List<Map<String, dynamic>>> listGroups(String communityId) async {
    final rows = await _client
        .from('community_groups')
        .select(
          'community_id,chat_id,title,created_at,chats(id,name,is_group,avatar_url)',
        )
        .eq('community_id', communityId)
        .order('created_at', ascending: false);

    return rows.map((raw) {
      final row = Map<String, dynamic>.from(raw);
      final chatValue = row['chats'];
      final chat = chatValue is Map
          ? Map<String, dynamic>.from(chatValue)
          : <String, dynamic>{};
      row['is_joined'] = chat.isNotEmpty;
      row['chat'] = chat;
      return row;
    }).toList();
  }

  Future<String> createCommunityGroup({
    required String communityId,
    required String title,
    required List<String> memberIds,
  }) async {
    final chatId = await _client.rpc('create_community_group', params: {
      'p_community_id': communityId,
      'p_title': title.trim(),
      'p_member_ids': memberIds,
    });
    return chatId.toString();
  }

  Future<String> joinCommunityGroup({
    required String communityId,
    required String chatId,
  }) async {
    final id = await _client.rpc('join_community_group', params: {
      'p_community_id': communityId,
      'p_chat_id': chatId,
    });
    return id.toString();
  }
}
