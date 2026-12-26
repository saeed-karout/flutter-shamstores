import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/api_client.dart';
import '../core/paged_list.dart';
import '../models/order_model.dart';
import 'delivery_outbox.dart';

class ActionResult {
  final bool ok;
  final String? message;

  const ActionResult.success([this.message]) : ok = true;
  const ActionResult.failure(String this.message) : ok = false;
}

enum HistoryFilter { all, delivered, cancelled }

enum EarningsPeriod { today, week, month }

class OrderService extends ChangeNotifier {
  final ApiClient api;
  final DeliveryOutbox outbox;

  OrderService(this.api, this.outbox) {
    outbox.addListener(notifyListeners);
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

  Future<void>? _refreshing;
  bool _refreshAgain = false;

  ({String id, Future<ActionResult> future})? _accepting;
  final Map<String, Future<ActionResult>> _pickingUp = {};
  final Set<String> _pickedUpLocally = {};

  final Set<String> _seen = {};
  final _newOrders = StreamController<DeliveryOrder>.broadcast();

  final Map<EarningsPeriod, DriverStats> _stats = {};
  String? _statsError;

  late final Map<HistoryFilter, PagedList<DeliveryOrder>> _history = {
    for (final filter in HistoryFilter.values)
      filter: PagedList(fetch: (page) => _fetchHistory(filter, page as int? ?? 1), idOf: (o) => o.id),
  };

  bool get loaded => _loaded;
  bool get loading => _loading;
  String? get error => _error;
  String? get acceptingId => _accepting?.id;
  String? get statsError => _statsError;

  /// طلبٌ لم يره السائق من قبل — للتنبيه
  Stream<DeliveryOrder> get newOrders => _newOrders.stream;

  Iterable<DeliveryOrder> get _working => _orders.where((o) => !outbox.isPending(o.id));

  /// ما في يد السائق الآن. القائمة لا المفرد: التاجر قد يعيّن أكثر من واحد.
  List<DeliveryOrder> get active => _working.where((o) => o.isDelivering).toList();

  /// معيَّنة له وتنتظر المحل أو قبوله
  List<DeliveryOrder> get assigned => _working.where((o) => !o.isAvailable && !o.isDelivering).toList();

  /// البركة: جاهزة بلا سائق
  List<DeliveryOrder> get available => _working.where((o) => o.isAvailable).toList();

  PagedList<DeliveryOrder> history(HistoryFilter filter) => _history[filter]!;
  DriverStats? stats(EarningsPeriod period) => _stats[period];

  DeliveryOrder? find(String id) {
    for (final order in _orders) {
      if (order.id == id) return order;
    }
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
  Future<void> refresh() {
    final running = _refreshing;
    if (running != null) {
      _refreshAgain = true;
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
        final rows = await _loadOrders();
        if (epoch != _epoch) return;
        if (revision != _revision) {
          _refreshAgain = true;
          continue;
        }
        _apply(rows);
        _error = null;
      } catch (e) {
        if (epoch != _epoch) return;
        _error = ApiFailure.from(e, fallback: 'تعذّر تحميل الطلبات').message;
      }
    } while (_refreshAgain);
    _loading = false;
    notifyListeners();
    unawaited(_retryPickups());
  }

  Future<List<DeliveryOrder>> _loadOrders() async => _parse((await api.get('/delivery/driver/orders'))['data']);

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

  void _apply(List<DeliveryOrder> rows) {
    final unique = <String, DeliveryOrder>{};
    for (final order in rows) {
      if (order.pickedUp) _pickedUpLocally.remove(order.id);
      unique[order.id] = _pickedUpLocally.contains(order.id) ? order.copyWith(pickedUp: true) : order;
    }
    _orders = List.unmodifiable(unique.values);

    // بالمعرّف لا بالعدد: طلبٌ خرج وآخر دخل معاً لا يغيّران العدد، فكان
    // التنبيه يصمت عن الجديد
    final fresh = [for (final o in _orders) if (_seen.add(o.id) && !o.isDelivering) o];
    if (_loaded) fresh.forEach(_newOrders.add);
    _loaded = true;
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
      await api.post('/delivery/orders/$id/accept');
      if (epoch == _epoch) _mutate(id, (o) => o.copyWith(status: 'delivering', isAvailable: false));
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
        final rows = await _loadOrders();
        if (epoch != _epoch) return const ActionResult.failure('انتهت الجلسة');
        _revision++;
        _apply(rows);
        notifyListeners();
        final order = rows.where((o) => o.id == id).firstOrNull;
        if (order != null && order.isDelivering) return const ActionResult.success();
        if (order == null) return const ActionResult.failure('لم يعد هذا الطلب متاحاً');
        return ActionResult.failure(e.message);
      } on ApiFailure {
        return const ActionResult.failure('انقطع الاتصال قبل وصول الردّ. إن كان الطلب لك فسيظهر عند عودته');
      }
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
    if (outcome.result == DeliveryResult.delivered) _afterDelivery(order.id);
    if (outcome.result == DeliveryResult.rejected) unawaited(refresh());
    return outcome;
  }

  /// يرسل ما علق ثم يحدّث الأرقام إن خرج منه شيء
  Future<void> flushOutbox() async {
    final before = outbox.entries.length;
    if (before == 0) return;
    await outbox.flush();
    if (outbox.entries.length < before) _afterDelivery(null);
  }

  void _afterDelivery(String? id) {
    if (id != null) _remove(id);
    unawaited(refresh());
    unawaited(fetchStats());
    for (final list in _history.values) {
      if (list.loaded) unawaited(list.refresh());
    }
  }

  // ─── الحضور والدعم ───

  Future<ActionResult> setOnline(bool online) async {
    try {
      await api.post(online ? '/delivery/driver/online' : '/delivery/driver/offline');
      return const ActionResult.success();
    } on ApiFailure catch (e) {
      return ActionResult.failure(e.message);
    }
  }

  Future<bool?> fetchOnline() async {
    try {
      final data = (await api.get('/delivery/driver/availability'))['data'] as Map;
      return data['isOnline'] == true;
    } catch (_) {
      return null;
    }
  }

  void _mutate(String id, DeliveryOrder Function(DeliveryOrder) update) {
    _revision++;
    _orders = List.unmodifiable(_orders.map((o) => o.id == id ? update(o) : o));
    notifyListeners();
  }

  void _remove(String id) {
    _revision++;
    _orders = List.unmodifiable(_orders.where((o) => o.id != id));
    notifyListeners();
  }

  /// يمحو كل أثرٍ للسائق السابق
  void reset() {
    _epoch++;
    _revision++;
    _orders = const [];
    _loaded = _loading = false;
    _error = _statsError = null;
    _refreshing = null;
    _refreshAgain = false;
    _seen.clear();
    _stats.clear();
    _pickedUpLocally.clear();
    for (final list in _history.values) {
      list.clear();
    }
    notifyListeners();
  }

  @override
  void dispose() {
    outbox.removeListener(notifyListeners);
    _newOrders.close();
    for (final list in _history.values) {
      list.dispose();
    }
    super.dispose();
  }
}
