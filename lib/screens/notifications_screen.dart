import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/inbox_service.dart';
import '../utils/constants.dart';
import '../utils/formatters.dart';
import '../widgets/ui.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<InboxService>().messages.refresh();
    });
  }

  @override
  Widget build(BuildContext context) {
    final inbox = context.watch<InboxService>();
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('الإشعارات'), actions: [
        if (inbox.unread > 0) TextButton(onPressed: inbox.markAllRead, child: const Text('علّمها مقروءة')),
        const SizedBox(width: 8),
      ]),
      body: PagedListView<InboxMessage>(
        list: inbox.messages,
        empty: const MessageState(
            icon: Icons.notifications_none_rounded,
            title: 'لا إشعارات',
            body: 'الطلبات الجديدة ورسائل الإدارة تظهر هنا.'),
        itemBuilder: (context, m, _) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Panel(
            color: m.isRead ? AppColors.paper : AppColors.surface,
            padding: const EdgeInsets.all(16),
            onTap: m.isRead ? null : () => inbox.markRead(m),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(
                  m.isBroadcast
                      ? Icons.campaign_outlined
                      : m.type.contains('order')
                          ? Icons.shopping_bag_outlined
                          : Icons.notifications_none_rounded,
                  color: m.isRead ? AppColors.muted : AppColors.ink),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(m.title,
                      style: text.titleMedium?.copyWith(fontWeight: m.isRead ? FontWeight.w600 : FontWeight.w700)),
                  if (m.message.isNotEmpty) Text(m.message),
                  const SizedBox(height: 2),
                  Text(DateFmt.relative(m.createdAt), style: text.bodySmall),
                ]),
              ),
              if (!m.isRead)
                Semantics(
                  label: 'غير مقروء',
                  child: Container(
                      width: 10,
                      height: 10,
                      margin: const EdgeInsets.only(top: 7),
                      decoration: const BoxDecoration(color: AppColors.error, shape: BoxShape.circle)),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}
