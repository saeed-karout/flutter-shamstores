import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api_client.dart';
import '../core/paged_list.dart';
import '../models/order_model.dart';
import '../utils/constants.dart';
import 'delivery_outbox.dart';

class ActionResult {
  final bool ok;
  final String? message;

  const ActionResult.success([this.message]) : ok = true;
  const ActionResult.failure(String this.message) : ok = false;
}

enum HistoryFilter { all, delivered, cancelled }

enum EarningsPeriod { today, week, month }

typedef _OrderList = ({List<DeliveryOrder> rows, List<Map<String, dynamic>> raw, bool? online, int? waiting});

class OrderService extends ChangeNotifier {
  final ApiClient api;
  final DeliveryOutbox outbox;

  OrderService(this.api, this.outbox) {
    outbox
      ..addListener(notifyListeners)
      ..onDelivered = _afterDelivery;
  }

  static const pageSize = 20;

  List<DeliveryOrder> _orders = const [];
  bool _loaded = false;
  bool _loading = false;
  String? _error;

  /// يزيد مع كل خروج: ردٌّ متأخّر من جلسةٍ سابقة يُهمل
  int _epoch = 0;

  /// يزيد مع كل تغيير محلّي: قائمةٌ طُلبت قبله لا تمحوه
  int _revision = 0;

  bool _online = false;
  int _waiting = 0;

  /// أول قائمةٍ بعد بدء النوبة ليست «جديدة»: عشر رنّاتٍ معاً لا تقول شيئاً
  bool _quietNext = false;

  Future<void>? _refreshing;
  bool _refreshAgain = false;
  CancelToken? _inFlight;

  /// الصفوف كما وصلت، لتُحفظ على الهاتف
  Map<String, Map<String, dynamic>> _raw = {};
  String? _userId;
  String? _saved;
  DateTime? _updatedAt;

  ({String id, Future<ActionResult> future})? _accepting;
  final Map<String, Future<ActionResult>> _pickingUp = {};
  final Set<String> _pickedUpLocally = {};

  final Set<String> _seen = {};

  /// عروضٌ قال عنها «ليس الآن»: لا تعود ولو لم يصل الرفض إلى الخادم
  final Set<String> _declined = {};
  Timer? _offerEnd;
  final _newOrders = StreamController<DeliveryOrder>.broadcast();

  /// كانت في يده وغابت عن قائمة الخادم، ولا يُعرف بعد لماذا
  final Set<String> _missing = {};

  /// أُلغيت وهي في يده: تبقى ليقرأ السائق ما حدث، لا «لم يعد هذا الطلب معك»
  final Map<String, DeliveryOrder> _cancelled = {};
  final _cancellations = StreamController<DeliveryOrder>.broadcast();

  final Map<EarningsPeriod, DriverStats> _stats = {};
  String? _statsError;

  late final Map<HistoryFilter, PagedList<DeliveryOrder>> _history = {
    for (final filter in HistoryFilter.values)
      filter: PagedList(fetch: (page) => _fetchHistory(filter, page as int? ?? 1), idOf: (o) => o.id),
  };

  bool get loaded => _loaded;
  bool get loading => _loading;
  String? get error => _error;

  /// متى وصلت القائمة المعروضة من الخادم
  DateTime? get updatedAt => _updatedAt;
  String? get acceptingId => _accepting?.id;
  String? get statsError => _statsError;

  /// طلبٌ يمكن قبوله وصل للتوّ، أو عاد إليه الدور فيه — للتنبيه
  Stream<DeliveryOrder> get newOrders => _newOrders.stream;

  /// رحلةٌ ألغتها الإدارة أو المحل أثناء سيرها — للتنبيه
  Stream<DeliveryOrder> get cancellations => _cancellations.stream;

  /// «متصل» كما هو على الخادم. غير المتصل لا يرى طلباً ولا يقبله.
  bool get isOnline => _online;

  /// جاهزةٌ تنتظر أن يبدأ سائقٌ نوبته. عددٌ لا قائمة.
  int get waiting => _online ? 0 : _waiting;

