import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../utils/constants.dart';
import '../utils/launch.dart';
import 'ui.dart';

class SupportContact {
  final String key;
  final String label;
  final String hint;
  final String phone;
  final String? whatsapp;

  const SupportContact(
      {required this.key, required this.label, required this.hint, required this.phone, this.whatsapp});

  factory SupportContact.fromJson(Map<String, dynamic> json) => SupportContact(
        key: json['key']?.toString() ?? '',
        label: json['label']?.toString() ?? '',
        hint: json['hint']?.toString() ?? '',
        phone: json['phone']?.toString() ?? '',
        whatsapp: json['whatsapp']?.toString(),
      );

  bool get isEmergency => const {'police', 'ambulance', 'fire'}.contains(key);
}

/// رقمٌ واحد بضغطةٍ واحدة لسائقٍ وحده على الطريق.
///
/// أرقام الطوارئ تظهر **فوراً** بلا انتظار الشبكة — الشبكة أوّل ما يسقط في
/// الطوارئ — ثم يلحق بها رقم المحل والدعم حين يصلان.
class SosSheet extends StatefulWidget {
  const SosSheet({super.key});

  static Future<void> show(BuildContext context) => showModalBottomSheet<void>(
      context: context, isScrollControlled: true, useSafeArea: true, builder: (_) => const SosSheet());

  static const emergency = [
    SupportContact(key: 'police', label: 'الشرطة', hint: 'حادث أو اعتداء', phone: '112'),
    SupportContact(key: 'ambulance', label: 'الإسعاف', hint: 'إصابة', phone: '110'),
    SupportContact(key: 'fire', label: 'الإطفاء', hint: 'حريق', phone: '113'),
  ];

  @override
  State<SosSheet> createState() => _SosSheetState();
}

class _SosSheetState extends State<SosSheet> {
  List<SupportContact> _contacts = SosSheet.emergency;
  String? _note;

  @override
  void initState() {
    super.initState();
    _load(context.read<ApiClient>());
  }

  Future<void> _load(ApiClient api) async {
    try {
      final data = (await api.get('/delivery/support/contact'))['data'];
      final list = [
        for (final row in (data is Map ? data['contacts'] as List? : null) ?? const [])
          if (row is Map) SupportContact.fromJson(Map<String, dynamic>.from(row)),
      ].where((c) => c.phone.isNotEmpty).toList();
      if (!mounted || list.isEmpty) return;
      final keys = list.map((c) => c.key).toSet();
      setState(() => _contacts = [...list, ...SosSheet.emergency.where((c) => !keys.contains(c.key))]);
    } catch (_) {
      if (mounted) setState(() => _note = 'تعذّر جلب رقم المحل. أرقام الطوارئ تعمل دائماً');
    }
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
