import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';
import 'package:provider/provider.dart';

import '../models/order_model.dart';
import '../services/delivery_outbox.dart';
import '../services/driver_session.dart';
import '../services/location_service.dart';
import '../services/order_service.dart';
import '../services/route_service.dart';
import '../utils/constants.dart';
import '../utils/formatters.dart';
import '../utils/geo.dart';
import '../utils/launch.dart';
import '../widgets/call_sheet.dart';
import '../widgets/collect_payment_sheet.dart';
import '../widgets/order_cards.dart';
import '../widgets/order_money.dart';
import '../widgets/sham_map.dart';
import '../widgets/sos_sheet.dart';
import '../widgets/ui.dart';

/// الرحلة من المحل إلى باب الزبون، على شاشةٍ واحدة.
///
/// في كل مرحلة وجهةٌ واحدة، وفعلٌ واحد بالسحب.
class TripScreen extends StatefulWidget {
  final String orderId;

  const TripScreen({super.key, required this.orderId});

  /// مفتوحة الآن؟ خريطة الرئيسية تُخلي ذاكرتها لها
  static final ValueNotifier<bool> isOpen = ValueNotifier(false);

  static Future<void> open(BuildContext context, String id, {bool replace = false}) => replace
      ? Navigator.pushReplacementNamed(context, AppRoutes.trip, arguments: id)
      : Navigator.pushNamed(context, AppRoutes.trip, arguments: id);

  @override
  State<TripScreen> createState() => _TripScreenState();
}

class _TripScreenState extends State<TripScreen> {
  static int _openCount = 0;

  late final LocationService _location = context.read<LocationService>();
  late final OrderService _orders = context.read<OrderService>();
  late final DriverSession _session = context.read<DriverSession>();
  final _map = GlobalKey<ShamMapState>();
  final _driver = ValueNotifier<LatLng?>(null);

  DrivingRoute? _route;
  LatLng? _routeTarget;
  bool _routing = false;
  bool _routeFailed = false;
  DateTime? _routedAt;
  RouteProgress? _progress;
  int _offRoute = 0;

  bool _follow = true;
  String? _proofPath;
  DeliveryOrder? _last;
  DeliveryOutcome? _outcome;

  @override
  void initState() {
    super.initState();
    _openCount++;
    _session;
    WidgetsBinding.instance.addPostFrameCallback((_) => TripScreen.isOpen.value = _openCount > 0);
    _location.position.addListener(_onPosition);
    _orders.addListener(_onOrders);
    // الرحلة تحتاج الموقع حتى لو فُتحت والسائق «غير متصل»، وتطفئه معها
    _location.start();
    _onPosition();
    _onOrders();
  }

  @override
  void dispose() {
    _openCount--;
    WidgetsBinding.instance.addPostFrameCallback((_) => TripScreen.isOpen.value = _openCount > 0);
    _location.position.removeListener(_onPosition);
    _orders.removeListener(_onOrders);
    // بعد الهدم لا أثناءه: الإيقاف يُشعر شاشاتٍ ما زالت تُبنى
    if (!_session.isOnline && _openCount == 0) Future.microtask(_location.stop);
    _driver.dispose();
    super.dispose();
  }

  void _onOrders() {
    final order = _orders.find(widget.orderId);
    if (order != null) _last = order;
    _ensureRoute();
  }

  void _onPosition() {
    final me = _location.latLng;
    if (me == null) return;
    _driver.value = me;
    final route = _route;
    if (route != null) {
      final progress = route.progress(me);
      // قراءتان متتاليتان لا واحدة: قفزةُ GPS بين الأبنية ليست خروجاً
      _offRoute = progress.offRoute ? _offRoute + 1 : 0;
      if (mounted) setState(() => _progress = progress);
    }
    _ensureRoute();
  }

