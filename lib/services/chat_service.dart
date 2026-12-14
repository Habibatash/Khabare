import 'dart:async';

import 'app_backend.dart';
import 'auth_validation.dart';

class ChatService {
  ChatService(this.backend, this.userId, {this.demo = false});

  final KhabareBackend backend;
  final String userId;
  final bool demo;

  static final List<Map<String, dynamic>> demoChats = [
    {
      'id': 'demo-ahmad', 'name': 'احمد', 'is_group': false, 'avatar_url': null,
      'last_preview': 'سلام! څنګه یې؟', 'last_time': DateTime.now().toIso8601String(),
      'is_pinned': true, 'is_archived': false, 'is_muted': false, 'unread': 2,
    },
    {
      'id': 'demo-family', 'name': 'کورنۍ', 'is_group': true, 'avatar_url': null,
      'last_preview': 'ماښامنۍ اته بجې ده.', 'last_time': DateTime.now().toIso8601String(),
      'is_pinned': false, 'is_archived': false, 'is_muted': false, 'unread': 1,
    },
    {
      'id': 'demo-zarmina', 'name': 'زرمنه', 'is_group': false, 'avatar_url': null,
      'last_preview': 'مننه', 'last_time': DateTime.now().toIso8601String(),
      'is_pinned': false, 'is_archived': false, 'is_muted': false, 'unread': 0,
    },
    {
      'id': 'demo-office', 'name': 'د دفتر ډله', 'is_group': true, 'avatar_url': null,
      'last_preview': 'غونډه یکشنبې ته وځنډېده.', 'last_time': DateTime.now().toIso8601String(),
      'is_pinned': false, 'is_archived': false, 'is_muted': false, 'unread': 0,
    },
    {
      'id': 'demo-old', 'name': 'پخوانۍ شمېره', 'is_group': false, 'avatar_url': null,
      'last_preview': 'په امان', 'last_time': DateTime.now().toIso8601String(),
      'is_pinned': false, 'is_archived': true, 'is_muted': false, 'unread': 0,
    },
  ];

  static final Map<String, StreamController<List<Map<String, dynamic>>>> _demoStreams = {};
  static final List<Map<String, dynamic>> demoStatusRows = [
    {
      'id': 'demo-status-1', 'user_id': 'other', 'name': 'احمد',
      'content': 'سهار مو پخیر، کابل!', 'media_url': null,
      'bg_color': '#7F66FF', 'created_at': DateTime.now().toIso8601String(),
    },
    {
      'id': 'demo-status-2', 'user_id': 'other2', 'name': 'زرمنه',
      'content': 'پسرلی ښکلی دی.', 'media_url': null,
      'bg_color': '#00A5F4', 'created_at': DateTime.now().toIso8601String(),
    },
  ];

  static final Map<String, List<Map<String, dynamic>>> demoMessages = {
    'demo-ahmad': [
      {
        'id': 'demo-message-1', 'chat_id': 'demo-ahmad', 'sender_id': 'other',
        'content': 'سلام! څنګه یې؟', 'media_type': 'text', 'media_url': null,
        'created_at': DateTime.now().subtract(const Duration(hours: 3)).toIso8601String(),
        'status': 'read', 'is_starred': false, 'is_deleted': false,
      },
      {
        'id': 'demo-message-2', 'chat_id': 'demo-ahmad', 'sender_id': 'demo-user',
        'content': 'ښه یم، مننه. ته څنګه یې؟', 'media_type': 'text', 'media_url': null,
        'created_at': DateTime.now().subtract(const Duration(hours: 2)).toIso8601String(),
        'status': 'read', 'is_starred': true, 'is_deleted': false,
      },
      {
        'id': 'demo-message-3', 'chat_id': 'demo-ahmad', 'sender_id': 'other',
        'content': 'سبا به سره ووینو.', 'media_type': 'text', 'media_url': null,
        'created_at': DateTime.now().subtract(const Duration(minutes: 40)).toIso8601String(),
        'status': 'read', 'is_starred': false, 'is_deleted': false,
      },
    ],
    'demo-family': [
      {
        'id': 'demo-family-message', 'chat_id': 'demo-family', 'sender_id': 'other',
        'content': 'ماښامنۍ اته بجې ده.', 'media_type': 'text', 'media_url': null,
        'created_at': DateTime.now().toIso8601String(),
        'status': 'read', 'is_starred': false, 'is_deleted': false,
      },
    ],
  };

