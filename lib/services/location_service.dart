import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../core/api_client.dart';
import '../utils/geo.dart';

enum LocationAccess { unknown, granted, denied, deniedForever, serviceOff }

class LocationService extends ChangeNotifier {
  final ApiClient api;

  LocationService(this.api);

  /// منفصلٌ عن إشعارات الخدمة: الموقع يتغيّر كل ثوانٍ، وإعادة بناء الشاشة
  /// كلّها معه تستنزف البطارية وتقطّع التمرير
  final ValueNotifier<Position?> position = ValueNotifier(null);

  LocationAccess _access = LocationAccess.unknown;
  bool _tracking = false;
  bool _disposed = false;
  StreamSubscription<Position>? _stream;
  Timer? _timer;
  bool _uploading = false;
  LatLng? _sent;
  DateTime? _sentAt;

  LocationAccess get access => _access;
  bool get isTracking => _tracking;
  LatLng? get latLng => _toLatLng(position.value);

  static LatLng? _toLatLng(Position? p) => p == null ? null : LatLng(p.latitude, p.longitude);

  /// بلا طلب إذن — لعرض الحالة. الإذن يُطلب حين يتصل السائق، لا عند فتح
  /// التطبيق قبل أن يعرف لماذا.
  Future<LocationAccess> check({bool request = false}) async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return _setAccess(LocationAccess.serviceOff);
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied && request) {
        permission = await Geolocator.requestPermission();
      }
      return _setAccess(switch (permission) {
        LocationPermission.always || LocationPermission.whileInUse => LocationAccess.granted,
        LocationPermission.deniedForever => LocationAccess.deniedForever,
        _ => LocationAccess.denied,
      });
    } catch (e) {
      debugPrint('location check failed: ${e.runtimeType}');
      return _setAccess(LocationAccess.unknown);
    }
  }

  LocationAccess _setAccess(LocationAccess value) {
    if (_access != value) {
      _access = value;
      notifyListeners();
    }
    return value;
  }

  Future<void> openSettings() => _access == LocationAccess.serviceOff
      ? Geolocator.openLocationSettings()
      : Geolocator.openAppSettings();

  Future<bool> start() async {
    if (_tracking) return true;
    if (await check(request: true) != LocationAccess.granted) return false;
    if (_tracking) return true;
    _tracking = true;
    notifyListeners();

    _stream = Geolocator.getPositionStream(locationSettings: _settings).listen(
      _onPosition,
      onError: (Object e) {
        debugPrint('position stream: ${e.runtimeType}');
        check();
      },
    );
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _upload());
    unawaited(locate());
    return true;
  }

  /// على أندرويد خدمةٌ أمامية بإشعارٍ دائم: بدونها يوقف النظام الموقع بعد
  /// دقائق من قفل الشاشة، فيتجمّد السائق على خريطة التاجر وهو يقود.
  static LocationSettings get _settings {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 8,
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'أنت متصل وتستقبل الطلبات',
          notificationText: 'موقعك ظاهر للمحل حتى تنهي نوبتك',
          notificationChannelName: 'الاتصال أثناء النوبة',
          notificationIcon: AndroidResource(name: 'logo', defType: 'mipmap'),
          enableWakeLock: true,
          setOngoing: true,
        ),
      );
    }
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      return AppleSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 8,
        activityType: ActivityType.automotiveNavigation,
        pauseLocationUpdatesAutomatically: false,
        allowBackgroundLocationUpdates: true,
        showBackgroundLocationIndicator: true,
      );
    }
    return const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 8);
  }

  void _onPosition(Position p) {
    // قراءةٌ بخطأ مئات الأمتار تقفز بالسائق إلى حيٍّ آخر
    if (p.accuracy > 120 && position.value != null) return;
    position.value = p;
    if (_sent == null) _upload();
  }

  Future<void> locate() async {
    if (_access != LocationAccess.granted && await check() != LocationAccess.granted) return;
    try {
      _onPosition(await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 12),
      ));
    } catch (e) {
      debugPrint('locate failed: ${e.runtimeType}');
    }
  }

  /// يُرفع حين يتحرّك السائق، ومرّةً في الدقيقة إن وقف — ليعرف المحل أنه
  /// ما زال متصلاً. الواقف عند إشارةٍ لا يحتاج أربعة نداءات في الدقيقة.
  @visibleForTesting
  static bool shouldUpload(LatLng now, LatLng? sent, Duration? since) =>
      sent == null || since == null || since >= const Duration(seconds: 60) || distanceMeters(now, sent) >= 15;

  Future<void> _upload() async {
    final p = position.value;
    final now = latLng;
    if (p == null || now == null || _uploading || !api.isAuthenticated) return;
    final since = _sentAt == null ? null : DateTime.now().difference(_sentAt!);
    if (!shouldUpload(now, _sent, since)) return;
    _uploading = true;
    try {
      await api.patch('/delivery/driver/location', data: {'lat': p.latitude, 'lng': p.longitude});
      _sent = now;
      _sentAt = DateTime.now();
    } catch (e) {
      debugPrint('location upload: $e');
    } finally {
      _uploading = false;
    }
  }

  Future<void> stop() async {
    if (_disposed) return;
    _tracking = false;
    _timer?.cancel();
    _timer = null;
    _sent = null;
    _sentAt = null;
    final stream = _stream;
    _stream = null;
    notifyListeners();
    await stream?.cancel();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _stream?.cancel();
    position.dispose();
    super.dispose();
  }
}