  /// ما يُعرض الآن: ما يوصله، وما يمكن أن يقبله. طلبٌ يحضّره المحل بعد لا
  /// فعل له فيه، وعرضٌ انتهت مهلته صار لغيره.
  Iterable<DeliveryOrder> get _visible => _orders.where((o) => o.isDelivering || (_online && _isOpen(o)));

  bool _isOpen(DeliveryOrder o) {
    final offer = o.offer;
    if (!o.isReady) return false;
    // ضغط «اقبل» في آخر ثانية: يبقى أمامه حتى يعرف النتيجة
    if (offer == null || acceptingId == o.id) return true;
    return !offer.isOver && !_declined.contains(offer.id);
  }

  Iterable<DeliveryOrder> get _working => _visible.where((o) => !outbox.isPending(o.id));

  /// ما في يد السائق الآن. القائمة لا المفرد: التاجر قد يعيّن أكثر من واحد.
  List<DeliveryOrder> get active => _working.where((o) => o.isDelivering).toList();

  /// عيّنه لها المحل وتنتظر قبوله
  List<DeliveryOrder> get assigned => _working.where((o) => !o.isAvailable && !o.isDelivering).toList();

  /// جاهزة لم تُعيَّن لأحد
  List<DeliveryOrder> get available => _working.where((o) => o.isAvailable).toList();

  /// العرض الذي تُعدّ مهلته الآن
  DeliveryOrder? get pendingOffer =>
      _working.where((o) => !o.isDelivering && o.offer != null && acceptingId != o.id).firstOrNull;

  PagedList<DeliveryOrder> history(HistoryFilter filter) => _history[filter]!;
  DriverStats? stats(EarningsPeriod period) => _stats[period];

  DeliveryOrder? find(String id) {
    for (final order in _visible) {
      if (order.id == id) return order;
    }
    if (_cancelled[id] case final order?) return order;
    for (final list in _history.values) {
      final order = list.find(id);
      if (order != null) return order;
    }
    return null;
  }

  // ─── القراءة ───

  /// نداءٌ واحد في كل لحظة، وواحدٌ بعده إن طُلب أثناءه.
  ///
  /// السوكِت قد يبثّ عشرات الأحداث في ثانية. كان كلٌّ منها يطلق ثلاثة
  /// نداءات، وتصل ردودها بغير ترتيبها فتعود القائمة إلى حالةٍ أقدم.
  ///
  /// [restart] حين تعود الشبكة: النداء المعلّق على اتصالٍ مات يُترك ولا يُنتظر.
  Future<void> refresh({bool restart = false}) {
    final running = _refreshing;
    if (running != null) {
      _refreshAgain = true;
      if (restart) _inFlight?.cancel();
      return running;
    }
    late final Future<void> future;
    future = _refreshLoop().whenComplete(() {
      if (identical(_refreshing, future)) _refreshing = null;
    });
    return _refreshing = future;
  }

  Future<void> _refreshLoop() async {
    final epoch = _epoch;
    _loading = true;
    notifyListeners();
    do {
      _refreshAgain = false;
      final revision = _revision;
      try {
        final list = await _loadOrders(cancel: _inFlight = CancelToken());
        if (epoch != _epoch) return;
        if (revision != _revision) {
          _refreshAgain = true;
          continue;
        }
        _apply(list);
        _error = null;
      } catch (e) {
        if (epoch != _epoch) return;
        if (_refreshAgain && (_inFlight?.isCancelled ?? false)) continue;
        _error = ApiFailure.from(e, fallback: 'تعذّر تحميل الطلبات').message;
      }
    } while (_refreshAgain);
    _loading = false;
    notifyListeners();
    unawaited(_retryPickups());
    unawaited(_explainMissing());
  }

