class DmOtherUser {
  final int id;
  final String email;
  final String username;
  final String fullName;

  const DmOtherUser({
    required this.id,
    required this.email,
    required this.username,
    required this.fullName,
  });

  factory DmOtherUser.fromJson(Map<String, dynamic> j) => DmOtherUser(
    id: (j['id'] as num?)?.toInt() ?? 0,
    email: j['email'] as String? ?? '',
    username: j['username'] as String? ?? '',
    fullName: j['full_name'] as String? ?? '',
  );
}

class DmLastMessage {
  final String id;
  final int messageType;
  final String preview;
  final bool isRead;
  final DateTime? createdAt;

  const DmLastMessage({
    required this.id,
    required this.messageType,
    required this.preview,
    this.isRead = false,
    this.createdAt,
  });

  factory DmLastMessage.fromJson(Map<String, dynamic> j) => DmLastMessage(
    id: j['id'] as String? ?? '',
    messageType: (j['message_type'] as num?)?.toInt() ?? 0,
    preview: j['preview'] as String? ?? '',
    isRead: j['is_read'] == true,
    createdAt: j['created_at'] != null
        ? DateTime.tryParse(j['created_at'] as String)
        : null,
  );
}

class DmThread {
  final String threadId;
  final DmOtherUser otherUser;
  final int threadStatus;
  final int threadType;
  final String? relatedListingId;
  final DateTime? lastMessageAt;
  final DmLastMessage? lastMessage;

  const DmThread({
    required this.threadId,
    required this.otherUser,
    this.threadStatus = 0,
    this.threadType = 0,
    this.relatedListingId,
    this.lastMessageAt,
    this.lastMessage,
  });

  factory DmThread.fromJson(Map<String, dynamic> j) => DmThread(
    threadId: j['thread_id'] as String? ?? '',
    otherUser: j['other_user'] is Map
        ? DmOtherUser.fromJson(
            Map<String, dynamic>.from(j['other_user'] as Map),
          )
        : const DmOtherUser(id: 0, email: '', username: '', fullName: ''),
    threadStatus: (j['thread_status'] as num?)?.toInt() ?? 0,
    threadType: (j['thread_type'] as num?)?.toInt() ?? 0,
    relatedListingId: j['related_listing_id'] as String?,
    lastMessageAt: j['last_message_at'] != null
        ? DateTime.tryParse(j['last_message_at'] as String)
        : null,
    lastMessage: j['last_message'] is Map
        ? DmLastMessage.fromJson(
            Map<String, dynamic>.from(j['last_message'] as Map),
          )
        : null,
  );
}

class DmMedia {
  final String assetId;
  final String? url;
  final bool ready;

  const DmMedia({required this.assetId, this.url, this.ready = false});

  factory DmMedia.fromJson(Map<String, dynamic> j) => DmMedia(
    assetId: j['asset_id'] as String? ?? '',
    url: j['url'] as String?,
    ready: j['ready'] == true,
  );
}

class DmMessage {
  final String messageId;
  final int senderUserId;
  final int messageType;
  final String? messageText;
  final bool isRead;
  final DateTime createdAt;
  final DmMedia? media;

  const DmMessage({
    required this.messageId,
    required this.senderUserId,
    required this.messageType,
    this.messageText,
    this.isRead = false,
    required this.createdAt,
    this.media,
  });

  factory DmMessage.fromJson(Map<String, dynamic> j) => DmMessage(
    messageId: j['message_id'] as String? ?? '',
    senderUserId: (j['sender_user_id'] as num?)?.toInt() ?? 0,
    messageType: (j['message_type'] as num?)?.toInt() ?? 0,
    messageText: j['message_text'] as String?,
    isRead: j['is_read'] == true,
    createdAt:
        DateTime.tryParse(j['created_at'] as String? ?? '') ?? DateTime.now(),
    media: j['media'] is Map
        ? DmMedia.fromJson(Map<String, dynamic>.from(j['media'] as Map))
        : null,
  );
}
