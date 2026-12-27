import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../models/order_model.dart';
import '../services/route_service.dart';
import '../utils/constants.dart';
import '../utils/geo.dart';

extension OrderPlaces on DeliveryOrder {
  LatLng? get pickupPoint => hasPickupPoint ? LatLng(restaurantLat!, restaurantLng!) : null;
  LatLng? get dropPoint => hasDropPoint ? LatLng(deliveryLat!, deliveryLng!) : null;

  /// وجهة السائق الآن
  LatLng? get target => stage == TripStage.toCustomer ? dropPoint : pickupPoint;
}

/// الطريق الفعلي قبل القبول: من المحل إلى الزبون، ومن السائق إلى وجهته.
/// و`null` ما لم يُحسب بعد أو ينقص موقع، فتُعرض المسافة المستقيمة.
class OrderRoute extends StatefulWidget {
  final DeliveryOrder? order;

  /// بلا موقعه لا يُحسب الطريق إليه
  final LatLng? driver;
  final Widget Function(BuildContext context, DrivingRoute? route, DrivingRoute? approach) builder;

  const OrderRoute({super.key, required this.order, required this.builder, this.driver});

  @override
  State<OrderRoute> createState() => _OrderRouteState();
}

class _OrderRouteState extends State<OrderRoute> {
  DrivingRoute? _route, _approach;
  (LatLng, LatLng)? _ends, _approachEnds;

  @override
  void initState() {
    super.initState();
    _load();
    _loadApproach();
  }

  @override
  void didUpdateWidget(OrderRoute oldWidget) {
    super.didUpdateWidget(oldWidget);
    _load();
    _loadApproach();
  }

  /// موضعه يتغيّر كل ثانية: لا يُعاد الحساب حتى يبتعد نصف كيلومتر
  Future<void> _loadApproach() async {
    final me = widget.driver, target = widget.order?.target;
    final last = _approachEnds;
    if (me == null || target == null || widget.order!.stage == TripStage.done) return;
    if (last != null && last.$2 == target && distanceMeters(last.$1, me) < 500) return;
    if (last?.$2 != target) _approach = null;
    final ends = _approachEnds = (me, target);
    final route = await context.read<RouteService>().between(me, target);
    if (mounted && _approachEnds == ends && route != null) setState(() => _approach = route);
  }

  Future<void> _load() async {
    final from = widget.order?.pickupPoint, to = widget.order?.dropPoint;
    final ends = from == null || to == null ? null : (from, to);
    if (ends == _ends) return;
    _ends = ends;
    _route = null;
    if (ends == null) return;
    final route = await context.read<RouteService>().between(ends.$1, ends.$2);
    if (mounted && _ends == ends && route != null) setState(() => _route = route);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _route, _approach);
}

/// الرحلة رسماً بألوان الخريطة نفسها: أنت، ثم المحل، ثم الزبون.
///
/// ما قبل المحل متقطّع لأن أجرته غير محسوبة، وما بعده خطٌّ كامل.
class TripStrip extends StatelessWidget {
  final DeliveryOrder order;
  final LatLng? driver;
  final DrivingRoute? route;
  final DrivingRoute? approach;

  /// فوق خلفيةٍ داكنة
  final bool light;

  const TripStrip({super.key, required this.order, this.driver, this.route, this.approach, this.light = false});