  Future<void> _ensureRoute() async {
    final target = _last?.target, me = _driver.value;
    if (target == null || me == null || _routing || _outcome != null) return;
    final changed = target != _routeTarget;
    final since = _routedAt == null ? null : DateTime.now().difference(_routedAt!);
    final reroute = _offRoute >= 2 && (since == null || since > const Duration(seconds: 12));
    final retry = _route == null && (since == null || since > const Duration(seconds: 30));
    if (!changed && !reroute && !retry) return;

    _routing = true;
    if (changed) {
      _route = null;
      _progress = null;
      _routeTarget = target;
    }
    final route = await context.read<RouteService>().fetch(me, target);
    _routing = false;
    _routedAt = DateTime.now();
    if (!mounted) return;
    // تغيّرت الوجهة أثناء الحساب: مسار المحل لا يُرسم لمن صار في طريقه للزبون
    if (_last?.target != target) return unawaited(_ensureRoute());
    if (route == null) return setState(() => _routeFailed = _route == null);
    _offRoute = 0;
    setState(() {
      _routeFailed = false;
      _route = route;
      _progress = route.progress(_driver.value ?? me);
    });
  }

  // ─── الأفعال ───

  Future<void> _pickUp(DeliveryOrder order) async {
    final result = await _orders.markPickedUp(order.id);
    if (!mounted) return;
    if (!result.ok) return showNotice(context, result.message!, error: true);
    HapticFeedback.mediumImpact();
    setState(() => _follow = true);
  }

  Future<void> _deliver(DeliveryOrder order) async {
    final me = _driver.value, drop = order.dropPoint;
    if (me != null && drop != null) {
      final away = distanceMeters(me, drop);
      if (away > 600 && !await _confirmFarAway(away)) return;
    }
    String? method;
    if (order.needsCollection) {
      if (!mounted) return;
      method = await CollectPaymentSheet.show(context, order);
      if (method == null) return;
    }
    final outcome = await _orders.deliver(order, paymentMethod: method, proofPath: _proofPath);
    if (!mounted) return;
    if (outcome.result == DeliveryResult.rejected) {
      return showNotice(context, outcome.message ?? 'لم يُقبل التسليم. راجع المحل', error: true);
    }
    HapticFeedback.heavyImpact();
    setState(() => _outcome = outcome);
  }

