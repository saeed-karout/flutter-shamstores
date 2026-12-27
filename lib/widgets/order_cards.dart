import 'dart:async';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../models/order_model.dart';
import '../services/delivery_outbox.dart';
import '../utils/constants.dart';
import '../utils/formatters.dart';
import 'order_money.dart';
import 'thumbnail.dart';
import 'trip_strip.dart';
import 'ui.dart';

export 'trip_strip.dart' show OrderPlaces;

IconData businessIcon(DeliveryOrder order) => order.isRestaurant ? Icons.restaurant_rounded : Icons.storefront_rounded;

/// اسم المحل بشعاره، فوق خلفيةٍ داكنة
class BusinessLine extends StatelessWidget {
  final DeliveryOrder order;
  final String detail;
  final Widget? trailing;

  const BusinessLine({super.key, required this.order, required this.detail, this.trailing});

  @override
  Widget build(BuildContext context) => Row(children: [
        Thumbnail(
            url: order.restaurantLogo,
            icon: businessIcon(order),
            size: 46,
            background: AppColors.inkSoft,
            foreground: AppColors.go),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(order.restaurantName ?? 'المحل',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Colors.white, height: 1.4)),
            Text(detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12.5, color: Colors.white70, height: 1.5)),
          ]),
        ),
        if (trailing != null) ...[const SizedBox(width: 8), trailing!],
      ]);
}

/// رقما القرار: أجرته أولاً وأكبر، ثم ما يقبضه عند الباب
class OfferFigures extends StatelessWidget {
  final DeliveryOrder order;

  const OfferFigures({super.key, required this.order});

  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Expanded(flex: 11, child: _figure('أجرتك', order.driverFeeLabel, 32, AppColors.go)),
        const SizedBox(width: 14),
        Expanded(flex: 10, child: _figure(order.collectLabel, order.collectValue, 21, Colors.white)),
      ]);

  Widget _figure(String label, String value, double size, Color color) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, color: Colors.white70, height: 1.4)),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child:
                Text(value, style: TextStyle(fontSize: size, fontWeight: FontWeight.w900, color: color, height: 1.35)),
          ),
        ],
      );
}

/// من أين وإلى أين بالكلام، بعد أن قاله الرسم
class StopLines extends StatelessWidget {
  final DeliveryOrder order;

  const StopLines({super.key, required this.order});

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _stop(context, 'تستلم من', order.restaurantAddress ?? 'عنوان المحل غير مسجّل'),
        const SizedBox(height: 6),
        _stop(context, 'وتوصل إلى', order.deliveryAddress ?? 'عنوان الزبون غير مسجّل'),
      ]);

  Widget _stop(BuildContext context, String label, String value) {
    final text = Theme.of(context).textTheme;
    return Text.rich(
      TextSpan(children: [
        TextSpan(text: '$label  ', style: text.bodySmall),
        TextSpan(text: value, style: text.titleSmall?.copyWith(height: 1.55)),
      ]),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// ما في الكيس: صوره وعدده وأسماؤه
class GoodsLine extends StatelessWidget {
  final DeliveryOrder order;

  const GoodsLine({super.key, required this.order});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final pictures = order.items.where((i) => i.image != null).take(3).toList();
    return Row(children: [
      if (pictures.isEmpty)
        Thumbnail(icon: order.isRestaurant ? Icons.takeout_dining_rounded : Icons.shopping_bag_rounded, size: 44)
      else
        for (final item in pictures)
          Padding(
            padding: EdgeInsetsDirectional.only(end: item == pictures.last ? 0 : 5),
            child: Thumbnail(url: item.image, icon: Icons.shopping_bag_rounded, size: 44),
          ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (order.itemCount > 0)
            Text(counted(order.itemCount, 'قطعة واحدة', 'قطعتان', 'قطع'), style: text.titleSmall),
          Text(order.itemsSummary, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodySmall),
        ]),
      ),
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

  /// الفعلان في شريطٍ ثابت خارج البطاقة
  final bool actionsElsewhere;

  const OfferCard({
    super.key,
    required this.order,
    required this.onOpen,
    this.driver,
    this.accepting = false,
    this.onAccept,
    this.onDecline,
    this.blockedReason,
    this.actionsElsewhere = false,
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    const gap = SizedBox(height: 14);
    return Panel(
      onTap: onOpen,
      padding: EdgeInsets.zero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Ink(
          color: AppColors.ink,
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            BusinessLine(
              order: order,
              detail: [
                order.isAvailable ? 'طلب' : 'عيّنك المحل، طلب',
                DateFmt.relative(order.createdAt),
              ].join(' '),
              trailing: order.isGift
                  ? const Icon(Icons.card_giftcard_rounded, color: AppColors.go, semanticLabel: 'هدية')
                  : null,
            ),
            const SizedBox(height: 12),
            OfferFigures(order: order),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            OrderRoute(
                order: order,
                driver: driver,
                builder: (_, route, approach) =>
                    TripStrip(order: order, driver: driver, route: route, approach: approach)),
            const SizedBox(height: 10),
            StopLines(order: order),
            gap,
            GoodsLine(order: order),
            const Divider(height: 25),
            MoneyEquation(order: order),
            if (blockedReason != null) ...[
              gap,
              Text(blockedReason!, textAlign: TextAlign.center, style: text.bodySmall),
            ] else if (!actionsElsewhere) ...[
              gap,
              OfferActions(offer: order.offer, accepting: accepting, onAccept: onAccept, onDecline: onDecline),
            ],
          ]),
        ),
      ]),
    );
  }
}

