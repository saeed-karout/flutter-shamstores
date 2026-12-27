import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:dio/dio.dart';
import 'package:sham_delivery/core/api_client.dart';

/// خادمٌ في الذاكرة بقواعد الخادم الحقيقي وبزمن وصولٍ عشوائي، يُضيّع
/// الردود أو ينقطع حين يُطلب منه. الردود تصل بغير ترتيب طلبها، كالشبكة.
class FakeServer implements HttpClientAdapter {
  FakeServer({int seed = 1, this.maxDelayMs = 3}) : _random = Random(seed);

  final Random _random;
  final int maxDelayMs;
  final Map<String, Map<String, dynamic>> orders = {};
  final List<Map<String, dynamic>> history = [];
  final List<Map<String, dynamic>> notifications = [];
  final List<Map<String, dynamic>> tickets = [];
  final Set<String> revoked = {};
  final Set<String> offDuty = {};
  final List<Map<String, dynamic>> sosContacts = [];
  final Map<String, Map<String, dynamic>> profiles = {};

  /// خادمٌ لم يُحدَّث: لا يرسل الحضور ولا يمنع غير المتصل
  bool legacy = false;
  final List<String> calls = [];

  /// دورة العرض: الطلب الجاهز لا يراه إلا من عُرض عليه. وبدونها يراه الجميع،
  /// كما في خادمٍ أقدم.
  bool dispatching = false;
  final Map<String, ({String driver, String id, DateTime endsAt})> offers = {};
  int _offerCount = 0;

  void offer(String order, String driver, {int seconds = 20}) {
    dispatching = true;
    offers[order] =
        (driver: driver, id: 'offer-${++_offerCount}', endsAt: clock.now().add(Duration(seconds: seconds)));
  }

  /// ألغته الإدارة أو المحل وهو في يد سائق
  void cancel(String id) => history.insert(0, {...orders.remove(id)!, 'status': 'cancelled'});

  Map<String, dynamic>? _offerFor(Object? order, String? driver) {
    final offer = offers[order];
    if (offer == null || offer.driver != driver) return null;
    final left = offer.endsAt.difference(clock.now()).inMilliseconds;
    return left <= 0 ? null : {'offerId': offer.id, 'expiresInMs': left};
  }

  /// كم مرّةً سُجّل أثرٌ حقيقي — لا كم مرّةً نودي
  final Map<String, int> collections = {}, completions = {};

  bool offline = false;

  /// الشبكة متوقّفة: لا ردّ ولا خطأ حتى تعود
  bool stalled = false;

  /// يُنفَّذ الطلب ثم يضيع ردّه
  bool Function(String method, String path)? loseResponse;
  bool Function(String method, String path)? failBefore;

  int count(String needle) => calls.where((c) => c.contains(needle)).length;

  ApiClient client(String driver) => ApiClient(
      dio: Dio(BaseOptions(baseUrl: 'http://fake/api'))..httpClientAdapter = this, retryDelay: Duration.zero)
    ..token = driver;

  void addOrder(String id, {String? driver, String status = 'ready', Map<String, dynamic> extra = const {}}) {
    orders[id] = {
      'id': id,
      'orderNumber': 'N-$id',
      'status': status,
      'assignedDriverId': driver,
      'total': 50000,
      'subtotal': 45000,
      'deliveryFee': 5000,
      'paymentMethod': 'cash',
      'isPaid': false,
      'customerName': 'ريم الحلبي',
      'customerPhone': '0933000000',
      'deliveryAddress': 'المزة، شارع الجلاء، بناء ١٢، الطابق الثالث',
      'deliveryLat': 33.505,
      'deliveryLng': 36.255,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'restaurant': {
        'name': 'مطعم الشام',
        'address': 'ساحة الأمويين',
        'phone': '0111234567',
        'latitude': 33.5138,
        'longitude': 36.2765,
      },
      'orderItems': [
        {'id': 'i1', 'quantity': 2, 'price': 22500, 'menuItem': {'name': 'شاورما دجاج'}},
      ],
      ...extra,
    };
  }

