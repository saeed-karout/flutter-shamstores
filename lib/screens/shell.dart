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
import '../widgets/ui.dart';
import 'account_screen.dart';
import 'earnings_screen.dart';
import 'history_screen.dart';
import 'home_screen.dart';
import 'notifications_screen.dart';

/// الهيكل: أربع وجهات، وتنبيه الطلب الجديد أينما كان السائق.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _tab = 0;
  final Set<int> _opened = {0};
  final AudioPlayer _player = AudioPlayer();
  late final StreamSubscription<DeliveryOrder> _newOrders;

  @override
  void initState() {
    super.initState();
    _newOrders = context.read<OrderService>().newOrders.listen(_onNewOrder);
    PushService.onOpened = _onPushOpened;
  }

  @override
  void dispose() {
    PushService.onOpened = null;
    _newOrders.cancel();
    _player.dispose();
    super.dispose();
  }

  void _select(int i) => setState(() {
        _tab = i;
        _opened.add(i);
      });

  void _onNewOrder(DeliveryOrder order) {
    if (!mounted) return;
    HapticFeedback.heavyImpact();
    _player.play(AssetSource('sounds/notification.mp3')).catchError((Object e) => debugPrint('sound: $e'));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 8),
        content: Text(order.isReady && !order.isAvailable
            ? 'طلبك جاهز للاستلام من ${order.restaurantName ?? 'المحل'}'
            : 'طلب جديد من ${order.restaurantName ?? 'المحل'}: ${Money.format(order.deliveryFee)}'),
        action: SnackBarAction(
          label: 'اعرضه',
          textColor: AppColors.go,
          onPressed: () => Navigator.of(context).pushNamed(AppRoutes.orderDetail, arguments: order.id),
        ),
      ));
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