  Future<bool> _confirmFarAway(double away) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('أنت على بعد ${formatDistance(away)} من الزبون'),
          content: const Text('إن سلّمته في مكان آخر فأكمل. وإلا فتابع الطريق إليه.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('سلّمته فعلاً')),
            FilledButton(onPressed: () => Navigator.pop(context, false), child: const Text('أتابع الطريق')),
          ],
        ),
      ) ??
      false;

  Future<void> _takeProof() async {
    try {
      final shot = await ImagePicker()
          .pickImage(source: ImageSource.camera, maxWidth: 1280, maxHeight: 1280, imageQuality: 60);
      if (shot != null && mounted) setState(() => _proofPath = shot.path);
    } on PlatformException {
      if (mounted) showNotice(context, 'اسمح بالكاميرا من إعدادات التطبيق لتلتقط الصورة', error: true);
    }
  }

  // ─── الواجهة ───

  @override
  Widget build(BuildContext context) {
    final live = context.watch<OrderService>().find(widget.orderId);
    final order = live ?? _last;
    final outcome = _outcome;
    if (outcome != null && order != null) return _Finished(order: order, outcome: outcome);
    if (order == null || live == null || !live.isDelivering) return _gone(live);

    final size = MediaQuery.sizeOf(context);
    final top = MediaQuery.paddingOf(context).top;
    final toCustomer = order.stage == TripStage.toCustomer;
    final target = order.target;
    final progress = _progress;

    return Scaffold(
      body: Column(children: [
        Expanded(
          child: Stack(children: [
            Positioned.fill(
              child: ShamMap(
                key: _map,
                driver: _driver,
                route: _route?.points ?? const [],
                follow: _follow && _driver.value != null,
                onUserMove: () {
                  if (_follow) setState(() => _follow = false);
                },
                padding: EdgeInsets.only(top: top + 80),
                pins: [
                  if (target != null)
                    MapPin(
                      id: 'target',
                      at: target,
                      kind: toCustomer ? PinKind.customer : PinKind.store,
                      label: (toCustomer ? order.customerName : order.restaurantName) ??
                          (toCustomer ? 'الزبون' : 'المحل'),
                    ),
                ],
              ),
            ),
            Positioned(
              top: top + 10,
              left: 12,
              right: 12,
              child: PointerInterceptor(child: _TurnBanner(progress: progress, target: target, toCustomer: toCustomer, failed: _routeFailed)),
            ),
            Positioned(
              bottom: 14,
              left: 12,
              child: PointerInterceptor(
                child: Column(children: [
                  if (!_follow)
                    _MapButton(
                        icon: Icons.navigation_rounded,
                        label: 'تابع موقعي',
                        onTap: () => setState(() => _follow = true)),
                  const SizedBox(height: 10),
                  _MapButton(
                      icon: Icons.zoom_out_map_rounded,
                      label: 'المسار كاملاً',
                      onTap: () {
                        setState(() => _follow = false);
                        _map.currentState?.showAll();
                      }),
                ]),
              ),
            ),
            Positioned(
              bottom: 14,
              right: 12,
              child: PointerInterceptor(
                child: _MapButton(
                    icon: Icons.sos_rounded, label: 'مساعدة', danger: true, onTap: () => SosSheet.show(context)),
              ),
            ),
          ]),
        ),
        Material(
          color: AppColors.surface,
          elevation: 16,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: size.height * 0.56),
            child: SafeArea(
              top: false,
              // الفعل ثابتٌ أسفل الشاشة مهما طالت التفاصيل: لا يُمرَّر بحثاً عنه
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 0),
                    child: _panel(order, toCustomer, target, progress),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
                  child: toCustomer
                      ? SlideToConfirm(
                          key: const ValueKey('deliver'), label: 'اسحب: سلّمت الطلب', onConfirm: () => _deliver(order))
                      : SlideToConfirm(
                          key: const ValueKey('pickup'), label: 'اسحب: استلمت الطلب', onConfirm: () => _pickUp(order)),
                ),
              ]),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _panel(DeliveryOrder order, bool toCustomer, LatLng? target, RouteProgress? progress) {
    final text = Theme.of(context).textTheme;
    final me = _driver.value;
    final address = toCustomer ? order.deliveryAddress : order.restaurantAddress;
    final eta = progress != null
        ? '${formatDuration(progress.remainingSeconds)}، ${formatDistance(progress.remainingMeters)}'
        : me != null && target != null
            ? '${formatDistance(distanceMeters(me, target))} بخطّ مستقيم'
            : null;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      _Stages(toCustomer: toCustomer),
      const SizedBox(height: 14),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (eta != null) Text(eta, style: text.headlineSmall),
            Text((toCustomer ? order.customerName : order.restaurantName) ?? (toCustomer ? 'الزبون' : 'المحل'),
                style: text.titleMedium),
            Text(address ?? 'العنوان غير مسجّل. اتصل للتأكد',
                maxLines: target == null ? 4 : 2,
                overflow: TextOverflow.ellipsis,
                style: text.bodySmall),
          ]),
        ),
        IconButton(
          tooltip: 'تفاصيل الطلب',
          icon: const Icon(Icons.receipt_long_outlined),
          onPressed: () => Navigator.pushNamed(context, AppRoutes.orderDetail, arguments: order.id),
        ),
      ]),
      if (target == null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Tag(toCustomer ? 'لم يحدّد العميل موقعه على الخريطة' : 'لم يحدّد المحل موقعه على الخريطة',
              icon: Icons.location_off_outlined, color: AppColors.warning),
        ),
      const SizedBox(height: 12),
      Row(children: [
        _contact(Icons.call_rounded, 'اتصل', () => CallSheet.show(context, order)),
        const SizedBox(width: 8),
        target == null && address != null
            ? _contact(Icons.travel_explore_rounded, 'ابحث عن العنوان', () => Launch.searchMap(address))
            : _contact(Icons.near_me_outlined, 'خرائط', target == null ? null : () => Launch.navigate(target)),
      ]),
      const SizedBox(height: 12),
      if (toCustomer) ...[
        if (order.notes != null) _note(Icons.sticky_note_2_outlined, order.notes!),
        if (order.inspectionAllowed) _note(Icons.search_rounded, 'للزبون أن يعاين البضاعة قبل الدفع'),
        MoneyPair(order: order),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: _takeProof,
            icon: Icon(_proofPath == null ? Icons.photo_camera_outlined : Icons.check_circle_rounded,
                color: _proofPath == null ? null : AppColors.success),
            label: Text(_proofPath == null ? 'صورة إثبات' : 'أعد الصورة'),
          ),
        ),
      ] else ...[
        _note(Icons.shopping_bag_outlined, order.itemsSummary),
        _note(Icons.flag_outlined, 'ثم إلى العميل: ${order.deliveryAddress ?? 'عنوانه غير مسجّل، اتصل به'}'),
        MoneyPair(order: order),
      ],
    ]);
  }

  Widget _contact(IconData icon, String label, VoidCallback? onPressed) => Expanded(
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 6)),
          onPressed: onPressed,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(children: [Icon(icon, size: 19), const SizedBox(width: 7), Text(label)]),
          ),
        ),
      );

  Widget _note(IconData icon, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 19, color: AppColors.muted),
          const SizedBox(width: 8),
          Expanded(
              child: Text(value,
                  maxLines: 3, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodyMedium)),
        ]),
      );

  Widget _gone(DeliveryOrder? order) => Scaffold(
        appBar: AppBar(),
        body: Center(
          child: MessageState(
            icon: order?.isCompleted ?? false ? Icons.verified_outlined : Icons.info_outline_rounded,
            title: switch (order) {
              final o? when o.isCancelled => 'أُلغي هذا الطلب',
              final o? when o.isCompleted => 'سُلّم هذا الطلب',
              _ => 'لم يعد هذا الطلب معك',
            },
            body: switch (order) {
              final o? when o.isCompleted => null,
              final o? when o.isCancelled => 'لا تكمل الرحلة. إن كانت البضاعة معك فأعدها إلى المحل.',
              _ => 'راجع المحل إن كانت البضاعة معك.',
            },
            action: 'عُد إلى الطلبات',
            onAction: () => Navigator.of(context).popUntil((r) => r.isFirst),
          ),
        ),
      );
}