/// القبول والرفض. والمهلة في زرّ القبول نفسه: يفرغ حتى تنتهي
class OfferActions extends StatelessWidget {
  final OrderOffer? offer;
  final bool accepting;
  final VoidCallback? onAccept;
  final VoidCallback? onDecline;

  const OfferActions({super.key, this.offer, this.accepting = false, this.onAccept, this.onDecline});

  @override
  Widget build(BuildContext context) {
    final offer = this.offer;
    if (offer == null) return BusyButton(label: 'اقبل الطلب', go: true, busy: accepting, onPressed: onAccept);
    return Row(children: [
      Expanded(child: _TimedAccept(key: ValueKey(offer.id), offer: offer, busy: accepting, onPressed: onAccept)),
      const SizedBox(width: 6),
      TextButton(onPressed: accepting ? null : onDecline, child: const Text('ليس الآن')),
    ]);
  }
}

class _TimedAccept extends StatefulWidget {
  final OrderOffer offer;
  final bool busy;
  final VoidCallback? onPressed;

  const _TimedAccept({super.key, required this.offer, required this.busy, this.onPressed});

  @override
  State<_TimedAccept> createState() => _TimedAcceptState();
}

class _TimedAcceptState extends State<_TimedAccept> {
  static const _step = Duration(milliseconds: 200);
  late final Timer _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(_step, (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = widget.offer.remaining.inMilliseconds;
    final seconds = (left / 1000).ceil();
    final hurry = seconds <= 5;
    return FilledButton(
      onPressed: widget.busy ? null : widget.onPressed,
      style: FilledButton.styleFrom(
        padding: EdgeInsets.zero,
        minimumSize: const Size(64, 60),
        backgroundColor: const Color(0xFFEAF4B4),
        disabledBackgroundColor: const Color(0xFFEAF4B4),
        foregroundColor: AppColors.ink,
        disabledForegroundColor: AppColors.ink,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Stack(alignment: Alignment.center, children: [
          Positioned.fill(
            child: AnimatedFractionallySizedBox(
              duration: _step,
              alignment: AlignmentDirectional.centerStart,
              widthFactor: (left / OrderOffer.length.inMilliseconds).clamp(0, 1).toDouble(),
              child: const ColoredBox(color: AppColors.go),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 60),
              // بارتفاع محتواه: `Center` وحده يملأ الشاشة أسفل التفاصيل
              child: Center(
                heightFactor: 1,
                child: widget.busy
                    ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.6))
                    : FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          const Text('اقبل الطلب', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
                          const SizedBox(width: 12),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                            decoration: BoxDecoration(
                                color: hurry ? AppColors.error : AppColors.ink,
                                borderRadius: BorderRadius.circular(10)),
                            child: Text(counted(seconds, 'ثانية', 'ثانيتان', 'ثوانٍ'),
                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white)),
                          ),
                        ]),
                      ),
              ),
            ),
          ),
        ]),
      ),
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
    final address = toCustomer ? order.deliveryAddress : order.restaurantAddress;
    return Panel(
      color: AppColors.ink,
      borderColor: AppColors.ink,
      padding: const EdgeInsets.all(16),
      onTap: onOpen,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(toCustomer ? 'في الطريق إلى الزبون' : 'في الطريق إلى المحل',
            style: const TextStyle(color: AppColors.go, fontSize: 18, fontWeight: FontWeight.w900)),
        const SizedBox(height: 10),
        BusinessLine(order: order, detail: 'طلب ${orderRef(order.orderNumber)}'),
        const SizedBox(height: 14),
        OrderRoute(
            order: order,
            driver: driver,
            builder: (_, route, approach) =>
                TripStrip(order: order, driver: driver, route: route, approach: approach, light: true)),
        const SizedBox(height: 8),
        Text(address ?? 'العنوان غير مسجّل. اتصل للتأكد',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Colors.white, height: 1.55)),
        const SizedBox(height: 12),
        OfferFigures(order: order),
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
          'صورة الطلب ${orderRef(entry.orderNumber)} تُرفع',
          'التسليم مسجّل. تصل الصورة حين تتحسّن الشبكة'
        ),
      (true, true) => ('لم تُرفع صورة الطلب ${orderRef(entry.orderNumber)}', '${entry.rejection}. التسليم نفسه مسجّل'),
      (false, false) => (
          'تسليم الطلب ${orderRef(entry.orderNumber)} محفوظ',
          'سلّمته${_money(entry)}. يُرسل وحده عند عودة الاتصال'
        ),
      (false, true) => (
          'لم يُقبل تسليم الطلب ${orderRef(entry.orderNumber)}',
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
