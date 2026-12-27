import 'dart:async';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';
import 'package:provider/provider.dart';

import '../models/order_model.dart';
import '../services/delivery_outbox.dart';
import '../services/driver_session.dart';
import '../services/inbox_service.dart';
import '../services/location_service.dart';
import '../services/order_service.dart';
import '../utils/constants.dart';
import '../utils/formatters.dart';
import '../utils/geo.dart';
import '../widgets/order_cards.dart';
import '../widgets/order_money.dart';
import '../widgets/sham_map.dart';
import '../widgets/trip_strip.dart' show OrderRoute;
import '../widgets/ui.dart';
import 'notifications_screen.dart';
import 'trip_screen.dart';

/// يقبل الطلب ويفتح رحلته. موحَّدٌ بين البطاقة والتفاصيل.
Future<void> acceptOrder(BuildContext context, String id, {bool replace = false}) async {
  final result = await context.read<OrderService>().accept(id);
  if (!context.mounted) return;
  if (!result.ok) {
    showNotice(context, result.message ?? 'تعذّر قبول الطلب', error: true);
    return;
  }
  await TripScreen.open(context, id, replace: replace);
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const _sheetMin = 0.30, _sheetInitial = 0.52, _sheetOffer = 0.66, _sheetMax = 0.92;
  final _map = GlobalKey<ShamMapState>();
  final _driver = ValueNotifier<LatLng?>(null);
  final _sheet = DraggableScrollableController();
  late final OrderService _orders = context.read<OrderService>();
  StreamSubscription<DeliveryOrder>? _incoming;
  bool _raised = false;
  late final LocationService _location = context.read<LocationService>();

  @override
  void initState() {
    super.initState();
    _location.position.addListener(_onPosition);
    _onPosition();
    _location.locate();
    _incoming = _orders.newOrders.listen((_) => _raise(true));
    _orders.addListener(_onOrders);
    _onOrders();
  }

  /// عرضٌ واحد ويداه فارغتان: البطاقة والخريطة وزرّ القبول كلها له
  DeliveryOrder? get _focus {
    if (_orders.active.isNotEmpty) return null;
    final open = [..._orders.assigned, ..._orders.available];
    return open.length == 1 ? open.single : null;
  }

  void _onOrders() {
    final waiting = _orders.available.isNotEmpty || _orders.assigned.isNotEmpty;
    if (_raised && !waiting) _raise(false);
    // فتح التطبيق والعرض قائم
    if (!_raised && waiting && _orders.active.isEmpty) _raise(true);
  }

  /// التفاصيل تحت طيّة اللوحة، والمهلة ثوانٍ: ترتفع لها وتعود بعدها. ومع عرضٍ
  /// واحد يبقى طريقه ظاهراً فوقها
  void _raise(bool up) {
    _raised = up;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_sheet.isAttached) {
        _raised = false; // تُعاد مع أول تحديث
        return;
      }
      _sheet.animateTo(
          !up
              ? _sheetInitial
              : _focus != null
                  ? _sheetOffer
                  : _sheetMax,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic);
    });
  }

  void _onPosition() => _driver.value = _location.latLng;

  @override
  void dispose() {
    _location.position.removeListener(_onPosition);
    _incoming?.cancel();
    _orders.removeListener(_onOrders);
    _sheet.dispose();
    _driver.dispose();
    super.dispose();
  }

  Future<void> _toggle(bool value) async {
    final error = await context.read<DriverSession>().setOnline(value);
    if (error != null && mounted) showNotice(context, error, error: true);
  }

  void _open(DeliveryOrder order) => order.isDelivering
      ? TripScreen.open(context, order.id)
      : Navigator.pushNamed(context, AppRoutes.orderDetail, arguments: order.id);

  /// الأقرب أولاً؛ وبلا موقع: الأقدم انتظاراً
  List<DeliveryOrder> _sorted(List<DeliveryOrder> orders) {
    final me = _driver.value;
    double rank(DeliveryOrder o) =>
        me == null || o.pickupPoint == null ? double.infinity : distanceMeters(me, o.pickupPoint!);
    return orders.toList()
      ..sort((a, b) {
        final byDistance = rank(a).compareTo(rank(b));
        return byDistance != 0 ? byDistance : a.createdAt.compareTo(b.createdAt);
      });
  }

  /// دبوسٌ لكل مكان لا لكل طلب: عشرة طلباتٍ من محلٍّ واحد دبابيسها متطابقة
  /// المواضع، فلا يُرى منها إلا الأخير
  List<MapPin> _pins(OrderService orders) {
    if (_focus case final offer?) {
      return [
        if (offer.pickupPoint case final at?)
          MapPin(id: offer.id, at: at, kind: PinKind.store, label: offer.restaurantName ?? 'المحل'),
        if (offer.dropPoint case final at?)
          MapPin(id: '${offer.id}-drop', at: at, kind: PinKind.customer, label: 'الزبون'),
      ];
    }
    final byPlace = <(LatLng, PinKind), List<DeliveryOrder>>{};
    for (final o in [...orders.active, ...orders.assigned, ...orders.available]) {
      final at = o.target;
      if (at == null) continue;
      final kind = o.stage == TripStage.toCustomer ? PinKind.customer : PinKind.store;
      byPlace.putIfAbsent((at, kind), () => []).add(o);
    }
    return [
      for (final MapEntry(key: (at, kind), value: here) in byPlace.entries)
        MapPin(
          id: here.first.id,
          at: at,
          kind: kind,
          label: here.length > 1
              ? counted(here.length, 'طلب', 'طلبان', 'طلبات')
              : kind == PinKind.customer
                  ? here.first.customerName ?? 'الزبون'
                  : here.first.isDelivering
                      ? here.first.restaurantName ?? 'المحل'
                      : here.first.driverFeeLabel,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final orders = context.watch<OrderService>();
    final session = context.watch<DriverSession>();
    final outbox = context.watch<DeliveryOutbox>();
    context.watch<LocationService>();
    final focus = _focus;

    return LayoutBuilder(builder: (context, box) {
      final top = MediaQuery.paddingOf(context).top;
      return Stack(children: [
        Positioned.fill(
          // خريطةٌ واحدة حيّة في كل لحظة: هاتفٌ بذاكرة صغيرة لا يحمل اثنتين
          child: ValueListenableBuilder(
            valueListenable: TripScreen.isOpen,
            builder: (context, tripOpen, _) => tripOpen
                ? const ColoredBox(color: Color(0xFFE7ECE4))
                : OrderRoute(
                    order: focus,
                    builder: (context, route, _) => ShamMap(
                      key: _map,
                      pins: _pins(orders),
                      driver: _driver,
                      route: route?.points ?? const [],
                      padding: EdgeInsets.only(
                          top: top + 64, bottom: box.maxHeight * (focus == null ? _sheetInitial : _sheetOffer)),
                      onPinTap: (id) {
                        final order = orders.find(id.replaceFirst('-drop', ''));
                        if (order != null) _open(order);
                      },
                    ),
                  ),
          ),
        ),
        Positioned(
          top: top + 10,
          left: 14,
          right: 14,
          child: PointerInterceptor(
            child: Column(children: [
              Row(children: [
                Expanded(child: _ShiftSwitch(session: session, onChanged: _toggle)),
                const SizedBox(width: 10),
                _Bell(),
              ]),
              if (session.hasNoNetwork) const Padding(padding: EdgeInsets.only(top: 8), child: _OfflineBanner()),
            ]),
          ),
        ),
        Positioned(
          bottom: box.maxHeight * _sheetInitial + 14,
          left: 14,
          child: PointerInterceptor(
            child: _RoundButton(
              icon: Icons.my_location_rounded,
              tooltip: 'أظهر موقعي والطلبات',
              onTap: () async {
                await _location.check(request: true);
                await _location.locate();
                await _map.currentState?.showAll();
              },
            ),
          ),
        ),
        DraggableScrollableSheet(
          controller: _sheet,
          initialChildSize: _sheetInitial,
          minChildSize: _sheetMin,
          maxChildSize: _sheetMax,
          snap: true,
          snapSizes: const [_sheetInitial, _sheetOffer],
          builder: (context, scroll) => PointerInterceptor(
            child: DecoratedBox(
              decoration: const BoxDecoration(
                color: AppColors.paper,
                borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
                boxShadow: [BoxShadow(color: Color(0x26000000), blurRadius: 24, offset: Offset(0, -4))],
              ),
              child: ClipRRect(
                borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                child: RefreshIndicator(
                  onRefresh: orders.refresh,
                  child: ValueListenableBuilder(
                    valueListenable: _driver,
                    builder: (context, me, _) => ListView(
                      controller: scroll,
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.fromLTRB(16, 10, 16, focus == null ? 24 : 108),
                      children: [
                        Center(
                          child: Container(
                              width: 42,
                              height: 5,
                              decoration:
                                  BoxDecoration(color: AppColors.line, borderRadius: BorderRadius.circular(3))),
                        ),
                        const SizedBox(height: 14),
                        ..._content(orders, session, outbox, me),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        // تحت الإبهام مهما مُرّرت التفاصيل
        if (focus != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: PointerInterceptor(
              child: Material(
                color: AppColors.surface,
                elevation: 12,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: OfferActions(
                    offer: focus.offer,
                    accepting: orders.acceptingId == focus.id,
                    onAccept: orders.acceptingId != null ? null : () => acceptOrder(context, focus.id),
                    onDecline: () => orders.decline(focus.id),
                  ),
                ),
              ),
            ),
          ),
      ]);
    });
  }

  List<Widget> _content(OrderService orders, DriverSession session, DeliveryOutbox outbox, LatLng? me) {
    final active = orders.active;
    final assigned = orders.assigned;
    final offers = _sorted(orders.available);
    final accepting = orders.acceptingId;
    const gap = SizedBox(height: 12);

    Widget offer(DeliveryOrder o) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: OfferCard(
            key: ValueKey(o.id),
            order: o,
            driver: me,
            accepting: accepting == o.id,
            actionsElsewhere: _focus != null,
            blockedReason: active.isNotEmpty ? 'أكمل طلبك الحالي لتقبل هذا' : null,
            onAccept: accepting != null ? null : () => acceptOrder(context, o.id),
            onDecline: () => orders.decline(o.id),
            onOpen: () => _open(o),
          ),
        );

    return [
      for (final entry in outbox.entries) ...[
        OutboxCard(
          entry: entry,
          onRetry: () => outbox.retry(entry.orderId),
          onDismiss: () => outbox.remove(entry.orderId),
        ),
        gap,
      ],
      if (_location.access == LocationAccess.deniedForever || _location.access == LocationAccess.serviceOff) ...[
        _LocationCard(location: _location),
        gap,
      ],
      if (!orders.loaded)
        orders.error == null
            ? const SkeletonList(count: 2, height: 190)
            : MessageState(
                icon: Icons.cloud_off_rounded,
                title: orders.error!,
                action: 'إعادة المحاولة',
                onAction: orders.refresh)
      else ...[
        if (orders.error != null) ...[
          Text(
              '${orders.error}. هذه آخر قائمة وصلت ${DateFmt.relative(orders.updatedAt?.toIso8601String())}، ونحاول وحدنا',
              style: Theme.of(context).textTheme.bodySmall),
          gap,
        ],
        for (final o in active) ...[ActiveCard(order: o, driver: me, onOpen: () => _open(o)), gap],
        // عرضٌ وحيد لا يحتاج عنواناً فوقه، ومكانه للتفاصيل
        if (assigned.isNotEmpty && _focus == null) _heading('معيّنة لك', assigned.length),
        ...assigned.map(offer),
        if (offers.length == 1 && _focus == null)
          _heading('طلب جديد لك')
        else if (offers.length > 1)
          _heading(me == null ? 'طلبات متاحة' : 'طلبات متاحة، الأقرب أولاً', offers.length),
        ...offers.map(offer),
        // خارج النوبة تُقال الحال ولو كان في يده طلبٌ يوصله
        if (session.isSwitching && offers.isEmpty && assigned.isEmpty)
          const SkeletonList(count: 1, height: 190)
        else if (!session.isOnline || (active.isEmpty && assigned.isEmpty && offers.isEmpty))
          session.isOnline
              ? const MessageState(
                  icon: Icons.radar_rounded,
                  title: 'لا طلبات الآن',
                  body: 'أبقِ التطبيق متصلاً. نرنّ لك حين يصل طلب، ولك 20 ثانية لقبوله.')
              : MessageState(
                  icon: Icons.nights_stay_outlined,
                  title: 'أنت خارج النوبة',
                  body: orders.waiting > 0
                      ? '${counted(orders.waiting, 'طلب جاهز ينتظر', 'طلبان جاهزان ينتظران', 'طلبات جاهزة تنتظر')} سائقاً. ابدأ نوبتك ليصلك.'
                      : 'لا تظهر لك طلبات ولا تُقبل حتى تبدأ نوبتك.',
                  action: 'ابدأ النوبة',
                  onAction: session.isSwitching ? null : () => _toggle(true)),
      ],
    ];
  }

  Widget _heading(String title, [int? count]) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 10),
        child: Text(count == null ? title : '$title ($count)', style: Theme.of(context).textTheme.titleMedium),
      );
}

class _ShiftSwitch extends StatelessWidget {
  final DriverSession session;
  final ValueChanged<bool> onChanged;

  const _ShiftSwitch({required this.session, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final online = session.isOnline;
    return Material(
      color: online ? AppColors.ink : AppColors.surface,
      elevation: 3,
      shadowColor: Colors.black38,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: session.isSwitching ? null : () => onChanged(!online),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(18, 4, 10, 4),
          child: Row(children: [
            Expanded(
              child: Text(
                session.isSwitching
                    ? 'لحظة…'
                    : online
                        ? 'متصل، تصلك الطلبات'
                        : 'غير متصل',
                style: TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w700, color: online ? Colors.white : AppColors.ink),
              ),
            ),
            Semantics(
              label: online ? 'إنهاء النوبة' : 'بدء النوبة',
              child: Switch(
                value: online,
                onChanged: session.isSwitching ? null : onChanged,
                activeThumbColor: AppColors.ink,
                activeTrackColor: AppColors.go,
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _RoundButton({required this.icon, required this.tooltip, required this.onTap});

  @override
  Widget build(BuildContext context) => Material(
        color: AppColors.surface,
        elevation: 3,
        shadowColor: Colors.black38,
        borderRadius: BorderRadius.circular(18),
        child: IconButton(
          tooltip: tooltip,
          onPressed: onTap,
          icon: Icon(icon, color: AppColors.ink),
          constraints: const BoxConstraints.tightFor(width: 54, height: 54),
        ),
      );
}

class _Bell extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final unread = context.select<InboxService, int>((i) => i.unread);
    return Badge(
      isLabelVisible: unread > 0,
      label: Text(unread > 99 ? '99+' : '$unread'),
      backgroundColor: AppColors.error,
      offset: const Offset(-2, 2),
      child: _RoundButton(
        icon: Icons.notifications_none_rounded,
        tooltip: unread > 0 ? 'الإشعارات، $unread غير مقروء' : 'الإشعارات',
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const NotificationsScreen())),
      ),
    );
  }
}

class _OfflineBanner extends StatelessWidget {
  const _OfflineBanner();

  @override
  Widget build(BuildContext context) => const Panel(
        color: AppColors.warningSoft,
        padding: EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        child: Row(children: [
          Icon(Icons.wifi_off_rounded, size: 20, color: AppColors.warning),
          SizedBox(width: 10),
          Expanded(
              child: Text('الإنترنت مقطوع أو ضعيف. ما تسلّمه يُحفظ ويُرسل وحده',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
        ]),
      );
}

class _LocationCard extends StatelessWidget {
  final LocationService location;

  const _LocationCard({required this.location});

  @override
  Widget build(BuildContext context) {
    final off = location.access == LocationAccess.serviceOff;
    return Panel(
      color: AppColors.warningSoft,
      borderColor: AppColors.warning.withValues(alpha: 0.3),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(off ? 'خدمة الموقع مطفأة' : 'الموقع محجوب عن التطبيق', style: Theme.of(context).textTheme.titleMedium),
        Text('بلا موقعك لا نرتّب الطلبات الأقرب ولا نرسم لك الطريق.', style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 10),
        OutlinedButton(
            onPressed: location.openSettings, child: Text(off ? 'شغّل الموقع' : 'افتح إعدادات التطبيق')),
      ]),
    );
  }
}
