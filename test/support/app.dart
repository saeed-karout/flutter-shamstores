import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator_platform_interface/geolocator_platform_interface.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sham_delivery/core/api_client.dart';
import 'package:latlong2/latlong.dart';
import 'package:sham_delivery/main.dart';
import 'package:sham_delivery/services/route_service.dart';
import 'package:sham_delivery/services/socket_service.dart';
import 'package:sham_delivery/widgets/sham_map.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_server.dart';

class FakeGeolocator extends GeolocatorPlatform with MockPlatformInterfaceMixin {
  double lat = 33.5215, lng = 36.2660;
  LocationPermission permission = LocationPermission.whileInUse;
  final _stream = StreamController<Position>.broadcast();

  Position get _position => Position(
      latitude: lat,
      longitude: lng,
      timestamp: DateTime.now(),
      accuracy: 6,
      altitude: 0,
      altitudeAccuracy: 1,
      heading: 0,
      headingAccuracy: 1,
      speed: 8,
      speedAccuracy: 1);

  void moveTo(double lat, double lng) {
    this
      ..lat = lat
      ..lng = lng;
    _stream.add(_position);
  }

  @override
  Future<bool> isLocationServiceEnabled() async => true;
  @override
  Future<LocationPermission> checkPermission() async => permission;
  @override
  Future<LocationPermission> requestPermission() async => permission;
  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) async => _position;
  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) => _stream.stream;
}

class _QuietSocket extends SocketService {
  @override
  void connect(String token) {}
}

class _NoRoutes extends RouteService {
  @override
  Future<DrivingRoute?> fetch(LatLng from, LatLng to) async => null;
}

class TestApp {
  final FakeServer server;
  final FakeGeolocator geo;
  final WidgetTester tester;

  TestApp._(this.tester, this.server, this.geo);

  /// التطبيق كاملاً: خدماته وشاشاته الحقيقية، وتحته خادم الذاكرة
  static Future<TestApp> start(WidgetTester tester, FakeServer server,
      {Size size = const Size(390, 844), double textScale = 1, bool keepStorage = false}) async {
    await initializeDateFormatting('ar');
    if (!keepStorage) {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
    }
    ShamMap.disabled = true;
    final geo = FakeGeolocator();
    GeolocatorPlatform.instance = geo;
    final messenger = tester.binding.defaultBinaryMessenger;
    for (final name in [
      'dev.fluttercommunity.plus/connectivity_status',
      'xyz.luan/audioplayers.global/events',
    ]) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null);
    }
    for (final name in ['xyz.luan/audioplayers.global', 'xyz.luan/audioplayers']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null);
    }
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final api = ApiClient(
        dio: Dio(BaseOptions(baseUrl: 'http://fake/api'))..httpClientAdapter = server, retryDelay: Duration.zero);
    await tester.pumpWidget(ShamDeliveryApp(api: api, socket: _QuietSocket.new, routes: _NoRoutes()));
    final app = TestApp._(tester, server, geo);
    await app.settle();
    return app;
  }

  /// لا `pumpAndSettle`: في الواجهة حركاتٌ لا تنتهي (الهيكل النابض)
  Future<void> settle([int ms = 1200]) async {
    for (var i = 0; i < ms ~/ 50; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> tap(Object target) async {
    final finder = target is Finder ? target : find.text(target as String);
    await tester.ensureVisible(finder.first);
    await settle(200);
    await tester.tap(finder.first);
    await settle();
  }

  Future<void> slide(String label) async {
    await tester.timedDrag(find.text(label), const Offset(-330, 0), const Duration(milliseconds: 300));
    await settle();
  }

  Future<void> login() async {
    await tester.enterText(find.byType(TextFormField).at(0), 'd1@test.local');
    await tester.enterText(find.byType(TextFormField).at(1), 'right');
    await tap('ادخل');
    await settle();
  }

  /// يُغلق التطبيق ومؤقّتاته قبل نهاية الاختبار
  Future<void> stop() async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 3));
  }
}
