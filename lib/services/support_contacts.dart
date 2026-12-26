import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api_client.dart';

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

/// أرقام SOS: ما حدّده مدير المنصّة للدعم، ثم رقم المحل، ثم الطوارئ.
///
/// تُحفظ على الهاتف: الشبكة أوّل ما يسقط حين يحتاجها السائق.
abstract final class SupportContacts {
  static const emergency = [
    SupportContact(key: 'police', label: 'الشرطة', hint: 'حادث أو اعتداء', phone: '112'),
    SupportContact(key: 'ambulance', label: 'الإسعاف', hint: 'إصابة', phone: '110'),
    SupportContact(key: 'fire', label: 'الإطفاء', hint: 'حريق', phone: '113'),
  ];

  // رقم المحل يخصّ السائق: من يدخل بعده على الهاتف نفسه لا يرى محلّ غيره
  static String _key(String userId) => 'sos_contacts_$userId';

  static Future<List<SupportContact>> saved(String userId) async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key(userId));
      return raw == null ? emergency : _parse(jsonDecode(raw));
    } catch (_) {
      return emergency;
    }
  }

  /// من الخادم، ويحفظها. `null` إن لم تصل.
  static Future<List<SupportContact>?> load(ApiClient api, String userId) async {
    try {
      final data = (await api.get('/delivery/support/contact'))['data'];
      final rows = data is Map ? data['contacts'] : null;
      if (rows is! List) return null;
      await (await SharedPreferences.getInstance()).setString(_key(userId), jsonEncode(rows));
      return _parse(rows);
    } catch (e) {
      debugPrint('support contacts: ${e.runtimeType}');
      return null;
    }
  }

  static List<SupportContact> _parse(Object? rows) {
    final list = [
      for (final row in rows is List ? rows : const [])
        if (row is Map) SupportContact.fromJson(Map<String, dynamic>.from(row)),
    ].where((c) => c.phone.isNotEmpty).toList();
    final keys = list.map((c) => c.key).toSet();
    return [...list, ...emergency.where((c) => !keys.contains(c.key))];
  }
}