  @override
  Widget build(BuildContext context) {
    final pickup = order.pickupPoint, drop = order.dropPoint;
    final carrying = order.stage == TripStage.toCustomer;
    final showDriver = driver != null && order.stage != TripStage.done;
    double? between(LatLng? a, LatLng? b) => a == null || b == null ? null : distanceMeters(a, b);

    final toPickup = approach?.distanceMeters ?? between(driver, pickup);
    final delivery =
        carrying ? approach?.distanceMeters ?? between(driver, drop) : route?.distanceMeters ?? between(pickup, drop);
    final time = carrying ? approach?.durationSeconds : route?.durationSeconds;
    String label(double? meters) => meters == null ? 'بلا موقع' : formatDistance(meters);
    final trip = [label(delivery), if (time != null) formatDuration(time)].join('، ');

    // أطوال الخطين بنسبة المسافتين، ولا يختفي القصير
    final share = toPickup == null || delivery == null || toPickup + delivery == 0
        ? 0.4
        : (toPickup / (toPickup + delivery)).clamp(0.34, 0.6);

    final nodes = <Widget>[
      if (showDriver) _node(context, 'أنت', Icons.navigation_rounded, Colors.white, AppColors.ink, AppColors.ink),
      if (showDriver && !carrying)
        Expanded(flex: (share * 100).round(), child: _segment(context, label(toPickup), dashed: true)),
      if (!carrying || !showDriver)
        _node(context, 'المحل', Icons.storefront_rounded, light ? AppColors.inkSoft : AppColors.ink, AppColors.go,
            light ? AppColors.go : AppColors.ink),
      Expanded(flex: 100 - (share * 100).round(), child: _segment(context, trip)),
      _node(context, 'الزبون', Icons.person_rounded, AppColors.go, AppColors.ink, AppColors.ink),
    ];
    return Semantics(
      label: [
        if (showDriver && !carrying) 'منك إلى المحل ${label(toPickup)}',
        carrying ? 'منك إلى الزبون $trip' : 'من المحل إلى الزبون $trip',
      ].join('، '),
      excludeSemantics: true,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: nodes),
    );
  }

  Widget _node(BuildContext context, String label, IconData icon, Color fill, Color glyph, Color edge) => SizedBox(
        width: 46,
        child: Column(children: [
          const SizedBox(height: 4),
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: fill, shape: BoxShape.circle, border: Border.all(color: edge, width: 2)),
            child: Icon(icon, size: 21, color: glyph),
          ),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(label,
                style: TextStyle(fontSize: 12, height: 1.4, color: light ? Colors.white70 : AppColors.muted)),
          ),
        ]),
      );

  Widget _segment(BuildContext context, String label, {bool dashed = false}) {
    final still = MediaQuery.disableAnimationsOf(context);
    final color = light ? Colors.white : AppColors.ink;
    return Column(children: [
      SizedBox(
        height: 19,
        child: FittedBox(
          alignment: Alignment.topCenter,
          fit: BoxFit.scaleDown,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(label,
                style: TextStyle(
                    fontSize: 13,
                    height: 1.2,
                    fontWeight: dashed ? FontWeight.w600 : FontWeight.w700,
                    color: dashed ? (light ? Colors.white70 : AppColors.muted) : color)),
          ),
        ),
      ),
      // الطريق يُرسم مرّةً حين تصل البطاقة
      TweenAnimationBuilder<double>(
        tween: Tween(begin: still ? 1 : 0, end: 1),
        duration: const Duration(milliseconds: 700),
        curve: Curves.easeOutCubic,
        builder: (context, t, _) => CustomPaint(
          size: const Size(double.infinity, 10),
          painter: _RoadPainter(
            t,
            dashed: dashed,
            light: light,
            rtl: Directionality.of(context) == TextDirection.rtl,
          ),
        ),
      ),
    ]);
  }
}

class _RoadPainter extends CustomPainter {
  final double t;
  final bool dashed;
  final bool light;
  final bool rtl;

  const _RoadPainter(this.t, {required this.dashed, required this.light, required this.rtl});

  @override
  void paint(Canvas canvas, Size size) {
    if (rtl) {
      canvas
        ..translate(size.width, 0)
        ..scale(-1, 1);
    }
    final y = size.height / 2, end = size.width * t;
    if (dashed) {
      final paint = Paint()
        ..color = light ? Colors.white54 : AppColors.muted.withValues(alpha: 0.6)
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round;
      for (var x = 5.0; x < end - 3; x += 10) {
        canvas.drawLine(Offset(x, y), Offset(math.min(x + 3, end), y), paint);
      }
      return;
    }
    void line(double width, Color color) => canvas.drawLine(
        Offset(0, y),
        Offset(end, y),
        Paint()
          ..color = color
          ..strokeWidth = width);
    line(9, light ? AppColors.inkSoft : AppColors.ink);
    line(4, AppColors.go);
  }

  @override
  bool shouldRepaint(_RoadPainter old) => old.t != t || old.dashed != dashed || old.light != light || old.rtl != rtl;
}
