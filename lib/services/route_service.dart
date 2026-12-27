import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show IconData, Icons;
import 'package:latlong2/latlong.dart';

import '../utils/geo.dart';

/// منعطفٌ على الطريق
class RouteStep {
  /// بُعده بالمتر عن بداية المسار
  final double at;
  final String type;
  final String modifier;
  final String street;

  const RouteStep({required this.at, required this.type, this.modifier = '', this.street = ''});

  String get instruction {
    final onto = street.isEmpty ? '' : ' إلى $street';
    if (type == 'arrive') return 'تصل إلى وجهتك';
    if (type == 'roundabout' || type == 'rotary') return 'ادخل الدوّار ثم اخرج$onto';
    return switch (modifier) {
      'uturn' => 'استدر للخلف$onto',
      'sharp right' => 'انعطف يميناً بحدّة$onto',
      'right' => 'انعطف يميناً$onto',
      'slight right' => 'الزم اليمين$onto',
      'sharp left' => 'انعطف يساراً بحدّة$onto',
      'left' => 'انعطف يساراً$onto',
      'slight left' => 'الزم اليسار$onto',
      _ => 'تابع مستقيماً$onto',
    };
  }

  IconData get icon {
    if (type == 'arrive') return Icons.flag_rounded;
    if (type == 'roundabout' || type == 'rotary') return Icons.roundabout_right_rounded;
    return switch (modifier) {
      'uturn' => Icons.u_turn_left_rounded,
      'sharp right' => Icons.turn_sharp_right_rounded,
      'right' => Icons.turn_right_rounded,
      'slight right' => Icons.turn_slight_right_rounded,
      'sharp left' => Icons.turn_sharp_left_rounded,
      'left' => Icons.turn_left_rounded,
      'slight left' => Icons.turn_slight_left_rounded,
      _ => Icons.straight_rounded,
    };
  }
}

class RouteProgress {
  final double remainingMeters;
  final double remainingSeconds;
  final RouteStep? next;
  final double metersToNext;
  final bool offRoute;

  const RouteProgress({
    required this.remainingMeters,
    required this.remainingSeconds,
    this.next,
    this.metersToNext = 0,
    this.offRoute = false,
  });
}

class DrivingRoute {
  final List<LatLng> points;
  final double distanceMeters;
  final double durationSeconds;
  final List<RouteStep> steps;

  const DrivingRoute({
    required this.points,
    required this.distanceMeters,
    required this.durationSeconds,
    this.steps = const [],
  });

  /// ستون متراً: أوسع من خطأ GPS بين الأبنية، وأضيق من شارعٍ موازٍ
  static const offRouteMeters = 60.0;

  RouteProgress progress(LatLng driver) {
    final at = projectOnPath(driver, points);
    final remaining = (distanceMeters - at.along).clamp(0.0, distanceMeters);
    RouteStep? next;
    for (final step in steps) {
      if (step.at > at.along + 8) {
        next = step;
        break;
      }
    }
    return RouteProgress(
      remainingMeters: remaining,
      remainingSeconds: distanceMeters == 0 ? 0 : durationSeconds * remaining / distanceMeters,
      next: next,
      metersToNext: next == null ? 0 : next.at - at.along,
      offRoute: at.off > offRouteMeters,
    );
  }

  static DrivingRoute? fromOsrm(Object? body) {
    final routes = body is Map ? body['routes'] as List? : null;
    if (routes == null || routes.isEmpty) return null;
    final route = routes.first as Map;
    final raw = (route['geometry'] as Map?)?['coordinates'] as List? ?? const [];
    // GeoJSON يكتب [طول، عرض]
    final points = [
      for (final p in raw.whereType<List>()) LatLng((p[1] as num).toDouble(), (p[0] as num).toDouble()),
    ];
    if (points.length < 2) return null;

    final steps = <RouteStep>[];
    var at = 0.0;
    for (final leg in route['legs'] as List? ?? const []) {
      for (final step in (leg as Map)['steps'] as List? ?? const []) {
        final maneuver = (step as Map)['maneuver'] as Map? ?? const {};
        final type = '${maneuver['type'] ?? ''}';
        if (type != 'depart') {
          steps.add(RouteStep(
            at: at,
            type: type,
            modifier: '${maneuver['modifier'] ?? ''}',
            street: '${step['name'] ?? ''}',
          ));
        }
        at += (step['distance'] as num?)?.toDouble() ?? 0;
      }
    }
    return DrivingRoute(
      points: points,
      distanceMeters: (route['distance'] as num?)?.toDouble() ?? 0,
      durationSeconds: (route['duration'] as num?)?.toDouble() ?? 0,
      steps: steps,
    );
  }
}

/// حساب المسار عبر OSRM — مفتوحٌ بلا مفتاح.
///
/// ⚠️ الخادم الافتراضي تجريبي بلا ضمان. للإنتاج يُستضاف OSRM ويُضبط
/// `ROUTING_BASE_URL`. والفشل هنا ليس عطلاً: تعرض الخريطة الاتجاه والمسافة
/// المستقيمة وتكمل.
class RouteService {
  static const _baseUrl =
      String.fromEnvironment('ROUTING_BASE_URL', defaultValue: 'https://router.project-osrm.org');

  final Dio _dio;

  RouteService([Dio? dio])
      : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 10),
            ));

  final Map<(LatLng, LatLng), Future<DrivingRoute?>> _between = {};

  /// طريق المحل إلى الزبون ثابت، وتطلبه البطاقة والخريطة والتفاصيل معاً:
  /// يُحسب مرّةً واحدة. والفشل لا يُحفظ.
  Future<DrivingRoute?> between(LatLng from, LatLng to) {
    final key = (from, to);
    if (_between.length > 30 && !_between.containsKey(key)) _between.remove(_between.keys.first);
    return _between[key] ??= fetch(from, to).then((route) {
      if (route == null) _between.remove(key);
      return route;
    });
  }

  Future<DrivingRoute?> fetch(LatLng from, LatLng to) async {
    try {
      final res = await _dio.get<dynamic>(
        '$_baseUrl/route/v1/driving/${from.longitude},${from.latitude};${to.longitude},${to.latitude}',
        queryParameters: const {'overview': 'full', 'geometries': 'geojson', 'steps': 'true'},
      );
      return DrivingRoute.fromOsrm(res.data);
    } catch (e) {
      debugPrint('route failed: ${e.runtimeType}');
      return null;
    }
  }
}