  Future<List<Map<String, dynamic>>> listChats() async {
    if (demo || !backend.isReady) {
      return demoChats.map((row) => Map<String, dynamic>.from(row)).toList();
    }
    final rows = await backend.client!
        .from('chat_members')
        .select('chat_id,is_pinned,is_archived,is_muted,chats(*)')
        .eq('user_id', userId);
    final chats = <Map<String, dynamic>>[];
    for (final raw in rows) {
      final member = Map<String, dynamic>.from(raw);
      if (member['chats'] == null) continue;
      final chat = Map<String, dynamic>.from(member['chats'] as Map);
      chat['is_pinned'] = member['is_pinned'] == true;
      chat['is_archived'] = member['is_archived'] == true;
      chat['is_muted'] = member['is_muted'] == true;
      chat['unread'] = 0;
      try {
        final latest = await backend.client!
            .from('messages')
            .select('content,media_type,created_at,status,sender_id')
            .eq('chat_id', chat['id'])
            .order('created_at', ascending: false)
            .limit(1);
        if (latest.isNotEmpty) {
          chat['last_preview'] = latest.first['content'] ?? latest.first['media_type'] ?? '';
          chat['last_time'] = latest.first['created_at'];
          chat['last_status'] = latest.first['status'];
          chat['last_sender_id'] = latest.first['sender_id'];
        }
      } catch (_) {
        chat['last_preview'] = '';
      }
      chats.add(chat);
    }
    chats.sort((a, b) => (b['is_pinned'] == true ? 1 : 0)
        .compareTo(a['is_pinned'] == true ? 1 : 0));
    return chats;
  }

  Stream<List<Map<String, dynamic>>> messageStream(String chatId) {
    if (demo || !backend.isReady) {
      final controller = _demoStreams.putIfAbsent(
        chatId,
        () => StreamController<List<Map<String, dynamic>>>.broadcast(),
      );
      return Stream<List<Map<String, dynamic>>>.multi((sink) {
        final subscription = controller.stream.listen(sink.add, onError: sink.addError);
        sink.add((demoMessages[chatId] ?? [])
            .map((row) => Map<String, dynamic>.from(row))
            .toList());
        sink.onCancel = subscription.cancel;
      });
    }
    return backend.client!
        .from('messages')
        .stream(primaryKey: ['id'])
        .eq('chat_id', chatId)
        .order('created_at')
        .map((rows) => rows.map((row) => Map<String, dynamic>.from(row)).toList());
  }

  Future<void> sendMessage({
    required String chatId,
    required String content,
    String mediaType = 'text',
    String? mediaUrl,
    String? replyToId,
  }) async {
    if (demo || !backend.isReady) {
      final messages = demoMessages.putIfAbsent(chatId, () => []);
      messages.add({
        'id': 'demo-${DateTime.now().microsecondsSinceEpoch}',
        'chat_id': chatId,
        'sender_id': userId,
        'content': content,
        'media_url': mediaUrl,
        'media_type': mediaType,
        'reply_to_id': replyToId,
        'created_at': DateTime.now().toIso8601String(),
        'status': 'sent',
        'is_starred': false,
        'is_deleted': false,
      });
      for (final chat in demoChats) {
        if (chat['id'] == chatId) {
          chat['last_preview'] = content.isEmpty ? mediaType : content;
          chat['last_time'] = DateTime.now().toIso8601String();
        }
      }
      final controller = _demoStreams[chatId];
      if (controller != null && !controller.isClosed) {
        controller.add(messages.map((row) => Map<String, dynamic>.from(row)).toList());
      }
      return;
    }
    final inserted = await backend.client!
        .from('messages')
        .insert({
          'chat_id': chatId,
          'sender_id': userId,
          'content': content,
          'media_url': mediaUrl,
          'media_type': mediaType,
          'reply_to_id': replyToId,
          'status': 'sent',
          'is_starred': false,
          'is_deleted': false,
        })
        .select('id')
        .single();

    // Push delivery is best-effort and must never undo a successfully sent message.
    try {
      await backend.client!.functions.invoke(
        'send-message-push',
        body: {'message_id': inserted['id'].toString()},
      );
    } catch (_) {
      // Realtime remains available; push needs the optional Edge Function and FCM secrets.
    }
  }

  Future<void> markRead(String chatId) async {
    if (demo || !backend.isReady) {
      for (final chat in demoChats) {
        if (chat['id'] == chatId) chat['unread'] = 0;
      }
      return;
    }
    await backend.client!.rpc('mark_chat_read', params: {'p_chat_id': chatId});
  }