  /// لماذا غابت رحلته؟ يُسأل السجلّ بدل أن يُنتظر خبر السوكِت: قد يكون مقطوعاً
  /// أو التطبيق مغلقاً حين أُلغيت.
  Future<void> _explainMissing() async {
    if (_missing.isEmpty) return;
    final epoch = _epoch;
    final asked = _missing.toSet();
    try {
      final page = await _fetchHistory(HistoryFilter.cancelled, 1);
      if (epoch != _epoch) return;
      // نداءان متزامنان: من سبق أزالها فأعلنها، فلا يُنبَّه السائق مرّتين
      asked.retainWhere(_missing.remove);
      final cancelled = [for (final o in page.items) if (asked.contains(o.id)) o];
      if (cancelled.isEmpty) return;
      for (final order in cancelled) {
        _cancelled[order.id] = order;
        _cancellations.add(order);
      }
      notifyListeners();
      final list = _history[HistoryFilter.cancelled]!;
      if (list.loaded) unawaited(list.refresh());
    } on ApiFailure {
      // يُسأل من جديد مع التحديث التالي
    }
  }

  Future<_OrderList> _loadOrders({Duration? timeout, CancelToken? cancel}) async {
    final res = await api.get('/delivery/driver/orders', timeout: timeout, cancel: cancel);
    final meta = res['meta'] is Map ? res['meta'] as Map : const {};
    _updatedAt = DateTime.now();
    return (
      rows: _parse(res['data']),
      raw: _maps(res['data']),
      // خادمٌ أقدم لا يرسلهما: يبقى الحضور كما عرفناه، والعدد يُحسب مما وصل
      online: meta['isOnline'] as bool?,
      waiting: (meta['waiting'] as num?)?.toInt(),
    );
  }

  static List<Map<String, dynamic>> _maps(Object? rows) => [
        for (final row in rows is List ? rows : const [])
          if (row is Map) Map<String, dynamic>.from(row),
      ];

  // ─── ما يبقى على الهاتف ───

  String get _cacheKey => 'driver_orders_$_userId';

  /// يستعيد ما كان في يد السائق قبل أن يُغلق التطبيق.
  ///
  /// أندرويد يقتل التطبيق في الخلفية، والشبكة مقطوعة: كان السائق يفتحه فلا
  /// يجد عنوان الزبون ولا رقمه وهو يحمل طلبه.
  Future<void> restore(String userId) async {
    _userId = userId;
    final epoch = _epoch;
    try {
      final text = (await SharedPreferences.getInstance()).getString(_cacheKey);
      if (text == null || epoch != _epoch || _loaded) return;
      final json = jsonDecode(text) as Map;
      final at = DateTime.parse(json['at'] as String);
      if (DateTime.now().difference(at) > const Duration(hours: 24)) return;
      _pickedUpLocally.addAll([for (final id in json['picked'] as List) '$id']);
      _apply((
        rows: _parse(json['orders']),
        raw: _maps(json['orders']),
        online: json['online'] == true,
        waiting: (json['waiting'] as num?)?.toInt(),
      ));
      _updatedAt = at;
      _saved = null;
      // أول قائمةٍ من الخادم بعدها ليست «جديدة»
      _quietNext = true;
      notifyListeners();
    } catch (e) {
      debugPrint('orders cache unreadable: ${e.runtimeType}');
    }
  }

  /// ما في يده وحده: العروض عمرها ثوانٍ، ولا يُحفظ زبونٌ لا يخصّه
  Future<void> _save() async {
    if (_userId == null) return;
    final content = {
      'orders': [
        for (final row in _raw.values)
          if (row['status'] == 'delivering') row,
      ],
      'picked': _pickedUpLocally.toList(),
      'online': _online,
      'waiting': _waiting,
    };
    final text = jsonEncode(content);
    if (text == _saved) return;
    _saved = text;
    final key = _cacheKey;
    final at = (_updatedAt ?? DateTime.now()).toIso8601String();
    await (await SharedPreferences.getInstance()).setString(key, jsonEncode({...content, 'at': at}));
  }

  /// صفّاً صفّاً: حقلٌ فاسد في طلبٍ واحد لا يُخفي البقية
  static List<DeliveryOrder> _parse(Object? rows) {
    final parsed = <DeliveryOrder>[];
    for (final row in rows is List ? rows : const []) {
      if (row is! Map) continue;
      try {
        parsed.add(DeliveryOrder.fromJson(Map<String, dynamic>.from(row)));
      } catch (e) {
        debugPrint('skipped an unreadable order: ${e.runtimeType}');
      }
    }
    return parsed;
  }

