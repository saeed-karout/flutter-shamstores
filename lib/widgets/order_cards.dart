import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../models/order_model.dart';
import '../services/delivery_outbox.dart';
import '../utils/constants.dart';
import '../utils/formatters.dart';
import '../utils/geo.dart';
import 'ui.dart';

extension OrderPlaces on DeliveryOrder {
  LatLng? get pickupPoint => hasPickupPoint ? LatLng(restaurantLat!, restaurantLng!) : null;
  LatLng? get dropPoint => hasDropPoint ? LatLng(deliveryLat!, deliveryLng!) : null;

  /// وجهة السائق الآن
  LatLng? get target => stage == TripStage.toCustomer ? dropPoint : pickupPoint;

  String get paymentNote {
    if (isPaid) return 'مدفوع';
    if (paymentCollected) return 'تم التحصيل';
    if (!needsCollection) return PaymentHelper.label(paymentMethod);
    return 'اقبض ${Money.format(amountDue)}';
  }
}

/// من أين وإلى أين، بخطٍّ يصلهما — ترتيب الرحلة لا جدول بيانات
class RouteLines extends StatelessWidget {
  final DeliveryOrder order;
  final LatLng? driver;
  final bool light;

  const RouteLines({super.key, required this.order, this.driver, this.light = false});

  @override
  Widget build(BuildContext context) {
    final pickup = order.pickupPoint, drop = order.dropPoint;
    final toPickup = driver != null && pickup != null ? formatDistance(distanceMeters(driver!, pickup)) : null;
    final toDrop = pickup != null && drop != null ? formatDistance(distanceMeters(pickup, drop)) : null;
    return Column(children: [
      _row(context, Icons.storefront_rounded, order.restaurantName ?? 'المحل', order.restaurantAddress,
          toPickup == null ? null : '$toPickup منك'),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: Container(
            width: 2,
            height: 12,
            margin: const EdgeInsetsDirectional.only(start: 10),
            color: light ? Colors.white24 : AppColors.line),
      ),
      _row(context, Icons.place_rounded, order.deliveryAddress ?? 'عنوان الزبون غير مسجّل', null,
          toDrop == null ? null : 'ثم $toDrop'),
    ]);
  }

  Widget _row(BuildContext context, IconData icon, String title, String? sub, String? trailing) {
    final color = light ? Colors.white : AppColors.ink;
    final soft = light ? Colors.white70 : AppColors.muted;
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icon, size: 22, color: soft)),
      const SizedBox(width: 10),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: color, height: 1.5)),
          if (sub != null)
            Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: soft)),
        ]),
      ),
      if (trailing != null) ...[
        const SizedBox(width: 10),
        Text(trailing, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: soft, height: 1.8)),
      ],
    ]);
  }
}

/// عرضٌ يقرّر فيه السائق بثوانٍ: كم آخذ؟ كم أبعد؟ كم أقبض؟
class OfferCard extends StatelessWidget {
  final DeliveryOrder order;
  final LatLng? driver;
  final bool accepting;

  /// `null` حين لا يمكن القبول الآن، و[blockedReason] يقول لماذا
  final VoidCallback? onAccept;
  final String? blockedReason;
  final VoidCallback onOpen;

