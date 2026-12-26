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
              body: 'ربما سبقك إليه سائق آخر أو ألغاه المحل.',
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
            Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(Money.format(order.deliveryFee), style: text.headlineSmall),
                  Text('رسوم التوصيل', style: text.bodySmall),
                ]),
              ),
              Tag(OrderStatusHelper.getLabel(order.status),
                  icon: OrderStatusHelper.getIcon(order.status), color: OrderStatusHelper.getColor(order.status)),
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
            if (order.subtotal > 0) _line(context, 'الأصناف', order.subtotal),
            if (order.discountAmount > 0) _line(context, 'الخصم', -order.discountAmount),
            if (order.deliveryFee > 0) _line(context, 'التوصيل', order.deliveryFee),
            if (order.depositPaid > 0) _line(context, 'عربون مدفوع', -order.depositPaid),
            const SizedBox(height: 4),
            Row(children: [
              Expanded(child: Text(order.needsCollection ? 'تقبض من الزبون' : 'الإجمالي', style: text.titleMedium)),
              Text(Money.format(order.needsCollection ? order.amountDue : order.total), style: text.titleLarge),
            ]),
            const SizedBox(height: 6),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Tag(order.isPaid ? 'مدفوع' : PaymentHelper.label(order.paymentMethod),
                  icon: PaymentHelper.icon(order.paymentMethod),
                  color: order.isPaid ? AppColors.success : AppColors.ink),
            ),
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

  Widget _line(BuildContext context, String label, double amount) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          Expanded(child: Text(label, style: Theme.of(context).textTheme.bodySmall)),
          Text(Money.format(amount), style: Theme.of(context).textTheme.bodySmall),
        ]),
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
      child = BusyButton(
        label: orders.active.isEmpty ? 'اقبل الطلب' : 'أكمل طلبك الحالي أولاً',
        go: true,
        busy: orders.acceptingId == order.id,
        onPressed: orders.active.isNotEmpty || orders.acceptingId != null
            ? null
            : () => acceptOrder(context, order.id, replace: true),
      );
    } else if (order.stage == TripStage.waiting) {
      child = const BusyButton(label: 'المحل يحضّره', onPressed: null);
    }
    if (child == null) return null;
    return Material(
      color: AppColors.surface,
      elevation: 12,
      child: SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 12), child: child)),
    );
  }
}