  void _apply(_OrderList list) {
    final unique = <String, DeliveryOrder>{};
    for (final order in list.rows) {
      if (order.pickedUp) _pickedUpLocally.remove(order.id);
      unique[order.id] = _pickedUpLocally.contains(order.id) ? order.copyWith(pickedUp: true) : order;
    }
    for (final o in _orders) {
      if (o.isDelivering && !unique.containsKey(o.id) && !outbox.isPending(o.id)) _missing.add(o.id);
    }
    _missing.removeWhere(unique.containsKey);
    _cancelled.removeWhere((id, _) => unique.containsKey(id));
    _orders = List.unmodifiable(unique.values);
    _raw = {for (final row in list.raw) '${row['id']}': row};
    if (list.online != null) _setPresence(list.online!);
    _waiting = list.waiting ?? _orders.where((o) => o.isReady).length;

    // بالمعرّف لا بالعدد: طلبٌ خرج وآخر دخل معاً لا يغيّران العدد، فكان
    // التنبيه يصمت عن الجديد
    //
    // والعرض يُنبَّه إليه كلّما عاد الدور، ولو كان أول ما يراه: له ثوانٍ
    for (final o in _visible) {
      final first = _seen.add(o.offer?.id ?? o.id);
      if (first && !o.isDelivering && (o.offer != null || (_loaded && !_quietNext))) _newOrders.add(o);
    }
    _watchOffers();
    _loaded = true;
    _quietNext = false;
    unawaited(_save());
  }

  /// يختفي العرض مع نهاية مهلته، ولو لم يصل خبرها من الخادم
  void _watchOffers() {
    _offerEnd?.cancel();
    _offerEnd = null;
    final open = [
      for (final o in _orders)
        if (o.isReady && o.offer != null && !o.offer!.isOver) o.offer!.remaining
    ]..sort();
    if (open.isEmpty) return;
    _offerEnd = Timer(open.first, () {
      notifyListeners();
      _watchOffers();
    });
  }

  void _setPresence(bool online) {
    if (online && !_online) _quietNext = true;
    _online = online;
  }

  Future<void> fetchStats([EarningsPeriod period = EarningsPeriod.week]) async {
    final epoch = _epoch;
    try {
      final res = await api.get('/delivery/driver/earnings', query: {'period': period.name});
      if (epoch != _epoch) return;
      _stats[period] = DriverStats.fromJson(Map<String, dynamic>.from(res['data'] as Map));
      _statsError = null;
    } catch (e) {
      if (epoch != _epoch) return;
      _statsError = ApiFailure.from(e).message;
    }
    notifyListeners();
  }

  Future<PageResult<DeliveryOrder>> _fetchHistory(HistoryFilter filter, int page) async {
    final res = await api.get('/delivery/driver/history', query: {
      'page': page,
      'limit': pageSize,
      // التصفية على الخادم: تصفيةُ ما حُمّل وحده تُظهر «لا ملغاة» وهي في
      // الصفحة الثالثة
      if (filter == HistoryFilter.delivered) 'status': 'delivered,served',
      if (filter == HistoryFilter.cancelled) 'status': 'cancelled',
    });
    final data = res['data'];
    final info = data is Map ? data['pagination'] as Map? : null;
    final pages = (info?['pages'] as num?)?.toInt() ?? page;
    return PageResult(
      _parse(data is Map ? data['orders'] : data),
      next: page < pages ? page + 1 : null,
      total: (info?['total'] as num?)?.toInt(),
    );
  }

  // ─── القبول ───

  /// قبولٌ واحد في كل لحظة مهما تعدّدت الضغطات والطلبات.
  Future<ActionResult> accept(String id) {
    final running = _accepting;
    if (running != null) {
      return running.id == id
          ? running.future
          : Future.value(const ActionResult.failure('انتظر نتيجة الطلب الذي قبلته للتوّ'));
    }
    final current = active.firstOrNull;
    if (current != null) {
      return Future.value(current.id == id
          ? const ActionResult.success()
          : const ActionResult.failure('أكمل طلبك الحالي ثم اقبل غيره'));
    }
    if (!_online) return Future.value(const ActionResult.failure('ابدأ نوبتك أولاً ثم اقبل الطلب'));
    final future = _accept(id).whenComplete(() {
      _accepting = null;
      notifyListeners();
    });
    _accepting = (id: id, future: future);
    notifyListeners();
    return future;
  }