  const OfferCard({
    super.key,
    required this.order,
    required this.onOpen,
    this.driver,
    this.accepting = false,
    this.onAccept,
    this.blockedReason,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Panel(
      onTap: onOpen,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(Money.format(order.deliveryFee), style: text.headlineSmall?.copyWith(fontSize: 25))),
              Text('رسوم التوصيل', style: text.bodySmall),
            ]),
          ),
          const SizedBox(width: 10),
          Text(DateFmt.relative(order.createdAt), style: text.bodySmall),
        ]),
        const SizedBox(height: 14),
        RouteLines(order: order, driver: driver),
        const SizedBox(height: 14),
        Wrap(spacing: 6, runSpacing: 6, children: [
          if (!order.isAvailable)
            const Tag('عيّنك المحل', icon: Icons.push_pin_rounded, color: AppColors.info),
          Tag(order.paymentNote,
              icon: PaymentHelper.icon(order.paymentMethod),
              color: order.needsCollection ? AppColors.warning : AppColors.success,
              background: order.needsCollection ? AppColors.warningSoft : null),
          if (order.itemCount > 0) Tag(counted(order.itemCount, 'قطعة واحدة', 'قطعتان', 'قطع'), icon: Icons.shopping_bag_outlined),
          if (order.isGift) const Tag('هدية', icon: Icons.card_giftcard_rounded),
        ]),
        const SizedBox(height: 16),
        if (blockedReason != null)
          Text(blockedReason!, textAlign: TextAlign.center, style: text.bodySmall)
        else
          BusyButton(label: 'اقبل الطلب', go: true, busy: accepting, onPressed: onAccept),
      ]),
    );
  }
}

/// ما في يده الآن — أول ما يراه، وأكبر زرّ على الشاشة
class ActiveCard extends StatelessWidget {
  final DeliveryOrder order;
  final LatLng? driver;
  final VoidCallback onOpen;

  const ActiveCard({super.key, required this.order, required this.onOpen, this.driver});

  @override
  Widget build(BuildContext context) {
    final toCustomer = order.stage == TripStage.toCustomer;
    return Panel(
      color: AppColors.ink,
      borderColor: AppColors.ink,
      onTap: onOpen,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: Text(toCustomer ? 'في الطريق إلى الزبون' : 'في الطريق إلى المحل',
                style: const TextStyle(color: AppColors.go, fontSize: 17, fontWeight: FontWeight.w700)),
          ),
          Text('#${order.orderNumber}',
              textDirection: TextDirection.ltr, style: const TextStyle(color: Colors.white70, fontSize: 13)),
        ]),
        const SizedBox(height: 14),
        RouteLines(order: order, driver: driver, light: true),
        const SizedBox(height: 16),
        BusyButton(label: 'تابع الرحلة', go: true, icon: Icons.navigation_rounded, onPressed: onOpen),
      ]),
    );
  }
}

/// تسليمٌ وقع ولم يصل إلى الخادم
class OutboxCard extends StatelessWidget {
  final PendingDelivery entry;
  final VoidCallback onRetry;
  final VoidCallback onDismiss;

  const OutboxCard({super.key, required this.entry, required this.onRetry, required this.onDismiss});

  @override
  Widget build(BuildContext context) {
    final rejected = entry.rejection != null;
    final text = Theme.of(context).textTheme;
    final money = entry.paymentMethod == null ? '' : ' وقبضت ${Money.format(entry.amount)}';
    return Panel(
      color: rejected ? const Color(0xFFFDEEEE) : AppColors.warningSoft,
      borderColor: rejected ? AppColors.error.withValues(alpha: 0.4) : AppColors.warning.withValues(alpha: 0.3),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(rejected ? Icons.report_gmailerrorred_rounded : Icons.cloud_upload_outlined,
              color: rejected ? AppColors.error : AppColors.warning),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                  rejected
                      ? 'لم يُقبل تسليم الطلب #${entry.orderNumber}'
                      : 'تسليم الطلب #${entry.orderNumber} محفوظ',
                  style: text.titleMedium),
              Text(
                  rejected
                      ? '${entry.rejection}. سلّمته$money — راجع المحل قبل إخفائه'
                      : 'سلّمته$money. يُرسل وحده عند عودة الاتصال',
                  style: text.bodySmall),
            ]),
          ),
        ]),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          if (rejected) TextButton(onPressed: onDismiss, child: const Text('أخفِه')),
          TextButton(onPressed: onRetry, child: const Text('أرسل الآن')),
        ]),
      ]),
    );
  }
}