class _Stages extends StatelessWidget {
  final bool toCustomer;

  const _Stages({required this.toCustomer});

  @override
  Widget build(BuildContext context) {
    Widget stage(String label, bool done, bool now) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              height: 6,
              decoration: BoxDecoration(
                  color: done
                      ? AppColors.ink
                      : now
                          ? AppColors.go
                          : AppColors.line,
                  borderRadius: BorderRadius.circular(3)),
            ),
            const SizedBox(height: 4),
            Text(label,
                style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: now ? FontWeight.w700 : FontWeight.w400,
                    color: now ? AppColors.ink : AppColors.muted)),
          ]),
        );
    return Semantics(
      label: toCustomer ? 'المرحلة الثانية من اثنتين: إلى الزبون' : 'المرحلة الأولى من اثنتين: إلى المحل',
      excludeSemantics: true,
      child: Row(children: [
        stage('إلى المحل', toCustomer, !toCustomer),
        const SizedBox(width: 6),
        stage('إلى الزبون', false, toCustomer),
      ]),
    );
  }
}

class _TurnBanner extends StatelessWidget {
  final RouteProgress? progress;
  final LatLng? target;
  final bool toCustomer;
  final bool failed;

  const _TurnBanner({required this.progress, required this.target, required this.toCustomer, required this.failed});

