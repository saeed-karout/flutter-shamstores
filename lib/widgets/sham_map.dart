import 'dart:async';
import 'dart:convert';
import 'dart:math' show Point;
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart' as geo;
import 'package:maplibre_gl/maplibre_gl.dart';

import '../utils/constants.dart';
import '../utils/geo.dart';

enum PinKind { store, customer }

@immutable
class MapPin {
  final String id;
  final geo.LatLng at;
  final PinKind kind;
  final String label;

  const MapPin({required this.id, required this.at, required this.kind, required this.label});

  @override
  bool operator ==(Object other) =>
      other is MapPin && other.id == id && other.at == at && other.kind == kind && other.label == label;

  @override
  int get hashCode => Object.hash(id, at, kind, label);
}

/// خريطة متجهية (MapLibre) ترسمها بطاقة الرسوم: تدور وتميل وتكبَّر بلا
/// انتظار صور، وأسماء شوارعها بالعربية أولاً.
///
/// البيانات من OpenStreetMap عبر OpenFreeMap — بلا مفتاح ولا بطاقة مصرفية.
/// وإن حُجب مصدرها في شبكة السائق تنتقل وحدها إلى بلاطات OSM.
class ShamMap extends StatefulWidget {
  final List<MapPin> pins;
  final ValueListenable<geo.LatLng?>? driver;
  final List<geo.LatLng> route;

  /// ما تغطّيه الألواح من الخريطة — الإطار يُحسب للجزء الظاهر
  final EdgeInsets padding;

  /// الكاميرا تلحق السائق مائلةً باتجاه سيره
  final bool follow;
  final VoidCallback? onUserMove;
  final ValueChanged<String>? onPinTap;
  final bool interactive;

  const ShamMap({
    super.key,
    this.pins = const [],
    this.driver,
    this.route = const [],
    this.padding = EdgeInsets.zero,
    this.follow = false,
    this.onUserMove,
    this.onPinTap,
    this.interactive = true,
  });

  /// الاختبارات بلا محرّك خرائط
  @visibleForTesting
  static bool disabled = false;

  @override
  State<ShamMap> createState() => ShamMapState();
}

class ShamMapState extends State<ShamMap> with SingleTickerProviderStateMixin {
  static const _damascus = LatLng(33.5138, 36.2765);
  static Future<String>? _styleFuture;

  MapLibreMapController? _map;
  String? _style;
  bool _ready = false;
  final Set<String> _images = {};

  // يُنشأ في initState لا عند أول استعمال: خريطةٌ أُغلقت قبل أن يتحرّك
  // السائق كانت تُنشئه داخل dispose فينهار
  late final AnimationController _glide;
  geo.LatLng? _from, _to, _shown;
  double _heading = 0;
  bool _moved = false;
  int _lastFrame = 0;

  @override
  void initState() {
    super.initState();
    _glide = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..addListener(_onGlide);
    if (ShamMap.disabled) return;
    widget.driver?.addListener(_onDriver);
    // على شبكةٍ متوقّفة يُعرض النمط المضمَّن وما حُفظ من الخريطة، لا فراغ
    (_styleFuture ??= _resolveStyle()
            .timeout(const Duration(seconds: 6), onTimeout: () => rootBundle.loadString('assets/map/style.json')))
        .then((style) {
      if (mounted) setState(() => _style = style);
    });
  }

