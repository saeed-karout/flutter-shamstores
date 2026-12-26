import 'package:flutter/foundation.dart';

import '../core/api_client.dart';
import '../core/paged_list.dart';

class InboxMessage {
  final String id;
  final String type;
  final String title;
  final String message;
  final bool isRead;
  final String? createdAt;

  const InboxMessage({
    required this.id,
    required this.type,
    required this.title,
    required this.message,
    required this.isRead,
    this.createdAt,
  });

  factory InboxMessage.fromJson(Map<String, dynamic> json) => InboxMessage(
        id: json['id']?.toString() ?? '',
        type: json['type']?.toString() ?? 'alert',
        title: json['title']?.toString() ?? '',
        message: json['message']?.toString() ?? '',
        isRead: json['isRead'] == true,
        createdAt: json['createdAt']?.toString(),
      );

  /// رسالة من الإدارة لا حدثَ طلب
  bool get isBroadcast => type == 'admin_broadcast';

  InboxMessage asRead() => InboxMessage(
      id: id, type: type, title: title, message: message, isRead: true, createdAt: createdAt);
}

/// صندوق وارد السائق — ما يبقى بعد أن يُمسح إشعار الهاتف.
class InboxService extends ChangeNotifier {
  final ApiClient api;

  InboxService(this.api);

  int _unread = 0;
  int get unread => _unread;

  late final PagedList<InboxMessage> messages = PagedList(fetch: _fetch, idOf: (m) => m.id);

  Future<PageResult<InboxMessage>> _fetch(Object? cursor) async {
    final data = (await api.get('/notifications', query: {
      'limit': 20,
      if (cursor != null) 'cursor': cursor,
    }))['data'] as Map;
    _setUnread((data['unreadCount'] as num?)?.toInt());
    return PageResult([
      for (final row in data['items'] as List? ?? const [])
        if (row is Map) InboxMessage.fromJson(Map<String, dynamic>.from(row)),
    ], next: data['nextCursor'] as String?);
  }

  void _setUnread(int? count) {
    if (count == null || count == _unread) return;
    _unread = count;
    notifyListeners();
  }

  Future<void> refreshUnread() async {
    try {
      final data = (await api.get('/notifications/unread-count'))['data'] as Map;
      _setUnread((data['unreadCount'] as num?)?.toInt());
    } catch (e) {
      debugPrint('unread count failed: $e');
    }
  }

  /// متفائل: الواجهة تتغيّر فوراً ويُصحَّح العدّاد إن فشل الخادم
  Future<void> markRead(InboxMessage message) async {
    if (messages.find(message.id)?.isRead ?? true) return;
    messages.replaceWhere((m) => m.id == message.id, (m) => m.asRead());
    _setUnread(_unread > 0 ? _unread - 1 : 0);
    try {
      await api.patch('/notifications/${message.id}/read');
    } catch (_) {
      await refreshUnread();
    }
  }

  Future<void> markAllRead() async {
    if (_unread == 0) return;
    messages.replaceWhere((m) => !m.isRead, (m) => m.asRead());
    _setUnread(0);
    try {
      await api.patch('/notifications/read-all');
    } catch (_) {
      await refreshUnread();
    }
  }

  void reset() {
    _unread = 0;
    messages.clear();
    notifyListeners();
  }

  @override
  void dispose() {
    messages.dispose();
    super.dispose();
  }
}