  Future<ActionResult> _accept(String id) async {
    final epoch = _epoch;
    try {
      await api.post('/delivery/orders/$id/accept', timeout: AppConfig.urgentTimeout);
      if (epoch == _epoch) {
        _raw[id]?.addAll({'status': 'delivering', 'isAvailable': false});
        _mutate(id, (o) => o.copyWith(status: 'delivering', isAvailable: false));
      }
      unawaited(refresh());
      return const ActionResult.success();
    } on ApiFailure catch (e) {
      if (e.kind == FailureKind.conflict) {
        _remove(id);
        unawaited(refresh());
        return ActionResult.failure(e.message);
      }
      if (e.kind == FailureKind.unauthorized || e.kind == FailureKind.rateLimited) {
        return ActionResult.failure(e.message);
      }

      // الردّ ضاع، أو قال «لديك طلب قيد التوصيل» لأن هذا الطلب نفسه صار له
      // في محاولةٍ سابقة. القائمة على الخادم هي الحكم.
      try {
        final list = await _loadOrders(timeout: AppConfig.urgentTimeout);
        if (epoch != _epoch) return const ActionResult.failure('انتهت الجلسة');
        _revision++;
        _apply(list);
        notifyListeners();
        final order = list.rows.where((o) => o.id == id).firstOrNull;
        if (order != null && order.isDelivering) return const ActionResult.success();
        // انتهت نوبته من جهازٍ آخر: السبب هو الحضور لا الطلب
        if (!_online) return ActionResult.failure(e.message);
        if (order == null) return const ActionResult.failure('لم يعد هذا الطلب متاحاً');
        return ActionResult.failure(e.message);
      } on ApiFailure {
        return const ActionResult.failure('انقطع الاتصال قبل وصول الردّ. إن كان الطلب لك فسيظهر عند عودته');
      }
    }
  }

  /// «ليس الآن»: يختفي فوراً، ويُعرض على غيره دون انتظار المهلة
  Future<void> decline(String id) async {
    final offer = _orders.where((o) => o.id == id).firstOrNull?.offer;
    if (offer == null || acceptingId == id) return;
    _declined.add(offer.id);
    _remove(id);
    try {
      await api.post('/delivery/orders/$id/decline');
    } on ApiFailure {
      // المهلة تنتهي عند الخادم وحدها
    }
  }

  // ─── الاستلام من المحل ───

  Future<ActionResult> markPickedUp(String id) {
    final running = _pickingUp[id];
    if (running != null) return running;
    // قوسان لا سهم: `remove` يعيد الـFuture نفسه، و`whenComplete` ينتظر ما
    // يعود إليه — فينتظر نفسه إلى الأبد
    return _pickingUp[id] = _markPickedUp(id).whenComplete(() {
      _pickingUp.remove(id);
    });
  }

  Future<ActionResult> _markPickedUp(String id) async {
    // المرحلة تتقدّم فوراً: السائق يحمل الطلب بيده، والشبكة تلحق
    _pickedUpLocally.add(id);
    _mutate(id, (o) => o.copyWith(pickedUp: true));
    try {
      await api.post('/delivery/orders/$id/reached-restaurant');
      return const ActionResult.success();
    } on ApiFailure catch (e) {
      if (e.isAmbiguous || e.kind == FailureKind.rateLimited) return const ActionResult.success();
      _pickedUpLocally.remove(id);
      _mutate(id, (o) => o.copyWith(pickedUp: false));
      unawaited(refresh());
      return ActionResult.failure(
          e.kind == FailureKind.notFound ? 'تغيّرت حالة هذا الطلب. راجع المحل' : e.message);
    }
  }

  Future<void> _retryPickups() async {
    for (final id in _pickedUpLocally.toList()) {
      if (!_orders.any((o) => o.id == id && o.isDelivering)) {
        _pickedUpLocally.remove(id);
        continue;
      }
      if (_pickingUp.containsKey(id)) continue;
      try {
        await api.post('/delivery/orders/$id/reached-restaurant');
      } on ApiFailure {
        return;
      }
    }
  }