  Future<void> updateMembership(String chatId, String field, bool value) async {
    if (demo || !backend.isReady) {
      for (final chat in demoChats) {
        if (chat['id'] == chatId) chat[field] = value;
      }
      return;
    }
    const allowedFields = {'is_pinned', 'is_archived', 'is_muted'};
    if (!allowedFields.contains(field)) {
      throw ArgumentError.value(field, 'field', 'Unsupported chat preference.');
    }
    await backend.client!.rpc('set_chat_preferences', params: {
      'p_chat_id': chatId,
      'p_is_pinned': field == 'is_pinned' ? value : null,
      'p_is_archived': field == 'is_archived' ? value : null,
      'p_is_muted': field == 'is_muted' ? value : null,
    });
  }

  Future<void> removeChatForMe(String chatId) async {
    if (demo || !backend.isReady) {
      demoChats.removeWhere((chat) => chat['id'] == chatId);
      demoMessages.remove(chatId);
      return;
    }
    await backend.client!
        .from('chat_members')
        .delete()
        .eq('chat_id', chatId)
        .eq('user_id', userId);
  }

  Future<void> updateMessage(String id, {bool? starred, bool? deleted}) async {
    if (demo || !backend.isReady) {
      for (final entry in demoMessages.entries) {
        for (final row in entry.value) {
          if (row['id'] == id) {
            if (starred != null) row['is_starred'] = starred;
            if (deleted != null) row['is_deleted'] = deleted;
            final controller = _demoStreams[entry.key];
            if (controller != null && !controller.isClosed) {
              controller.add(entry.value.map((item) => Map<String, dynamic>.from(item)).toList());
            }
          }
        }
      }
      return;
    }
    if (starred == null && deleted == null) return;
    await backend.client!.rpc('set_message_flags', params: {
      'p_message_id': id,
      'p_is_starred': starred,
      'p_is_deleted': deleted,
    });
  }

  Future<List<Map<String, dynamic>>> searchProfiles(String query) async {
    if (demo || !backend.isReady) {
      final people = [
        {'id': 'demo-ahmad-profile', 'name': 'احمد', 'phone': '+93 700 111 111'},
        {'id': 'demo-zarmina-profile', 'name': 'زرمنه', 'phone': '+93 700 222 222'},
      ];
      return people.where((row) =>
          row['name'].toString().contains(query) ||
          row['phone'].toString().contains(query)).toList();
    }
    final safe = query.trim();
    if (!isValidProfileSearchQuery(safe)) return [];
    final rows = await backend.client!.rpc(
      'search_profiles',
      params: {'p_query': safe},
    ) as List<dynamic>;
    return rows.map((row) => Map<String, dynamic>.from(row as Map)).toList();
  }

  Future<String> createDirectChat(Map<String, dynamic> other) async {
    if (demo || !backend.isReady) {
      final id = 'demo-${DateTime.now().microsecondsSinceEpoch}';
      demoChats.insert(0, {
        'id': id, 'name': other['name'] ?? other['phone'] ?? 'Contact',
        'is_group': false, 'avatar_url': other['avatar_url'],
        'last_preview': '', 'last_time': DateTime.now().toIso8601String(),
        'is_pinned': false, 'is_archived': false, 'is_muted': false, 'unread': 0,
      });
      demoMessages[id] = [];
      return id;
    }
    final chatId = await backend.client!.rpc(
      'create_direct_chat',
      params: {'p_other_user_id': other['id'].toString()},
    );
    return chatId.toString();
  }

  Future<String> createGroup(String name, List<String> memberIds) async {
    if (demo || !backend.isReady) {
      final id = 'demo-group-${DateTime.now().microsecondsSinceEpoch}';
      demoChats.insert(0, {
        'id': id, 'name': name, 'is_group': true, 'avatar_url': null,
        'last_preview': '', 'last_time': DateTime.now().toIso8601String(),
        'is_pinned': false, 'is_archived': false, 'is_muted': false, 'unread': 0,
      });
      demoMessages[id] = [];
      return id;
    }
    final chatId = await backend.client!.rpc('create_group_chat', params: {
      'p_name': name,
      'p_member_ids': memberIds,
    });
    return chatId.toString();
  }