  @override
  Future<ResponseBody> fetch(
      RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final path = options.uri.path.replaceFirst('/api', '');
    final method = options.method;
    if (requestStream != null) await requestStream.drain<void>();
    calls.add('$method $path');
    Never drop() => throw DioException.connectionError(requestOptions: options, reason: 'test');

    await _wait();
    while (stalled) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (offline) drop();
    if (failBefore?.call(method, path) ?? false) drop();
    final driver = (options.headers['Authorization'] as String?)?.replaceFirst('Bearer ', '');
    final (status, body) =
        driver != null && revoked.contains(driver) ? (401, {'success': false, 'error': 'انتهت الجلسة'}) : _handle(method, path, driver, options);
    final encoded = jsonEncode(body);
    await _wait();
    if (offline || (loseResponse?.call(method, path) ?? false)) drop();
    return ResponseBody.fromString(encoded, status, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });
  }

  Future<void> _wait() =>
      maxDelayMs == 0 ? Future.value() : Future.delayed(Duration(microseconds: _random.nextInt(maxDelayMs * 1000)));

  (int, Map<String, dynamic>) _handle(String method, String path, String? driver, RequestOptions options) {
    (int, Map<String, dynamic>) ok([Object? data]) => (200, {'success': true, 'data': data ?? {}});
    (int, Map<String, dynamic>) no(int status, String error) => (status, {'success': false, 'error': error});
    final query = options.queryParameters;
    final online = !offDuty.contains(driver);

    if (path == '/auth/login') {
      final data = options.data as Map;
      if (data['password'] != 'right') return no(401, 'البريد أو كلمة المرور غير صحيحة');
      return ok({'token': 'd1', 'user': _user('d1')});
    }
    if (path == '/auth/me') return ok(_user(driver!));
    if (path == '/delivery/driver/orders') {
      final (status, body) = ok([
        for (final o in orders.values.where((o) => legacy || online || o['status'] == 'delivering'))
          if (const {'pending', 'preparing', 'ready', 'delivering'}.contains(o['status']) &&
              (o['assignedDriverId'] == driver || (o['assignedDriverId'] == null && o['status'] == 'ready')) &&
              (!dispatching || o['status'] == 'delivering' || _offerFor(o['id'], driver) != null))
            {...o, 'isAvailable': o['assignedDriverId'] == null, 'offer': _offerFor(o['id'], driver)},
      ]);
      if (legacy) return (status, body);
      final waiting = orders.values
          .where((o) => o['status'] == 'ready' && (o['assignedDriverId'] == null || o['assignedDriverId'] == driver))
          .length;
      return (status, {...body, 'meta': {'isOnline': online, 'waiting': online ? 0 : waiting}});
    }
    if (path == '/delivery/driver/history') {
      final statuses = (query['status'] as String?)?.split(',');
      final rows = history.where((o) => statuses == null || statuses.contains(o['status'])).toList();
      return ok(_page(rows, query));
    }
    if (path == '/delivery/driver/earnings') {
      return ok({
        'totalEarnings': 125000,
        'completedOrders': 25,
        'rating': 4.7,
        'summary': {'averageEarnings': 5000},
        'recentDeliveries': [
          {'orderNumber': 'N-9', 'deliveryFee': 5000, 'createdAt': '2026-09-06T18:50:29.579Z'},
        ],
      });
    }
    if (path == '/delivery/driver/availability') return ok({'isOnline': online});
    if (path == '/delivery/driver/online' || path == '/delivery/driver/offline') {
      path.endsWith('online') ? offDuty.remove(driver) : offDuty.add(driver!);
      return ok();
    }
    if (path == '/auth/profile') {
      profiles.putIfAbsent(driver!, () => {}).addAll(Map<String, dynamic>.from(options.data as Map));
      return ok(_user(driver));
    }
    if (path == '/delivery/support/tickets') return ok(tickets);
    if (path == '/delivery/support/contact') {
      return ok({
        'contacts': [
          for (final (i, c) in sosContacts.indexed) {'key': 'support_${i + 1}', ...c},
          {'key': 'store', 'label': 'مطعم الشام', 'hint': 'المحل', 'phone': '0111234567', 'whatsapp': '0933111222'},
        ],
      });
    }
    if (path == '/delivery/support/ticket') {
      final data = options.data as Map;
      tickets.insert(0, {'id': 't${tickets.length}', 'subject': data['subject'], 'description': data['message']});
      return ok(tickets.first);
    }
    if (path == '/notifications/unread-count') {
      return ok({'unreadCount': notifications.where((n) => n['isRead'] != true).length});
    }
    if (path == '/notifications' && method == 'GET') {
      final from = int.tryParse('${query['cursor'] ?? 0}') ?? 0;
      final limit = query['limit'] as int? ?? 20;
      final items = notifications.skip(from).take(limit).toList();
      return ok({
        'items': items,
        'unreadCount': notifications.where((n) => n['isRead'] != true).length,
        'nextCursor': from + limit < notifications.length ? '${from + limit}' : null,
      });
    }
    if (path == '/upload') return ok({'imageUrl': 'https://img.test/p.jpg'});

    final match = RegExp(r'^/delivery/orders/([^/]+)/([^/]+)$').firstMatch(path);
    if (match == null) return ok();
    final order = orders[match[1]];
    if (order == null) return no(404, 'الطلب غير موجود');
    final mine = order['assignedDriverId'] == driver;
    switch (match[2]) {
      case 'accept':
        if (orders.values.any((o) => o['assignedDriverId'] == driver && o['status'] == 'delivering')) {
          return no(400, 'لديك طلب قيد التوصيل');
        }
        if (!online && !legacy) return no(403, 'أنت غير متصل. ابدأ نوبتك أولاً ثم اقبل الطلب');
        if (order['assignedDriverId'] != null && !mine) return no(409, 'سبقك سائق آخر إلى هذا الطلب');
        if (order['status'] != 'ready') return no(400, 'الطلب غير جاهز');
        if (dispatching && offers[match[1]]?.driver != driver) {
          return no(409, 'انتهت مهلة القبول، والطلب معروضٌ الآن على سائق آخر');
        }
        order
          ..['assignedDriverId'] = driver
          ..['status'] = 'delivering';
        return ok(order);
      case 'decline':
        if (offers[match[1]]?.driver == driver) offers.remove(match[1]);
        return ok();
      case 'reached-restaurant':
        if (!mine || order['status'] != 'delivering') return no(404, 'الطلب غير موجود');
        order['driverReachedAt'] ??= DateTime.now().toUtc().toIso8601String();
        return ok();
      case 'proof':
        if (!mine || !const {'delivering', 'delivered'}.contains(order['status'])) return no(404, 'الطلب غير موجود');
        order['proof'] ??= (options.data as Map)['imageUrl'];
        return ok();
      case 'confirm-payment':
        if (!mine || order['status'] != 'delivering') return no(404, 'الطلب غير موجود');
        if (order['paymentCollectedAt'] == null) {
          collections.update(match[1]!, (v) => v + 1, ifAbsent: () => 1);
          order
            ..['paymentCollectedAt'] = DateTime.now().toIso8601String()
            ..['collectedAmount'] = (options.data as Map)['amountCollected'];
        }
        return ok();
      case 'complete':
        if (!mine) return no(404, 'الطلب غير موجود');
        if (order['status'] == 'delivered') return ok({'alreadyCompleted': true});
        if (order['status'] != 'delivering') return no(400, 'لا يمكن إكمال هذا الطلب');
        if (order['paymentMethod'] == 'cash' && order['isPaid'] != true && order['paymentCollectedAt'] == null) {
          return no(400, 'سجّل التحصيل أولاً');
        }
        order['status'] = 'delivered';
        completions.update(match[1]!, (v) => v + 1, ifAbsent: () => 1);
        return ok();
    }
    return ok();
  }

  Map<String, dynamic> _page(List<Map<String, dynamic>> rows, Map<String, dynamic> query) {
    final page = query['page'] as int, limit = query['limit'] as int;
    return {
      'orders': rows.skip((page - 1) * limit).take(limit).toList(),
      'pagination': {'page': page, 'total': rows.length, 'pages': (rows.length / limit).ceil()},
    };
  }

  Map<String, dynamic> _user(String id) => {'id': id, 'name': 'أحمد الخطيب', 'email': '$id@test.local', 'phone': '0944000000', 'role': 'delivery_driver',
        ...?profiles[id],
      };

  @override
  void close({bool force = false}) {}
}
