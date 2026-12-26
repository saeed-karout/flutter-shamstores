import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/paged_list.dart';
import '../services/order_service.dart';
import '../utils/constants.dart';
import '../utils/formatters.dart';
import '../widgets/ui.dart';

class SupportTicket {
  final String id;
  final String subject;
  final String description;
  final String status;
  final String createdAt;

  const SupportTicket(this.id, this.subject, this.description, this.status, this.createdAt);

  factory SupportTicket.fromJson(Map<dynamic, dynamic> json) => SupportTicket('${json['id']}',
      '${json['subject'] ?? ''}', '${json['description'] ?? ''}', '${json['status'] ?? 'open'}', '${json['createdAt'] ?? ''}');

  String get statusLabel => switch (status) {
        'in_progress' || 'pending' => 'قيد المتابعة',
        'resolved' || 'closed' => 'مغلق',
        _ => 'مفتوح',
      };

  bool get isClosed => status == 'resolved' || status == 'closed';
}

/// بلاغات السائق — لما لا يستعجل اتصالاً.
class SupportScreen extends StatefulWidget {
  const SupportScreen({super.key});

  @override
  State<SupportScreen> createState() => _SupportScreenState();
}

class _SupportScreenState extends State<SupportScreen> {
  late final PagedList<SupportTicket> _tickets = PagedList(
    idOf: (t) => t.id,
    fetch: (_) async {
      final rows = (await context.read<ApiClient>().get('/delivery/support/tickets'))['data'];
      return PageResult([
        for (final row in rows is List ? rows : const [])
          if (row is Map) SupportTicket.fromJson(row),
      ]);
    },
  );

  @override
  void initState() {
    super.initState();
    _tickets.refresh();
  }

  @override
  void dispose() {
    _tickets.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final sent = await showModalBottomSheet<bool>(
        context: context, isScrollControlled: true, useSafeArea: true, builder: (_) => const _TicketForm());
    if (sent != true || !mounted) return;
    showNotice(context, 'وصل بلاغك. نتابعه معك');
    await _tickets.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('بلاغاتي')),
      floatingActionButton: FloatingActionButton.extended(
          onPressed: _create,
          backgroundColor: AppColors.go,
          foregroundColor: AppColors.ink,
          icon: const Icon(Icons.edit_outlined),
          label: const Text('بلاغ جديد', style: TextStyle(fontWeight: FontWeight.w700))),
      body: PagedListView<SupportTicket>(
        list: _tickets,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        empty: const MessageState(
            icon: Icons.support_agent_rounded,
            title: 'لا بلاغات',
            body: 'أبلغنا عن مشكلة في طلب أو حساب أو مبلغ.'),
        itemBuilder: (context, t, _) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Panel(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(t.subject, style: text.titleMedium)),
                Tag(t.statusLabel, color: t.isClosed ? AppColors.muted : AppColors.info),
              ]),
              if (t.description.isNotEmpty) Text(t.description),
              Text(DateFmt.relative(t.createdAt), style: text.bodySmall),
            ]),
          ),
        ),
      ),
    );
  }
}

class _TicketForm extends StatefulWidget {
  const _TicketForm();

  @override
  State<_TicketForm> createState() => _TicketFormState();
}

class _TicketFormState extends State<_TicketForm> {
  static const _subjects = ['مشكلة في طلب', 'مبلغ أو تحصيل', 'عنوان أو زبون', 'التطبيق', 'أخرى'];
  final _message = TextEditingController();
  String _subject = _subjects.first;
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_sending) return;
    final body = _message.text.trim();
    if (body.length < 5) return setState(() => _error = 'اكتب ما حدث بجملةٍ على الأقل');
    setState(() {
      _sending = true;
      _error = null;
    });
    // الخادم لا يحفظ رقم الطلب مع البلاغ، فيُكتب في نصّه
    final active = context.read<OrderService>().active.firstOrNull;
    try {
      await context.read<ApiClient>().post('/delivery/support/ticket', data: {
        'subject': _subject,
        'message': active == null ? body : '$body\n(الطلب الحالي #${active.orderNumber})',
      });
      if (mounted) Navigator.pop(context, true);
    } on ApiFailure catch (e) {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('ما المشكلة؟', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final s in _subjects)
              ChoiceChip(
                label: Text(s),
                selected: _subject == s,
                showCheckmark: false,
                selectedColor: AppColors.go,
                materialTapTargetSize: MaterialTapTargetSize.padded,
                onSelected: (_) => setState(() => _subject = s),
              ),
          ]),
          const SizedBox(height: 12),
          TextField(
              controller: _message,
              minLines: 4,
              maxLines: 8,
              maxLength: 1000,
              decoration: InputDecoration(labelText: 'اشرح ما حدث', alignLabelWithHint: true, errorText: _error)),
          const SizedBox(height: 8),
          BusyButton(label: 'أرسل البلاغ', busy: _sending, onPressed: _send),
        ]),
      );
}
