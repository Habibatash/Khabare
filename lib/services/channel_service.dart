import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_backend.dart';

class ChannelService {
  ChannelService(this.backend, this.userId, {this.demo = false});

  final KhabareBackend backend;
  final String userId;
  final bool demo;

  Future<List<Map<String, dynamic>>> listChannels() async {
    if (demo || !backend.isReady) {
      return [];
    }
    final rows = await backend.client!
        .from('channels')
        .select('id,owner_id,title,description,avatar_url,created_at,channel_members(user_id,role)')
        .eq('is_public', true)
        .order('created_at', ascending: false);
    return rows.map((raw) {
      final row = Map<String, dynamic>.from(raw);
      final members = (row['channel_members'] as List<dynamic>? ?? const []);
      final ownMembership = members.cast<Map>().where(
        (member) => member['user_id']?.toString() == userId,
      );
      final role = ownMembership.isEmpty ? null : ownMembership.first['role']?.toString();
      row['is_following'] = role == 'follower' || role == 'owner';
      row['is_owner'] = row['owner_id']?.toString() == userId || role == 'owner';
      return row;
    }).toList();
  }

  Future<String> createChannel({
    required String title,
    String description = '',
    String? avatarUrl,
  }) async {
    if (demo || !backend.isReady) {
      throw StateError('Real channels need a signed-in account and the channel database migration.');
    }
    final id = await backend.client!.rpc('create_channel', params: {
      'p_title': title.trim(),
      'p_description': description.trim(),
      'p_avatar_url': avatarUrl,
    });
    return id.toString();
  }

  Future<void> follow(String channelId) async {
    if (demo || !backend.isReady) {
      throw StateError('Following channels requires a real account.');
    }
    await backend.client!.rpc('follow_channel', params: {'p_channel_id': channelId});
  }

  Future<void> unfollow(String channelId) async {
    if (demo || !backend.isReady) {
      throw StateError('Following channels requires a real account.');
    }
    await backend.client!.rpc('unfollow_channel', params: {'p_channel_id': channelId});
  }

  Future<List<Map<String, dynamic>>> posts(String channelId) async {
    if (demo || !backend.isReady) return [];
    final rows = await backend.client!
        .from('channel_posts')
        .select('id,channel_id,sender_id,content,media_url,media_type,created_at')
        .eq('channel_id', channelId)
        .order('created_at', ascending: false)
        .limit(100);
    return rows.map((row) => Map<String, dynamic>.from(row)).toList();
  }

  Future<void> publish({
    required String channelId,
    required String content,
    String? mediaUrl,
    String mediaType = 'text',
  }) async {
    if (demo || !backend.isReady) {
      throw StateError('Publishing channel posts requires a real account.');
    }
    await backend.client!.rpc('publish_channel_post', params: {
      'p_channel_id': channelId,
      'p_content': content,
      'p_media_url': mediaUrl,
      'p_media_type': mediaType,
    });
  }
}