  // ─── التسليم ───

  Future<DeliveryOutcome> deliver(DeliveryOrder order, {String? paymentMethod, String? proofPath}) async {
    final outcome = await outbox.submit(PendingDelivery(
      orderId: order.id,
      orderNumber: order.orderNumber,
      paymentMethod: order.needsCollection ? paymentMethod ?? order.paymentMethod : null,
      amount: order.amountDue,
      proofPath: proofPath,
    ));
    if (outcome.result == DeliveryResult.rejected) unawaited(refresh());
    return outcome;
  }

  void _afterDelivery(String id) {
    _remove(id);
    unawaited(refresh());
    unawaited(fetchStats());
    for (final list in _history.values) {
      if (list.loaded) unawaited(list.refresh());
    }
  }

  // ─── الحضور والدعم ───

  Future<ActionResult> setOnline(bool online) async {
    // قبولٌ في طريقه: نتيجته أولاً، وإلا انتهت النوبة وفي اليد طلبٌ لا يُعرف
    if (!online) await _accepting?.future;
    final epoch = _epoch;
    try {
      await api.post(online ? '/delivery/driver/online' : '/delivery/driver/offline');
    } on ApiFailure catch (e) {
      // الردّ ضاع وربما تبدّل الحضور: القائمة تحمل الجواب
      if (e.isAmbiguous && epoch == _epoch) unawaited(refresh());
      return ActionResult.failure(e.message);
    }
    if (epoch != _epoch) return const ActionResult.failure('انتهت الجلسة');
    // قائمةٌ طُلبت قبل التبديل تحمل حضوراً قديماً
    _revision++;
    _setPresence(online);
    notifyListeners();
    final list = refresh();
    if (online) await list;
    return const ActionResult.success();
  }

  /// لخادمٍ لا يرسل الحضور مع القائمة
  Future<void> fetchOnline() async {
    final epoch = _epoch, revision = _revision;
    try {
      final data = (await api.get('/delivery/driver/availability'))['data'] as Map;
      if (epoch != _epoch || revision != _revision) return;
      _setPresence(data['isOnline'] == true);
      notifyListeners();
    } catch (_) {
      // يُعرف من القائمة أو من التحديث التالي
    }
  }

  void _mutate(String id, DeliveryOrder Function(DeliveryOrder) update) {
    _revision++;
    _orders = List.unmodifiable(_orders.map((o) => o.id == id ? update(o) : o));
    unawaited(_save());
    notifyListeners();
  }

  void _remove(String id) {
    _revision++;
    _orders = List.unmodifiable(_orders.where((o) => o.id != id));
    _raw.remove(id);
    unawaited(_save());
    notifyListeners();
  }

  /// يمحو كل أثرٍ للسائق السابق
  void reset() {
    _epoch++;
    _revision++;
    _inFlight?.cancel();
    if (_userId != null) {
      // عناوين الزبائن لا تبقى على هاتفٍ خرج منه صاحبه
      final key = _cacheKey;
      unawaited(SharedPreferences.getInstance().then((prefs) => prefs.remove(key)));
    }
    _userId = _saved = null;
    _updatedAt = null;
    _raw = {};
    _orders = const [];
    _loaded = _loading = _online = _quietNext = false;
    _waiting = 0;
    _error = _statsError = null;
    _refreshing = null;
    _refreshAgain = false;
    _seen.clear();
    _declined.clear();
    _missing.clear();
    _cancelled.clear();
    _offerEnd?.cancel();
    _offerEnd = null;
    _stats.clear();
    _pickedUpLocally.clear();
    for (final list in _history.values) {
      list.clear();
    }
    notifyListeners();
  }

  @override
  void dispose() {
    outbox
      ..removeListener(notifyListeners)
      ..onDelivered = null;
    _offerEnd?.cancel();
    _newOrders.close();
    _cancellations.close();
    for (final list in _history.values) {
      list.dispose();
    }
    super.dispose();
  }
}
