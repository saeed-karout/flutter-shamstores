import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../services/auth_service.dart';
import '../services/support_contacts.dart';
import '../utils/constants.dart';
import '../utils/launch.dart';
import 'ui.dart';

/// رقمٌ واحد بضغطةٍ واحدة لسائقٍ وحده على الطريق.
///
/// تظهر **فوراً** مما حُفظ على الهاتف، ثم تُحدَّث من الخادم: الشبكة أوّل ما
/// يسقط في الطوارئ.
class SosSheet extends StatefulWidget {
  const SosSheet({super.key});

  static Future<void> show(BuildContext context) => showModalBottomSheet<void>(
      context: context, isScrollControlled: true, useSafeArea: true, builder: (_) => const SosSheet());

  @override
  State<SosSheet> createState() => _SosSheetState();
}

class _SosSheetState extends State<SosSheet> {
  List<SupportContact> _contacts = SupportContacts.emergency;
  String? _note;

  @override
  void initState() {
    super.initState();
    _load(context.read<ApiClient>(), context.read<AuthService>().user?.id ?? '');
  }

  Future<void> _load(ApiClient api, String userId) async {
    final saved = await SupportContacts.saved(userId);
    if (mounted) setState(() => _contacts = saved);
    final fresh = await SupportContacts.load(api, userId);
    if (!mounted) return;
    setState(() => fresh == null ? _note = 'لا اتصال بالخادم. هذه آخر أرقام وصلت' : _contacts = fresh);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('اتصل بمن يساعدك', style: text.headlineSmall),
        if (_note != null) Text(_note!, style: text.bodySmall),
        const SizedBox(height: 14),
        for (final c in _contacts) ...[
          Panel(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 8, 10),
            borderColor: c.isEmergency ? AppColors.error.withValues(alpha: 0.35) : null,
            onTap: () => Launch.call(c.phone),
            child: Row(children: [
              Icon(Icons.call_rounded, color: c.isEmergency ? AppColors.error : AppColors.ink),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(c.label, style: text.titleMedium),
                  Text([c.phone, if (c.hint.isNotEmpty) c.hint].join('، '), style: text.bodySmall),
                ]),
              ),
              if (c.whatsapp?.isNotEmpty ?? false)
                IconButton(
                  tooltip: 'واتساب ${c.label}',
                  icon: const Icon(Icons.chat_rounded, color: AppColors.success),
                  onPressed: () => Launch.whatsApp(c.whatsapp!),
                )
              else
                const SizedBox(width: 8),
            ]),
          ),
          const SizedBox(height: 8),
        ],
      ]),
    );
  }
}
