import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';

import '../core/api_client.dart';
import 'auth_service.dart';
import 'inbox_service.dart';
import 'location_service.dart';
import 'order_service.dart';
import 'push_service.dart';
import 'socket_service.dart';
import 'support_contacts.dart';

/// نوبة السائق: ما يبدأ مع الدخول وينتهي معه.
///
/// كانت هذه الخطوات في شاشة الرئيسية، والخروج ينسى نصفها: السوكِت يبقى
/// متصلاً باسم السائق السابق، وطلباته تظهر لمن يدخل بعده على الهاتف نفسه،
/// ويبقى «متاحاً» عند المحل وهو خارج التطبيق.
class DriverSession extends ChangeNotifier with WidgetsBindingObserver {
  final ApiClient api;
  final AuthService auth;
  final OrderService orders;
  final InboxService inbox;
  final LocationService location;
  final SocketService socket;

  DriverSession({
    required this.api,
    required this.auth,
    required this.orders,
    required this.inbox,
    required this.location,
    required this.socket,
  }) {
    auth.addListener(_onAuth);
    orders.addListener(_onOrders);
  }

  bool _running = false;
  bool _wasOnline = false;
  bool _needsLocation = false;
  bool _switching = false;
  bool _offlineNetwork = false;
  bool _pushReady = false;
  bool _contactsReady = false;
  bool _catchingUp = false;
  Timer? _poll;
  final List<StreamSubscription<void>> _subs = [];

  bool get isOnline => orders.isOnline;
  bool get isSwitching => _switching;

  /// لا شبكة في الهاتف، أو الشبكة موجودة ولا يصل عبرها شيء
  bool get hasNoNetwork => _offlineNetwork || (orders.loaded && orders.error != null);

  void _onAuth() {
    if (auth.isAuthenticated && !_running) unawaited(_start());
    if (!auth.isAuthenticated && _running) unawaited(_teardown());
  }

  /// الحضور يصل مع القائمة: قد يتبدّل من جهازٍ آخر أو يكون باقياً من جلسةٍ
  /// سابقة، والموقع يتبعه
  void _onOrders() {
    final online = orders.isOnline;
    final changed = online != _wasOnline;
    final needed = online || orders.active.isNotEmpty;
    final release = _needsLocation && !needed;
    _wasOnline = online;
    _needsLocation = needed;
    if (changed) notifyListeners();
    if (_switching || !_running) return;
    if (changed && online) unawaited(location.start());
    // انتهت النوبة وخلت اليد: لا يُتتبَّع من لا يعمل
    if (release) unawaited(location.stop());
  }

  Future<void> _start() async {
    _running = true;
    WidgetsBinding.instance.addObserver(this);
    final userId = auth.user!.id;
    await orders.outbox.open(userId);
    if (_running) await orders.restore(userId);
    if (!_running) return;

    socket.connect(api.token!);
    _subs
      ..add(socket.orderChanges.listen((_) => _sync()))
      ..add(socket.notifications.listen((_) => inbox.refreshUnread()))
      ..add(PushService.received.listen((type) {
        if (!socket.isConnected || type == PushService.cancelledType) _sync();
      }))
      ..add(Connectivity().onConnectivityChanged.listen(_onConnectivity));

    unawaited(auth.verify());
    unawaited(inbox.refreshUnread());
    unawaited(orders.fetchStats());
    unawaited(orders.fetchOnline());
    unawaited(_sync());
    _schedulePoll();
  }

  /// معاً لا بالتتابع: تسليمٌ عالق لا يؤخّر قائمة الطلبات. وحين يثبت تُحدَّث
  /// القائمة وحدها.
  Future<void> _sync({bool restart = false}) async {
    unawaited(_catchUp());
    await Future.wait([orders.outbox.flush(), orders.refresh(restart: restart)]);
  }

  /// ما فات عند الدخول لأن الشبكة كانت مقطوعة. كان رمز الإشعارات يُرسل مرّةً
  /// واحدة، فإن ضاعت بقي السائق نوبةً كاملة بلا إشعار والشاشة مقفلة.
  Future<void> _catchUp() async {
    final user = auth.user;
    if (_catchingUp || user == null) return;
    _catchingUp = true;
    try {
      if (!_pushReady) _pushReady = await PushService.registerToken(api);
      if (!_contactsReady) _contactsReady = await SupportContacts.load(api, user.id) != null;
    } finally {
      _catchingUp = false;
    }
  }

  /// احتياطٌ للسوكِت: سريعٌ حين ينقطع، وبطيء حين يعمل — نوبةٌ كاملة من
  /// النداءات بلا داعٍ تأكل البطارية والباقة
  void _schedulePoll() {
    _poll?.cancel();
    _poll = Timer(Duration(seconds: socket.isConnected ? 120 : 30), () async {
      await _sync();
      if (_running) _schedulePoll();
    });
  }

  void _onConnectivity(List<ConnectivityResult> results) {
    final none = results.every((r) => r == ConnectivityResult.none);
    if (none != _offlineNetwork) {
      _offlineNetwork = none;
      notifyListeners();
    }
    // النداء المعلّق على الشبكة السابقة مات معها
    if (!none) unawaited(_sync(restart: true));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !_running) return;
    unawaited(_sync());
    unawaited(inbox.refreshUnread());
    // قد يكون عاد من إعدادات النظام بعد منح الإذن
    unawaited(location.check().then((access) {
      if (isOnline && access == LocationAccess.granted) location.start();
    }));
  }

  /// يعيد رسالة خطأ أو `null`
  Future<String?> setOnline(bool value) async {
    if (_switching || value == isOnline) return null;
    _switching = true;
    notifyListeners();
    try {
      // الموقع أولاً: سائقٌ «متصل» بلا موقع لا تصله طلبات المنصة القريبة
      if (value && !await location.start()) {
        return switch (location.access) {
          LocationAccess.serviceOff => 'شغّل خدمة الموقع في هاتفك ثم حاول',
          LocationAccess.deniedForever => 'اسمح بالموقع من إعدادات التطبيق لتستقبل الطلبات',
          _ => 'نحتاج موقعك لنعرض لك الطلبات القريبة',
        };
      }
      final result = await orders.setOnline(value);
      if (!result.ok) {
        if (value) await location.stop();
        return result.message;
      }
      // إطفاء GPS لا يُنتظر: النوبة انتهت، والزرّ لا يُحبس خلفه
      if (!value && orders.active.isEmpty) unawaited(location.stop());
      return null;
    } finally {
      _switching = false;
      notifyListeners();
    }
  }

  Future<void> logout() async {
    if (isOnline) await orders.setOnline(false).timeout(const Duration(seconds: 4), onTimeout: _gaveUp);
    await PushService.unregisterToken(api).timeout(const Duration(seconds: 4), onTimeout: () {});
    await auth.logout();
  }

  static ActionResult _gaveUp() => const ActionResult.failure('');

  Future<void> _teardown() async {
    _running = _pushReady = _contactsReady = false;
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    _subs.clear();
    socket.disconnect();
    orders.reset();
    orders.outbox.close();
    inbox.reset();
    notifyListeners();
    await location.stop();
  }

  @override
  void dispose() {
    auth.removeListener(_onAuth);
    orders.removeListener(_onOrders);
    if (_running) {
      WidgetsBinding.instance.removeObserver(this);
      _poll?.cancel();
      for (final sub in _subs) {
        sub.cancel();
      }
    }
    super.dispose();
  }
}
