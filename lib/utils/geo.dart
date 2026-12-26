import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

const _earthRadius = 6371000.0;
double _rad(double degrees) => degrees * math.pi / 180;

/// المسافة بالمتر — هافرساين
double distanceMeters(LatLng a, LatLng b) {
  final dLat = _rad(b.latitude - a.latitude);
  final dLng = _rad(b.longitude - a.longitude);
  final h = math.pow(math.sin(dLat / 2), 2) +
      math.pow(math.sin(dLng / 2), 2) * math.cos(_rad(a.latitude)) * math.cos(_rad(b.latitude));
  return 2 * _earthRadius * math.asin(math.min(1, math.sqrt(h)));
}

/// اتجاه السير من الشمال بالدرجات
double bearing(LatLng a, LatLng b) {
  final dLng = _rad(b.longitude - a.longitude);
  final lat1 = _rad(a.latitude), lat2 = _rad(b.latitude);
  final y = math.sin(dLng) * math.cos(lat2);
  final x = math.cos(lat1) * math.sin(lat2) - math.sin(lat1) * math.cos(lat2) * math.cos(dLng);
  return (math.atan2(y, x) * 180 / math.pi + 360) % 360;
}

String formatDistance(double meters) {
  if (meters < 1000) return '${(meters / 10).round() * 10} م';
  return '${(meters / 1000).toStringAsFixed(1)} كم';
}

String formatDuration(double seconds) {
  final minutes = (seconds / 60).round();
  if (minutes < 1) return 'أقل من دقيقة';
  if (minutes < 60) return '$minutes د';
  final rest = minutes % 60;
  return rest == 0 ? '${minutes ~/ 60} س' : '${minutes ~/ 60} س $rest د';
}

/// أقرب نقطة على مسار: كم قُطع منه، وكم يبعد عنه السائق
({double along, double off, int segment}) projectOnPath(LatLng point, List<LatLng> path) {
  var best = (along: 0.0, off: double.infinity, segment: 0);
  var travelled = 0.0;
  final kx = math.cos(_rad(point.latitude)) * _rad(1) * _earthRadius;
  final ky = _rad(1) * _earthRadius;
  for (var i = 0; i < path.length - 1; i++) {
    // مستوٍ محلّي: القطع قصيرة، والخطأ أقلّ من دقّة GPS
    final ax = (path[i].longitude - point.longitude) * kx, ay = (path[i].latitude - point.latitude) * ky;
    final bx = (path[i + 1].longitude - point.longitude) * kx, by = (path[i + 1].latitude - point.latitude) * ky;
    final dx = bx - ax, dy = by - ay;
    final length = math.sqrt(dx * dx + dy * dy);
    final t = length == 0 ? 0.0 : (-(ax * dx + ay * dy) / (length * length)).clamp(0.0, 1.0);
    final px = ax + t * dx, py = ay + t * dy;
    final off = math.sqrt(px * px + py * py);
    if (off < best.off) best = (along: travelled + t * length, off: off, segment: i);
    travelled += length;
  }
  return best;
}