  static Future<String> _resolveStyle() async {
    if (AppConfig.mapStyleUrl.isNotEmpty) return AppConfig.mapStyleUrl;
    final dio = Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 5), receiveTimeout: const Duration(seconds: 5)));
    Future<bool> reachable(String url) async {
      try {
        await dio.get<dynamic>(url, options: Options(responseType: ResponseType.bytes));
        return true;
      } on DioException {
        return false;
      }
    }

    if (!await reachable('https://tiles.openfreemap.org/planet') &&
        await reachable('https://tile.openstreetmap.org/0/0/0.png')) {
      return jsonEncode({
        'version': 8,
        'sources': {
          'osm': {
            'type': 'raster',
            'tiles': ['https://tile.openstreetmap.org/{z}/{x}/{y}.png'],
            'tileSize': 256,
            'maxzoom': 19,
            'attribution': '© OpenStreetMap contributors',
          },
        },
        'layers': [
          {'id': 'osm', 'type': 'raster', 'source': 'osm'},
        ],
      });
    }
    return rootBundle.loadString('assets/map/style.json');
  }

  @override
  void didUpdateWidget(ShamMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (ShamMap.disabled) return;
    if (oldWidget.driver != widget.driver) {
      oldWidget.driver?.removeListener(_onDriver);
      widget.driver?.addListener(_onDriver);
    }
    if (!_ready) return;
    final pinsChanged = !listEquals(oldWidget.pins, widget.pins);
    final routeChanged = !identical(oldWidget.route, widget.route);
    final framed = oldWidget.padding != widget.padding;
    if (pinsChanged) _syncPins();
    if (routeChanged) _syncRoute();
    if (widget.follow) {
      if (!oldWidget.follow || routeChanged) _followDriver();
    } else if (pinsChanged || framed || oldWidget.follow || (routeChanged && oldWidget.route.isEmpty)) {
      showAll();
    }
  }

  @override
  void dispose() {
    widget.driver?.removeListener(_onDriver);
    _glide.dispose();
    super.dispose();
  }

  // ─── الطبقات ───

  Future<void> _onStyleLoaded() async {
    final map = _map;
    if (map == null) return;
    _images.clear();
    try {
      final empty = _collection(const []);
      await map.addGeoJsonSource('sham-route', empty);
      await map.addGeoJsonSource('sham-pins', empty);
      await map.addGeoJsonSource('sham-driver', empty);
      // حاشيةٌ داكنة ولبٌّ ليموني: يُرى فوق شوارع بيضاء وتحت شمسٍ قوية
      await map.addLineLayer(
          'sham-route', 'sham-route-case', const LineLayerProperties(lineColor: '#0F2921', lineWidth: 11, lineCap: 'round', lineJoin: 'round'),
          enableInteraction: false);
      await map.addLineLayer(
          'sham-route', 'sham-route-core', const LineLayerProperties(lineColor: '#C8E235', lineWidth: 5.5, lineCap: 'round', lineJoin: 'round'),
          enableInteraction: false);
      final scale = kIsWeb ? 1 / _dpr : 1.0;
      await map.addSymbolLayer(
          'sham-pins',
          'sham-pins',
          SymbolLayerProperties(
              iconImage: ['get', 'image'], iconAnchor: 'bottom', iconAllowOverlap: true, iconSize: scale));
      await map.addImage('sham-driver', await _drawDriver());
      await map.addSymbolLayer(
          'sham-driver',
          'sham-driver',
          SymbolLayerProperties(
              iconImage: 'sham-driver',
              iconAllowOverlap: true,
              iconIgnorePlacement: true,
              iconRotate: ['get', 'heading'],
              iconRotationAlignment: 'map',
              iconSize: scale),
          enableInteraction: false);
    } catch (e) {
      debugPrint('map layers: $e');
      return;
    }
    if (!mounted) return;
    _ready = true;
    await _syncPins();
    await _syncRoute();
    _onDriver();
    widget.follow ? _followDriver() : showAll(animate: false);
  }

  static Map<String, dynamic> _collection(List<Map<String, dynamic>> features) =>
      {'type': 'FeatureCollection', 'features': features};

  static Map<String, dynamic> _point(geo.LatLng at, Map<String, dynamic> properties) => {
        'type': 'Feature',
        'id': properties['id'],
        'properties': properties,
        'geometry': {
          'type': 'Point',
          'coordinates': [at.longitude, at.latitude],
        },
      };

  Future<void> _syncPins() async {
    final map = _map!;
    final pins = widget.pins;
    for (final pin in pins) {
      final name = '${pin.kind.name}:${pin.label}';
      if (_images.add(name)) await map.addImage(name, await _drawPin(pin));
    }
    if (!mounted || !identical(pins, widget.pins)) return;
    await map.setGeoJsonSource(
        'sham-pins',
        _collection([
          for (final pin in pins) _point(pin.at, {'id': pin.id, 'image': '${pin.kind.name}:${pin.label}'}),
        ]));
  }

  Future<void> _syncRoute() async {
    final route = widget.route;
    await _map!.setGeoJsonSource(
        'sham-route',
        _collection([
          if (route.length > 1)
            {
              'type': 'Feature',
              'properties': <String, dynamic>{},
              'geometry': {
                'type': 'LineString',
                'coordinates': [
                  for (final p in route) [p.longitude, p.latitude],
                ],
              },
            },
        ]));
  }

  // ─── السائق ───

  /// ينزلق بين القراءتين بدل أن يقفز
  void _onDriver() {
    final next = widget.driver?.value;
    if (next == null || !_ready) return;
    final current = _shown;
    if (current == null || distanceMeters(current, next) > 400) {
      _shown = _to = next;
      _pushDriver();
      if (!widget.follow && current == null) showAll();
    } else if (distanceMeters(current, next) > 1.5) {
      if (distanceMeters(current, next) > 5) {
        _heading = bearing(current, next);
        _moved = true;
      }
      _from = current;
      _to = next;
      _glide.forward(from: 0);
    }
    if (widget.follow) _followDriver();
  }

  void _onGlide() {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastFrame < 50 && !_glide.isCompleted) return;
    _lastFrame = now;
    final t = Curves.easeInOut.transform(_glide.value);
    _shown = geo.LatLng(
      ui.lerpDouble(_from!.latitude, _to!.latitude, t)!,
      ui.lerpDouble(_from!.longitude, _to!.longitude, t)!,
    );
    _pushDriver();
  }

  void _pushDriver() {
    if (!_ready || _shown == null) return;
    _map!.setGeoJsonSource(
        'sham-driver',
        _collection([
          _point(_shown!, {'id': 'driver', 'heading': _heading}),
        ]));
  }

  // ─── الكاميرا ───

  void _followDriver() {
    final at = _to ?? widget.driver?.value;
    if (at == null || _map == null) return;
    // لم يتحرّك بعد: تُوجَّه الخريطة مع بداية الطريق لا نحو الشمال
    final route = widget.route;
    if (!_moved && route.length > 1) {
      final start = projectOnPath(at, route).segment;
      _heading = bearing(route[start], route[start + 1]);
      _pushDriver();
    }
    // نقطةُ النظر أمام السائق: ما سيأتي أهمّ ممّا مضى
    final ahead = const geo.Distance().offset(at, 90, _heading);
    _map!.animateCamera(
      CameraUpdate.newCameraPosition(CameraPosition(
          target: LatLng(ahead.latitude, ahead.longitude), zoom: 16.6, tilt: 52, bearing: _heading)),
      duration: const Duration(milliseconds: 900),
    );
  }

  /// يضمّ كل النقاط في الجزء الظاهر من الخريطة
  Future<void> showAll({bool animate = true}) async {
    final map = _map;
    if (map == null || !_ready) return;
    final driver = widget.driver?.value;
    final points = [...widget.pins.map((p) => p.at), if (driver != null) driver, ...widget.route];
    if (points.isEmpty) return;

    var south = points.first.latitude, north = south, west = points.first.longitude, east = west;
    for (final p in points) {
      if (p.latitude < south) south = p.latitude;
      if (p.latitude > north) north = p.latitude;
      if (p.longitude < west) west = p.longitude;
      if (p.longitude > east) east = p.longitude;
    }
    // نقطةٌ واحدة أو نقاطٌ متلاصقة: لا يُكبَّر إلى باب البيت
    const minSpan = 0.006;
    final padLat = ((minSpan - (north - south)) / 2).clamp(0.0, minSpan);
    final padLng = ((minSpan - (east - west)) / 2).clamp(0.0, minSpan);
    final update = CameraUpdate.newLatLngBounds(
      LatLngBounds(
          southwest: LatLng(south - padLat, west - padLng), northeast: LatLng(north + padLat, east + padLng)),
      left: widget.padding.left + 44,
      right: widget.padding.right + 44,
      top: widget.padding.top + 64,
      bottom: widget.padding.bottom + 28,
    );
    animate
        ? await map.animateCamera(update, duration: const Duration(milliseconds: 650))
        : await map.moveCamera(update);
  }

  // ─── الرسم ───

  double get _dpr => MediaQuery.devicePixelRatioOf(context);

  static Future<Uint8List> _png(double width, double height, double dpr, void Function(Canvas) draw) async {
    final recorder = ui.PictureRecorder();
    draw(Canvas(recorder)..scale(dpr));
    final image = await recorder.endRecording().toImage((width * dpr).ceil(), (height * dpr).ceil());
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  }

  /// لوحةٌ صغيرة بنصٍّ وأيقونة. يرسمها Flutter لا محرّك الخرائط ليتّصل
  /// الحرف العربي كما في بقية التطبيق.
  Future<Uint8List> _drawPin(MapPin pin) {
    final store = pin.kind == PinKind.store;
    final icon = store ? Icons.storefront_rounded : Icons.person_rounded;
    final foreground = store ? AppColors.go : AppColors.ink;
    final glyph = TextPainter(
      text: TextSpan(
          text: String.fromCharCode(icon.codePoint),
          style: TextStyle(fontFamily: icon.fontFamily, package: icon.fontPackage, fontSize: 17, color: foreground)),
      textDirection: TextDirection.ltr,
    )..layout();
    final text = TextPainter(
      text: TextSpan(
          text: pin.label,
          style: TextStyle(
              fontFamily: 'Cairo', fontSize: 12.5, height: 1.3, fontWeight: FontWeight.w700, color: store ? Colors.white : AppColors.ink)),
      textDirection: TextDirection.rtl,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: 120);

    const height = 32.0, tail = 8.0, margin = 5.0;
    final width = glyph.width + text.width + 26;
    return _png(width + margin * 2, height + tail + margin * 2, _dpr, (canvas) {
      canvas.translate(margin, margin);
      final shape = Path()
        ..addRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, width, height), const Radius.circular(12)))
        ..moveTo(width / 2 - 7, height - 1)
        ..lineTo(width / 2, height + tail)
        ..lineTo(width / 2 + 7, height - 1)
        ..close();
      canvas
        ..drawShadow(shape, Colors.black, 3, false)
        ..drawPath(shape, Paint()..color = store ? AppColors.ink : AppColors.go);
      if (!store) {
        canvas.drawPath(
            shape,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.6
              ..color = AppColors.ink);
      }
      glyph.paint(canvas, Offset(width - glyph.width - 9, (height - glyph.height) / 2));
      text.paint(canvas, Offset(9, (height - text.height) / 2));
    });
  }

  Future<Uint8List> _drawDriver() => _png(48, 48, _dpr, (canvas) {
        const center = Offset(24, 24);
        canvas
          ..drawCircle(center, 22, Paint()..color = AppColors.ink.withValues(alpha: 0.16))
          ..drawCircle(center, 17, Paint()..color = Colors.white)
          ..drawCircle(center, 14, Paint()..color = AppColors.ink)
          ..drawPath(
              Path()
                ..moveTo(24, 14)
                ..lineTo(31, 31)
                ..lineTo(24, 27.5)
                ..lineTo(17, 31)
                ..close(),
              Paint()..color = AppColors.go);
      });

  @override
  Widget build(BuildContext context) {
    final style = _style;
    if (ShamMap.disabled || style == null) return const ColoredBox(color: Color(0xFFE7ECE4));
    return Listener(
      onPointerDown: widget.onUserMove == null ? null : (_) => widget.onUserMove!(),
      child: MapLibreMap(
        styleString: style,
        initialCameraPosition: const CameraPosition(target: _damascus, zoom: 12.2),
        onMapCreated: (controller) {
          _map = controller;
          controller.onFeatureTapped.add((point, coordinates, id, layerId, annotation) {
            if (layerId == 'sham-pins') widget.onPinTap?.call(id);
          });
        },
        onStyleLoadedCallback: _onStyleLoaded,
        compassEnabled: false,
        scrollGesturesEnabled: widget.interactive,
        zoomGesturesEnabled: widget.interactive,
        rotateGesturesEnabled: widget.interactive,
        tiltGesturesEnabled: widget.interactive,
        attributionButtonPosition: AttributionButtonPosition.topLeft,
        attributionButtonMargins: Point(12, widget.padding.top + 6),
        foregroundLoadColor: const Color(0xFFE7ECE4),
      ),
    );
  }
}
