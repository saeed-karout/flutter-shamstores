import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import '../widgets/thumbnail.dart';
import '../widgets/trip_strip.dart';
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
    final driver = order.stage == TripStage.done ? null : context.read<LocationService>().latLng;
    const gap = SizedBox(height: 12);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppColors.ink,
        foregroundColor: Colors.white,
        titleTextStyle: Theme.of(context).appBarTheme.titleTextStyle?.copyWith(color: Colors.white),
        systemOverlayStyle: SystemUiOverlayStyle.light,
        title: Text('طلب ${orderRef(order.orderNumber)}'),
      ),
      body: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        Container(
          decoration: const BoxDecoration(
              color: AppColors.ink, borderRadius: BorderRadius.vertical(bottom: Radius.circular(28))),
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            BusinessLine(order: order, detail: DateFmt.dateTime(order.createdAt)),
            const SizedBox(height: 14),
            OfferFigures(order: order),
            const SizedBox(height: 12),
            Wrap(spacing: 6, runSpacing: 6, children: [
              _chip(OrderStatusHelper.getLabel(order.status), OrderStatusHelper.getIcon(order.status)),
              _chip(PaymentHelper.label(order.paymentMethod), PaymentHelper.icon(order.paymentMethod)),
              if (order.isGift) _chip('هدية', Icons.card_giftcard_rounded),
            ]),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Panel(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
              child: OrderRoute(
                order: order,
                driver: driver,
                builder: (_, route, approach) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  TripStrip(order: order, driver: driver, route: route, approach: approach),
                  const Divider(height: 29),
                  _Steps(order: order, named: showCustomer),
                ]),
              ),
            ),
            if (order.notes != null) ...[
              gap,
              Panel(
                color: AppColors.warningSoft,
                borderColor: AppColors.warning.withValues(alpha: 0.25),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('ملاحظة العميل', style: text.titleSmall?.copyWith(color: AppColors.warning)),
                  Text(order.notes!, style: text.bodyLarge),
                ]),
              ),
            ],
            if (showCustomer) ...[
              gap,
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
            gap,
            Panel(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('الأصناف (${order.itemCount})', style: text.titleLarge),
                const SizedBox(height: 6),
                if (order.items.isEmpty) Text('لا تفاصيل للأصناف', style: text.bodySmall),
                for (final item in order.items) _ItemRow(item: item, order: order),
              ]),
            ),
            gap,
            Panel(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('الحساب', style: text.titleLarge),
                const SizedBox(height: 6),
                MoneyBill(order: order),
              ]),
            ),
          ]),
        ),
      ]),
      bottomNavigationBar: _action(context, orders, order),
    );
  }

  static Widget _chip(String label, IconData icon) =>
      Tag(label, icon: icon, color: Colors.white, background: AppColors.inkSoft);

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

/// الطلب مشروحاً بترتيب تنفيذه: من أين، وإلى أين، وماذا يجري عند الباب
class _Steps extends StatelessWidget {
  final DeliveryOrder order;

  /// اسم الزبون لمن يحمل طلبه
  final bool named;

  const _Steps({required this.order, required this.named});

  @override
  Widget build(BuildContext context) {
    final done = order.stage == TripStage.done;
    final pieces = counted(order.itemCount, 'قطعة واحدة', 'قطعتان', 'قطع');
    return Column(children: [
      _step(
        context,
        Icons.storefront_rounded,
        done ? 'من ${order.restaurantName ?? 'المحل'}' : 'استلم من ${order.restaurantName ?? 'المحل'}',
        [
          order.restaurantAddress ?? 'عنوان المحل غير مسجّل',
          if (order.itemCount > 0) done ? pieces : 'عُدّها قبل أن تنطلق: $pieces',
        ],
        warning: order.hasPickupPoint || done ? null : 'لم يحدّد المحل موقعه على الخريطة',
      ),
      _step(
        context,
        Icons.place_rounded,
        '${done ? 'إلى' : 'أوصله إلى'} ${named ? order.customerName ?? 'الزبون' : 'الزبون'}',
        [order.deliveryAddress ?? 'عنوان الزبون غير مسجّل'],
        warning: order.hasDropPoint || done ? null : 'لم يحدّد العميل موقعه على الخريطة',
      ),
      _step(
        context,
        order.needsCollection ? Icons.payments_rounded : Icons.verified_rounded,
        order.needsCollection || order.paymentCollected
            ? '${order.collectLabel} ${order.collectValue}'
            : order.isPaid
                ? order.collectLabel
                : '${order.collectLabel}: ${order.collectValue}',
        [
          if (order.isPaid && !order.paymentCollected) 'دفع ثمن طلبه مسبقاً',
          if (order.inspectionAllowed) 'للزبون أن يعاين البضاعة قبل الدفع',
          if (order.isGift) order.hidePrices ? 'هدية: لا تذكر السعر أمام المستلم' : 'هذا الطلب هدية',
        ],
        last: true,
      ),
    ]);
  }

  Widget _step(BuildContext context, IconData icon, String title, List<String> lines,
      {String? warning, bool last = false}) {
    final text = Theme.of(context).textTheme;
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Column(children: [
          Container(
            width: 34,
            height: 34,
            decoration:
                BoxDecoration(color: last ? AppColors.go : AppColors.paper, borderRadius: BorderRadius.circular(11)),
            child: Icon(icon, size: 19, color: AppColors.ink),
          ),
          if (!last) Expanded(child: Container(width: 2, color: AppColors.line)),
        ]),
        const SizedBox(width: 12),
        Expanded(
          child: Padding(
            padding: EdgeInsets.only(top: 4, bottom: last ? 0 : 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: text.titleMedium),
              for (final line in lines) Text(line, style: text.bodyMedium?.copyWith(color: AppColors.muted)),
              if (warning != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Tag(warning, icon: Icons.location_off_outlined, color: AppColors.warning),
                ),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _ItemRow extends StatelessWidget {
  final OrderItem item;
  final DeliveryOrder order;

  const _ItemRow({required this.item, required this.order});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Thumbnail(
            url: item.image,
            icon: order.isRestaurant ? Icons.takeout_dining_rounded : Icons.shopping_bag_rounded,
            size: 58),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(item.itemName, style: text.titleSmall?.copyWith(height: 1.5)),
            if (item.options.isNotEmpty) Text(item.options.join('، '), style: text.bodySmall),
            if (item.notes != null)
              Text(item.notes!, style: text.bodySmall?.copyWith(color: AppColors.warning, fontWeight: FontWeight.w600)),
            Text(Money.format(item.price * item.quantity), style: text.bodySmall),
          ]),
        ),
        const SizedBox(width: 10),
        // العدد أكثر ما يُراجَع عند الاستلام
        Container(
          constraints: const BoxConstraints(minWidth: 40),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
              color: item.quantity > 1 ? AppColors.ink : AppColors.paper, borderRadius: BorderRadius.circular(11)),
          child: Text('${item.quantity}×',
              textAlign: TextAlign.center,
              textDirection: TextDirection.ltr,
              style: TextStyle(
                  fontSize: 15, fontWeight: FontWeight.w900, color: item.quantity > 1 ? AppColors.go : AppColors.ink)),
        ),
      ]),
    );
  }
}
