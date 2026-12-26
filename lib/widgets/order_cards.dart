import 'dart:async';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../models/order_model.dart';
import '../services/delivery_outbox.dart';
import '../utils/constants.dart';
import '../utils/formatters.dart';
import '../utils/geo.dart';
import 'order_money.dart';
import 'ui.dart';

extension OrderPlaces on DeliveryOrder {
  LatLng? get pickupPoint => hasPickupPoint ? LatLng(restaurantLat!, restaurantLng!) : null;
  LatLng? get dropPoint => hasDropPoint ? LatLng(deliveryLat!, deliveryLng!) : null;

  /// وجهة السائق الآن
  LatLng? get target => stage == TripStage.toCustomer ? dropPoint : pickupPoint;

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
  final VoidCallback? onDecline;
  final String? blockedReason;
  final VoidCallback onOpen;

  const OfferCard({
    super.key,
    required this.order,
    required this.onOpen,
    this.driver,
    this.accepting = false,
    this.onAccept,
    this.onDecline,
    this.blockedReason,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Panel(
      onTap: onOpen,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        MoneyPair(order: order),
        const SizedBox(height: 8),
        MoneyEquation(order: order),
        const SizedBox(height: 14),
        RouteLines(order: order, driver: driver),
        const SizedBox(height: 14),
        Wrap(spacing: 6, runSpacing: 6, children: [
          if (!order.isAvailable)
            const Tag('عيّنك المحل', icon: Icons.push_pin_rounded, color: AppColors.info),
          Tag(DateFmt.relative(order.createdAt), icon: Icons.schedule_rounded),
          Tag(PaymentHelper.label(order.paymentMethod), icon: PaymentHelper.icon(order.paymentMethod)),
          if (order.itemCount > 0) Tag(counted(order.itemCount, 'قطعة واحدة', 'قطعتان', 'قطع'), icon: Icons.shopping_bag_outlined),
          if (order.isGift) const Tag('هدية', icon: Icons.card_giftcard_rounded),
        ]),
        const SizedBox(height: 16),
        if (blockedReason != null)
          Text(blockedReason!, textAlign: TextAlign.center, style: text.bodySmall)
        else
          OfferActions(offer: order.offer, accepting: accepting, onAccept: onAccept, onDecline: onDecline),
      ]),
    );
  }
}

/// القبول والرفض، والمهلة تُعدّ فوقهما
class OfferActions extends StatelessWidget {
  final OrderOffer? offer;
  final bool accepting;
  final VoidCallback? onAccept;
  final VoidCallback? onDecline;

  const OfferActions({super.key, this.offer, this.accepting = false, this.onAccept, this.onDecline});

  @override
  Widget build(BuildContext context) {
    final accept = BusyButton(label: 'اقبل الطلب', go: true, busy: accepting, onPressed: onAccept);
    final offer = this.offer;
    if (offer == null) return accept;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      _OfferClock(key: ValueKey(offer.id), offer: offer),
      const SizedBox(height: 10),
      Row(children: [
        Expanded(child: accept),
        const SizedBox(width: 6),
        TextButton(onPressed: accepting ? null : onDecline, child: const Text('ليس الآن')),
      ]),
    ]);
  }
}

class _OfferClock extends StatefulWidget {
  final OrderOffer offer;

  const _OfferClock({super.key, required this.offer});

  @override
  State<_OfferClock> createState() => _OfferClockState();
}

class _OfferClockState extends State<_OfferClock> {
  late final Timer _tick = Timer.periodic(const Duration(milliseconds: 200), (_) => setState(() {}));

  @override
  void initState() {
    super.initState();
    _tick;
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = widget.offer.remaining;
    final seconds = (left.inMilliseconds / 1000).ceil();
    final color = seconds <= 5 ? AppColors.error : AppColors.ink;
    return Row(children: [
      Expanded(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: (left.inMilliseconds / OrderOffer.length.inMilliseconds).clamp(0, 1).toDouble(),
            minHeight: 8,
            color: color,
            backgroundColor: AppColors.line,
          ),
        ),
      ),
      const SizedBox(width: 10),
      Text(counted(seconds, 'ثانية', 'ثانيتان', 'ثوانٍ'),
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: color)),
    ]);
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
        const SizedBox(height: 14),
        MoneyPair(order: order),
        const SizedBox(height: 14),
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

  static String _money(PendingDelivery entry) =>
      entry.paymentMethod == null ? '' : ' وأخذت ${Money.format(entry.amount)}';

  @override
  Widget build(BuildContext context) {
    final rejected = entry.rejection != null;
    final text = Theme.of(context).textTheme;
    // سُلّم وثبت، وبقيت صورته: لا يُقال «لم يُقبل التسليم»
    final (title, body) = switch ((entry.completed, rejected)) {
      (true, false) => (
          'صورة الطلب #${entry.orderNumber} تُرفع',
          'التسليم مسجّل. تصل الصورة حين تتحسّن الشبكة'
        ),
      (true, true) => ('لم تُرفع صورة الطلب #${entry.orderNumber}', '${entry.rejection}. التسليم نفسه مسجّل'),
      (false, false) => (
          'تسليم الطلب #${entry.orderNumber} محفوظ',
          'سلّمته${_money(entry)}. يُرسل وحده عند عودة الاتصال'
        ),
      (false, true) => (
          'لم يُقبل تسليم الطلب #${entry.orderNumber}',
          '${entry.rejection}. سلّمته${_money(entry)}. راجع المحل قبل إخفائه'
        ),
    };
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
              Text(title, style: text.titleMedium),
              Text(body, style: text.bodySmall),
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
