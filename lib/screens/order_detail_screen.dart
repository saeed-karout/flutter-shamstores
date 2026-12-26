import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/order_model.dart';
import '../services/driver_session.dart';
import '../services/location_service.dart';
import '../services/order_service.dart';
import '../utils/constants.dart';
import '../utils/formatters.dart';
import '../widgets/call_sheet.dart';
import '../widgets/order_cards.dart';
import '../widgets/order_money.dart';
import '../widgets/ui.dart';
import 'home_screen.dart';
import 'trip_screen.dart';

class OrderDetailScreen extends StatelessWidget {
  final String orderId;

  const OrderDetailScreen({super.key, required this.orderId});

  @override
  Widget build(BuildContext context) {
    final orders = context.watch<OrderService>();
    final order = orders.find(orderId);
    if (order == null) {
      final session = context.watch<DriverSession>();
      if (orders.loaded && !session.isOnline) return _offline(context, session);
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: MessageState(
              icon: Icons.inventory_2_outlined,
              title: 'لم يعد هذا الطلب متاحاً',
              body: 'انتهت مهلة قبوله أو ألغاه المحل. إن لم يأخذه أحد يعود إليك.',
              action: 'عُد إلى الطلبات',
              onAction: () => Navigator.of(context).popUntil((r) => r.isFirst)),
        ),
      );
    }

    final text = Theme.of(context).textTheme;
    // رقم الزبون لمن يحمل طلبه فقط، لا لكل من تصفّح العروض ولا بعد التسليم
    final showCustomer = order.isDelivering;
    return Scaffold(
      appBar: AppBar(title: Text('طلب #${order.orderNumber}')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
        Panel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            MoneyPair(order: order),
            const SizedBox(height: 12),
            Wrap(spacing: 6, runSpacing: 6, children: [
              Tag(OrderStatusHelper.getLabel(order.status),
                  icon: OrderStatusHelper.getIcon(order.status), color: OrderStatusHelper.getColor(order.status)),
              Tag(PaymentHelper.label(order.paymentMethod), icon: PaymentHelper.icon(order.paymentMethod)),
            ]),
            const SizedBox(height: 16),
            RouteLines(
                order: order, driver: order.stage == TripStage.done ? null : context.read<LocationService>().latLng),
            const SizedBox(height: 10),
            Text(DateFmt.dateTime(order.createdAt), style: text.bodySmall),
          ]),
        ),
        if (showCustomer) ...[
          const SizedBox(height: 12),
          ContactTile(
              action: 'اتصل بالعميل',
              name: order.customerName,
              phone: order.customerPhone,
              icon: Icons.person_rounded,
              whatsApp: true),
          const SizedBox(height: 8),
          ContactTile(
              action: 'اتصل بالمتجر',
              name: order.restaurantName,
              phone: order.restaurantPhone,
              icon: Icons.storefront_rounded),
        ],
        if (order.notes != null || order.inspectionAllowed || order.isGift) ...[
          const SizedBox(height: 12),
          Panel(
            color: AppColors.warningSoft,
            borderColor: AppColors.warning.withValues(alpha: 0.25),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (order.notes != null) Text(order.notes!, style: text.bodyLarge),
              if (order.inspectionAllowed) const Text('للزبون أن يعاين البضاعة قبل الدفع'),
              if (order.isGift)
                Text(order.hidePrices ? 'هدية: لا تذكر السعر أمام المستلم' : 'هذا الطلب هدية'),
            ]),
          ),
        ],
        const SizedBox(height: 12),
        Panel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('الأصناف (${order.itemCount})', style: text.titleMedium),
            const SizedBox(height: 8),
            if (order.items.isEmpty) Text('لا تفاصيل للأصناف', style: text.bodySmall),
            for (final item in order.items)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(
                      width: 38,
                      child: Text('${item.quantity}×',
                          textDirection: TextDirection.ltr, style: const TextStyle(fontWeight: FontWeight.w700))),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text([item.itemName, if (item.size != null) item.size!].join('، ')),
                      if (item.notes != null) Text(item.notes!, style: text.bodySmall),
                    ]),
                  ),
                  Text(Money.format(item.price * item.quantity), style: text.bodySmall),
                ]),
              ),
            const Divider(height: 24),
            MoneyBill(order: order),
          ]),
        ),
      ]),
      bottomNavigationBar: _action(context, orders, order),
    );
  }

  /// انتهت نوبته والتفاصيل مفتوحة، أو فتحها من إشعار
  Widget _offline(BuildContext context, DriverSession session) => Scaffold(
        appBar: AppBar(),
        body: Center(
          child: MessageState(
              icon: Icons.nights_stay_outlined,
              title: 'أنت خارج النوبة',
              body: 'ابدأ نوبتك لترى الطلب وتقبله.',
              action: 'ابدأ النوبة',
              onAction: session.isSwitching
                  ? null
                  : () async {
                      final error = await session.setOnline(true);
                      if (error != null && context.mounted) showNotice(context, error, error: true);
                    }),
        ),
      );

  Widget? _action(BuildContext context, OrderService orders, DeliveryOrder order) {
    Widget? child;
    if (order.isDelivering) {
      child = BusyButton(
        label: 'تابع الرحلة',
        icon: Icons.navigation_rounded,
        onPressed: () {
          // جاء من الرحلة نفسها؟ يعود إليها بدل أن يفتح نسخةً ثانية فوقها
          if (TripScreen.isOpen.value) {
            Navigator.pop(context);
          } else {
            TripScreen.open(context, order.id, replace: true);
          }
        },
      );
    } else if (order.isReady) {
      child = orders.active.isNotEmpty
          ? const BusyButton(label: 'أكمل طلبك الحالي أولاً', go: true, onPressed: null)
          : OfferActions(
              offer: order.offer,
              accepting: orders.acceptingId == order.id,
              onAccept: orders.acceptingId != null ? null : () => acceptOrder(context, order.id, replace: true),
              onDecline: () {
                unawaited(orders.decline(order.id));
                Navigator.of(context).popUntil((r) => r.isFirst);
              },
            );
    }
    if (child == null) return null;
    return Material(
      color: AppColors.surface,
      elevation: 12,
      child: SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 12), child: child)),
    );
  }
}