  @override
  Widget build(BuildContext context) {
    final p = progress;
    final next = p?.next;
    final (icon, title, sub) = switch ((p, next)) {
      (final p?, _) when p.offRoute => (Icons.alt_route_rounded, 'خرجت عن المسار', 'نحسب لك طريقاً جديداً…'),
      (final p?, final step?) => (step.icon, step.instruction, 'بعد ${formatDistance(p.metersToNext)}'),
      (_?, null) => (Icons.flag_rounded, 'وصلت إلى وجهتك', null),
      _ => (
          Icons.route_rounded,
          target == null
              ? (toCustomer ? 'اتبع عنوان العميل المكتوب' : 'اتبع عنوان المحل المكتوب')
              : failed
                  ? 'لم يصل الطريق، الشبكة ضعيفة'
                  : 'نحسب لك الطريق…',
          target == null
              ? 'لا نقطة له على الخريطة. اتصل إن احتجت'
              : failed
                  ? 'اتبع النقطة على الخريطة. نعيد المحاولة وحدنا'
                  : null
        ),
    };
    return Material(
      color: AppColors.ink,
      elevation: 6,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(6, 8, 16, 8),
        child: Row(children: [
          IconButton(
              tooltip: 'رجوع',
              color: Colors.white,
              onPressed: () => Navigator.maybePop(context),
              icon: const Icon(Icons.arrow_back_rounded)),
          Icon(icon, color: AppColors.go, size: 38),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              if (sub != null && next != null && !(p?.offRoute ?? false))
                Text(sub, style: const TextStyle(color: AppColors.go, fontSize: 18, fontWeight: FontWeight.w900, height: 1.4)),
              Text(title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700, height: 1.45)),
              if (sub != null && (next == null || (p?.offRoute ?? false)))
                Text(sub, style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _MapButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool danger;

  const _MapButton({required this.icon, required this.label, required this.onTap, this.danger = false});

  @override
  Widget build(BuildContext context) => Material(
        color: danger ? AppColors.error : AppColors.surface,
        elevation: 4,
        borderRadius: BorderRadius.circular(18),
        child: IconButton(
          tooltip: label,
          onPressed: onTap,
          constraints: const BoxConstraints.tightFor(width: 54, height: 54),
          icon: Icon(icon, color: danger ? Colors.white : AppColors.ink),
        ),
      );
}

class _Finished extends StatelessWidget {
  final DeliveryOrder order;
  final DeliveryOutcome outcome;

  const _Finished({required this.order, required this.outcome});

  @override
  Widget build(BuildContext context) {
    final queued = outcome.result == DeliveryResult.queued;
    final text = Theme.of(context).textTheme;
    final next = context.watch<OrderService>().active.where((o) => o.id != order.id).firstOrNull;
    const white = TextStyle(color: Colors.white, fontSize: 15, height: 1.7);
    return Scaffold(
      backgroundColor: AppColors.ink,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Spacer(),
            TweenAnimationBuilder(
              tween: Tween(begin: MediaQuery.disableAnimationsOf(context) ? 1.0 : 0.6, end: 1.0),
              duration: const Duration(milliseconds: 420),
              curve: Curves.easeOutBack,
              builder: (_, v, child) => Transform.scale(scale: v, child: child),
              child: Icon(queued ? Icons.cloud_done_outlined : Icons.check_circle_rounded, color: AppColors.go, size: 84),
            ),
            const SizedBox(height: 18),
            Text(queued ? 'التسليم محفوظ' : 'سُلّم الطلب',
                textAlign: TextAlign.center, style: text.displaySmall?.copyWith(color: Colors.white)),
            const SizedBox(height: 8),
            Text(
              queued
                  ? 'الشبكة ضعيفة. يُرسل وحده عند عودتها، ولا تحتاج أن تعيد شيئاً.'
                  : order.deliveryFeeUnset
                      ? 'لم يحدّد المحل أجرة هذا التوصيل. راجعه بشأنها.'
                      : 'أجرتك ${Money.format(order.driverFee)}، أُضيفت إلى أرباحك.',
              textAlign: TextAlign.center,
              style: white,
            ),
            if (order.needsCollection || order.paymentCollected)
              Text(
                  order.paymentMethod == 'sham_cash'
                      ? 'حوّل العميل ${Money.format(order.amountDue)} شام كاش.'
                      : 'أخذت من العميل ${Money.format(order.amountDue)}.',
                  textAlign: TextAlign.center,
                  style: white),
            const Spacer(),
            if (next != null) ...[
              BusyButton(
                  label: 'إلى الطلب التالي #${next.orderNumber}',
                  go: true,
                  onPressed: () => TripScreen.open(context, next.id, replace: true)),
              TextButton(
                  style: TextButton.styleFrom(foregroundColor: Colors.white),
                  onPressed: () => Navigator.of(context).popUntil((r) => r.isFirst),
                  child: const Text('عُد إلى الطلبات')),
            ] else
              BusyButton(
                  label: 'عُد إلى الطلبات',
                  go: true,
                  onPressed: () => Navigator.of(context).popUntil((r) => r.isFirst)),
          ]),
        ),
      ),
    );
  }
}