  Future<List<Map<String, dynamic>>> statuses() async {
    if (demo || !backend.isReady) {
      return demoStatusRows.map((row) => Map<String, dynamic>.from(row)).toList();
    }
    final rows = await backend.client!
        .from('statuses')
        .select('id,user_id,content,media_url,bg_color,created_at,expires_at')
        .gt('expires_at', DateTime.now().toUtc().toIso8601String())
        .order('created_at', ascending: false);
    final result = <Map<String, dynamic>>[];
    for (final raw in rows) {
      final status = Map<String, dynamic>.from(raw);
      try {
        final profile = await backend.client!
            .from('profiles')
            .select('name,avatar_url')
            .eq('id', status['user_id'])
            .maybeSingle();
        status['name'] = profile?['name'] ?? 'خبرې کاروونکی';
        status['avatar_url'] = profile?['avatar_url'];
      } catch (_) {
        status['name'] = 'خبرې کاروونکی';
      }
      result.add(status);
    }
    return result;
  }

  Future<void> createStatus({String content = '', String? mediaUrl, String background = '#008069'}) async {
    if (demo || !backend.isReady) {
      demoStatusRows.insert(0, {
        'id': 'demo-status-${DateTime.now().microsecondsSinceEpoch}',
        'user_id': userId,
        'name': 'You',
        'content': content,
        'media_url': mediaUrl,
        'bg_color': background,
        'created_at': DateTime.now().toIso8601String(),
      });
      return;
    }
    await backend.client!.from('statuses').insert({
      'user_id': userId,
      'content': content,
      'media_url': mediaUrl,
      'bg_color': background,
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'expires_at': DateTime.now().toUtc().add(const Duration(hours: 24)).toIso8601String(),
    });
  }

  Future<List<Map<String, dynamic>>> starredMessages() async {
    if (demo || !backend.isReady) {
      final result = <Map<String, dynamic>>[];
      for (final entry in demoMessages.entries) {
        for (final row in entry.value) {
          if (row['is_starred'] == true && row['is_deleted'] != true) {
            result.add({...row, 'chat_name': _demoChatName(entry.key)});
          }
        }
      }
      return result;
    }
    final rows = await backend.client!
        .from('messages')
        .select('id,chat_id,content,media_url,media_type,created_at,is_starred')
        .eq('sender_id', userId)
        .eq('is_starred', true)
        .eq('is_deleted', false)
        .order('created_at', ascending: false);
    return rows.map((row) => Map<String, dynamic>.from(row)).toList();
  }


  Future<String?> otherMemberId(String chatId) async {
    if (demo || !backend.isReady) return null;
    final rows = await backend.client!
        .from('chat_members')
        .select('user_id')
        .eq('chat_id', chatId)
        .neq('user_id', userId)
        .limit(1);
    if (rows.isEmpty) return null;
    return rows.first['user_id']?.toString();
  }

  Future<bool> isChatContactBlocked(String chatId) async {
    if (demo || !backend.isReady) return false;
    final otherId = await otherMemberId(chatId);
    if (otherId == null) return false;
    final row = await backend.client!
        .from('user_blocks')
        .select('blocked_id')
        .eq('blocker_id', userId)
        .eq('blocked_id', otherId)
        .maybeSingle();
    return row != null;
  }

  Future<void> setChatContactBlocked(String chatId, bool blocked) async {
    if (demo || !backend.isReady) return;
    final otherId = await otherMemberId(chatId);
    if (otherId == null) throw StateError('د تماس کارن ونه موندل شو.');
    await backend.client!.rpc('set_user_block', params: {
      'p_user_id': otherId,
      'p_blocked': blocked,
    });
  }

  Future<void> reportChatContact({
    required String chatId,
    required String reason,
    String details = '',
  }) async {
    if (demo || !backend.isReady) {
      throw StateError('راپور ورکول د واقعي حساب له لارې ممکن دي.');
    }
    final otherId = await otherMemberId(chatId);
    if (otherId == null) throw StateError('د تماس کارن ونه موندل شو.');
    await backend.client!.rpc('report_user', params: {
      'p_reported_user_id': otherId,
      'p_chat_id': chatId,
      'p_reason': reason,
      'p_details': details.trim(),
    });
  }

  Future<void> markDelivered(String chatId) async {
    if (demo || !backend.isReady) return;
    await backend.client!.rpc('mark_chat_delivered', params: {
      'p_chat_id': chatId,
    });
  }

  Future<void> setPresence(bool online) async {
    if (demo || !backend.isReady) return;
    await backend.client!.rpc('set_my_presence', params: {
      'p_is_online': online,
    });
  }

  String _demoChatName(String id) {
    for (final chat in demoChats) {
      if (chat['id'] == id) return chat['name'].toString();
    }
    return '';
  }
}
