import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/order_model.dart';
import '../services/inbox_service.dart';
import '../services/order_service.dart';
import '../services/push_service.dart';
import '../utils/constants.dart';
import '../utils/formatters.dart';
import '../widgets/order_money.dart';
import '../widgets/ui.dart';
import 'account_screen.dart';
import 'earnings_screen.dart';
import 'history_screen.dart';
import 'home_screen.dart';
import 'notifications_screen.dart';
import 'trip_screen.dart';

/// الهيكل: أربع وجهات، وتنبيه الطلب الجديد أينما كان السائق.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  int _tab = 0;
  final Set<int> _opened = {0};
  final AudioPlayer _player = AudioPlayer();
  late final StreamSubscription<DeliveryOrder> _newOrders;
  late final StreamSubscription<DeliveryOrder> _cancellations;
  late final OrderService _orders = context.read<OrderService>();

  /// الطلب الذي يرنّ الهاتف له الآن
  String? _ringing;
  Timer? _buzz;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _newOrders = _orders.newOrders.listen(_onNewOrder);
    _cancellations = _orders.cancellations.listen(_onCancelled);
    _orders.addListener(_onOrders);
    PushService.onOpened = _onPushOpened;
  }

  @override
  void dispose() {
    PushService.onOpened = null;
    WidgetsBinding.instance.removeObserver(this);
    _orders.removeListener(_onOrders);
    _buzz?.cancel();
    _newOrders.cancel();
    _cancellations.cancel();
    _player.dispose();
    super.dispose();
  }

  void _select(int i) => setState(() {
        _tab = i;
        _opened.add(i);
      });

  void _onNewOrder(DeliveryOrder order) {
    if (!mounted) return;
    final offer = order.offer;
    if (offer == null) {
      HapticFeedback.heavyImpact();
      _play('sounds/order_offer.mp3');
    } else if (_inFront) {
      _ring(order.id);
    } else {
      final from = order.restaurantName ?? 'المحل';
      unawaited(PushService.showOffer(
          orderId: order.id,
          title: 'طلب جديد من $from',
          body: order.driverFee > 0 ? 'أجرتك ${Money.format(order.driverFee)}' : 'افتحه لتقبله',
          remaining: offer.remaining));
    }
    // البطاقة أمامه في شاشة الطلبات، ولا تُغطّى بشريطٍ يقول الشيء نفسه
    if (_tab == 0 && (ModalRoute.of(context)?.isCurrent ?? true)) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: offer?.remaining ?? const Duration(seconds: 8),
        content: Text(order.deliveryFeeUnset
            ? 'طلب جديد من ${order.restaurantName ?? 'المحل'}'
            : 'طلب جديد من ${order.restaurantName ?? 'المحل'}: ${Money.format(order.driverFee)}'),
        action: SnackBarAction(
          label: 'اعرضه',
          textColor: AppColors.go,
          onPressed: () => Navigator.of(context).pushNamed(AppRoutes.orderDetail, arguments: order.id),
        ),
      ));
  }

  /// رحلةٌ أُلغيت: شاشتها تتبدّل وحدها، وغيرها يُغطّى بتنبيهٍ يُقرأ ويُغلق
  void _onCancelled(DeliveryOrder order) {
    if (!mounted) return;
    HapticFeedback.heavyImpact();
    _play('sounds/notification.mp3');
    if (TripScreen.isOpen.value) return;
    unawaited(showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.cancel_outlined, color: AppColors.error, size: 40),
        title: const Text('أُلغي هذا الطلب'),
        content: Text('طلب ${orderRef(order.orderNumber)} من ${order.restaurantName ?? 'المحل'}. لا تكمل الرحلة، '
            'وإن كانت البضاعة معك فأعدها إلى المحل.'),
        actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('فهمت'))],
      ),
    ));
  }

  bool get _inFront {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  void _play(String sound, {ReleaseMode mode = ReleaseMode.stop}) => unawaited(_player
      .setReleaseMode(mode)
      .then((_) => _player.play(AssetSource(sound)))
      .catchError((Object e) => debugPrint('sound: $e')));

  /// يرنّ حتى يُقبل أو يُرفض أو تنتهي مهلته
  void _ring(String id) {
    _ringing = id;
    _play('sounds/order_offer.mp3', mode: ReleaseMode.loop);
    _buzz?.cancel();
    HapticFeedback.heavyImpact();
    _buzz = Timer.periodic(const Duration(seconds: 1), (_) => HapticFeedback.heavyImpact());
  }

  void _silence() {
    _ringing = null;
    _buzz?.cancel();
    _buzz = null;
    unawaited(_player.stop().catchError((Object e) => debugPrint('sound: $e')));
  }

  String? _offered;

  void _onOrders() {
    final id = _orders.pendingOffer?.id;
    if (_ringing != null && _ringing != id) _silence();
    if (_offered != null && _offered != id) {
      unawaited(PushService.clearOffer(_offered!));
      ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    }
    _offered = id;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _silence();
    } else if (state == AppLifecycleState.resumed && _ringing == null) {
      final offered = _orders.pendingOffer;
      if (offered == null) return;
      unawaited(PushService.clearOffer(offered.id));
      _ring(offered.id);
    }
  }

  Future<void> _onPushOpened(Map<String, dynamic> data) async {
    if (!mounted) return;
    final navigator = Navigator.of(context);
    unawaited(context.read<InboxService>().refreshUnread());
    if (data['broadcastId'] != null) {
      unawaited(navigator.push(MaterialPageRoute(builder: (_) => const NotificationsScreen())));
      return;
    }
    final orders = context.read<OrderService>();
    await orders.refresh();
    if (!mounted) return;
    _select(0);
    final id = data['orderId']?.toString();
    if (id != null && orders.find(id) != null) {
      unawaited(navigator.pushNamed(AppRoutes.orderDetail, arguments: id));
    } else if (id != null && !orders.isOnline) {
      showNotice(context, 'أنت غير متصل. ابدأ نوبتك لترى الطلب');
    }
  }

  @override
  Widget build(BuildContext context) {
    // الشاشة تُبنى عند أول زيارة: لا نداء سجلٍّ لمن لم يفتحه
    const screens = [HomeScreen(), HistoryScreen(), EarningsScreen(), AccountScreen()];
    return PopScope(
      canPop: _tab == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _select(0);
      },
      child: Scaffold(
        body: IndexedStack(
          index: _tab,
          children: [
            for (var i = 0; i < screens.length; i++) _opened.contains(i) ? screens[i] : const SizedBox.shrink(),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: _select,
          destinations: const [
            NavigationDestination(icon: Icon(Icons.map_outlined), selectedIcon: Icon(Icons.map_rounded), label: 'الطلبات'),
            NavigationDestination(icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long_rounded), label: 'السجل'),
            NavigationDestination(icon: Icon(Icons.payments_outlined), selectedIcon: Icon(Icons.payments_rounded), label: 'الأرباح'),
            NavigationDestination(icon: Icon(Icons.person_outline_rounded), selectedIcon: Icon(Icons.person_rounded), label: 'حسابي'),
          ],
        ),
      ),
    );
  }
}
