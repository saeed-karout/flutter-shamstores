import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import 'formatters.dart';

/// ما يخرج من التطبيق: هاتف، وواتساب، وتطبيق ملاحة.
class Launch {
  static Future<bool> call(String phone) => _open(Uri(scheme: 'tel', path: phone.replaceAll(' ', '')));

  static Future<bool> whatsApp(String phone) => _open(Uri.https('wa.me', '/${whatsAppNumber(phone)}'));

  static Future<bool> navigate(LatLng to) => _open(Uri.https('www.google.com', '/maps/dir/', {
        'api': '1',
        'destination': '${to.latitude},${to.longitude}',
        'travelmode': 'driving',
      }));

  /// حين لا نقطة على الخريطة: يُبحث عن العنوان المكتوب
  static Future<bool> searchMap(String address) =>
      _open(Uri.https('www.google.com', '/maps/search/', {'api': '1', 'query': address}));

  static Future<bool> _open(Uri uri) async {
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }
}
