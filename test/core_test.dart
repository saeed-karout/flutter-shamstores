import 'dart:async';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:sham_delivery/core/api_client.dart';
import 'package:sham_delivery/core/paged_list.dart';
import 'package:sham_delivery/core/session_store.dart';
import 'package:sham_delivery/services/auth_service.dart';
import 'package:sham_delivery/services/location_service.dart';
import 'package:sham_delivery/services/route_service.dart';
import 'package:sham_delivery/utils/formatters.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_server.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  group('الجلسة', () {
    test('مئة 401 معاً تُنهي الجلسة مرّةً واحدة', () async {
      final server = FakeServer()..revoked.add('d1');
      final api = server.client('d1');
      var ended = 0;
      api.onUnauthorized = () => ended++;
      await Future.wait([
        for (var i = 0; i < 100; i++) expectLater(api.get('/x'), throwsA(isA<ApiFailure>())),
      ]);
      expect(ended, 1);
      expect(api.isAuthenticated, isFalse);
    });

    test('401 متأخّر من جلسةٍ قديمة لا يُنهي الجديدة', () async {
      final server = FakeServer(maxDelayMs: 5)..revoked.add('old');
      final api = server.client('old');
      final late = api.get('/x').then((_) {}, onError: (Object _) {});
      await Future<void>.delayed(Duration.zero);
      api.token = 'new';
      await late;
      expect(api.token, 'new');
    });

    test('الرمز ينتقل من التخزين المكشوف إلى الآمن ويُمحى من القديم', () async {
      SharedPreferences.setMockInitialValues({'driver_token': 'secret-token'});
      expect((await const SessionStore().read()).token, 'secret-token');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys().where((k) => '${prefs.get(k)}'.contains('secret-token')), isEmpty);
    });

    test('الجلسة تعيش بعد إغلاق التطبيق وتموت بعد الخروج', () async {
      final server = FakeServer();
      final auth = AuthService(server.client('')..token = null);
      expect(await auth.login('d1@test.local', 'wrong'), isFalse);
      expect(auth.error, isNotEmpty);
      expect(await auth.login('d1@test.local', 'right'), isTrue);

      final again = AuthService(server.client('')..token = null);
      await again.restore();
      expect(again.isAuthenticated, isTrue);
      await again.logout();
      final after = AuthService(server.client('')..token = null);
      await after.restore();
      expect(after.isAuthenticated, isFalse);
    });

    test('القراءة تُعاد عند انقطاعٍ عابر، والكتابة لا', () async {
      final server = FakeServer();
      var drops = 2;
      server.failBefore = (_, __) => drops-- > 0;
      final api = server.client('d1');
      await api.get('/a');
      expect(server.count('GET /a'), 3);
      drops = 1;
      await expectLater(api.post('/b'), throwsA(isA<ApiFailure>()));
      expect(server.count('POST /b'), 1);
    });
  });

  group('الترقيم', () {
    test('طلبٌ جديد أزاح الصفحات: لا يتكرّر عنصر', () async {
      final data = [for (var i = 0; i < 6; i++) '$i'];
      final list = PagedList<String>(
        idOf: (e) => e,
        fetch: (p) async {
          final from = p as int? ?? 0;
          return PageResult(data.skip(from).take(3).toList(), next: from + 3 < data.length ? from + 3 : null);
        },
      );
      await list.refresh();
      data.insert(0, 'new');
      await list.loadMore();
      expect(list.items, ['0', '1', '2', '3', '4']);
    });

    test('صفحةٌ متأخّرة من قبل التحديث تُهمل', () async {
      final slow = Completer<PageResult<String>>();
      final list = PagedList<String>(
        idOf: (e) => e,
        fetch: (p) => p == null ? Future.value(const PageResult(['a'], next: 2)) : slow.future,
      );
      await list.refresh();
      final more = list.loadMore();
      await list.refresh();
      slow.complete(const PageResult(['قديم']));
      await more;
      expect(list.items, ['a']);
      expect(list.hasMore, isTrue);
    });

    test('فشل الصفحة الثانية يُبقي الأولى ويسمح بالإعادة', () async {
      var fail = true;
      final list = PagedList<String>(
        idOf: (e) => e,
        fetch: (p) async {
          if (p == null) return const PageResult(['a'], next: 2);
          if (fail) throw const ApiFailure(FailureKind.network, 'لا اتصال');
          return const PageResult(['b']);
        },
      );
      await list.refresh();
      await list.loadMore();
      expect(list.items, ['a']);
      expect(list.error, 'لا اتصال');
      fail = false;
      await list.loadMore();
      expect(list.items, ['a', 'b']);
      expect(list.hasMore, isFalse);
    });
  });

  group('الطريق', () {
    final route = DrivingRoute.fromOsrm({
      'routes': [
        {
          'distance': 2000,
          'duration': 200,
          'geometry': {
            'coordinates': [
              [36.0, 33.0],
              [36.0, 33.009],
              [36.0107, 33.009],
            ],
          },
          'legs': [
            {
              'steps': [
                {'distance': 1000, 'name': '', 'maneuver': {'type': 'depart'}},
                {'distance': 1000, 'name': 'شارع بغداد', 'maneuver': {'type': 'turn', 'modifier': 'right'}},
                {'distance': 0, 'name': '', 'maneuver': {'type': 'arrive'}},
              ],
            },
          ],
        },
      ],
    })!;

    test('التعليمة التالية وما بقي', () {
      final p = route.progress(const LatLng(33.0045, 36.0));
      expect(p.next!.instruction, 'انعطف يميناً إلى شارع بغداد');
      expect(p.metersToNext, closeTo(500, 15));
      expect(p.remainingSeconds, closeTo(150, 3));
      expect(p.offRoute, isFalse);
    });

    test('الخروج عن المسار يُكتشف', () => expect(route.progress(const LatLng(33.0045, 36.002)).offRoute, isTrue));
    test('ردٌّ فارغ لا يُسقط الشاشة', () {
      expect(DrivingRoute.fromOsrm(const {'routes': <Object>[]}), isNull);
      expect(DrivingRoute.fromOsrm('خطأ'), isNull);
    });
  });

  test('الموقع يُرفع حين يتحرّك أو كل دقيقة', () {
    const at = LatLng(33.5, 36.2);
    bool upload(LatLng now, int seconds) => LocationService.shouldUpload(now, at, Duration(seconds: seconds));
    expect(upload(at, 15), isFalse);
    expect(upload(at, 60), isTrue);
    expect(upload(const LatLng(33.501, 36.2), 15), isTrue);
  });

  test('رقم واتساب بصيغته الدولية', () {
    for (final n in ['0933000000', '+963 933 000 000', '00963933000000', '933000000']) {
      expect(whatsAppNumber(n), '963933000000');
    }
  });
}
