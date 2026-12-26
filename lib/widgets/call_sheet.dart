import 'package:flutter/material.dart';

import '../models/order_model.dart';
import '../utils/constants.dart';
import '../utils/launch.dart';
import 'ui.dart';

/// «اتصل» يسأل بمن: المتجر أو العميل، في كل مراحل الرحلة.
///
/// كان الزرّ يتّصل بوجهة المرحلة وحدها، فمن وصل إلى باب العميل ووجد صنفاً
/// ناقصاً لا يجد رقم المتجر.
class CallSheet extends StatelessWidget {
  final DeliveryOrder order;

  const CallSheet({super.key, required this.order});

  static Future<void> show(BuildContext context, DeliveryOrder order) => showModalBottomSheet<void>(
      context: context, isScrollControlled: true, useSafeArea: true, builder: (_) => CallSheet(order: order));

  @override
  Widget build(BuildContext context) {
    final store = ContactTile(
        action: 'اتصل بالمتجر', name: order.restaurantName, phone: order.restaurantPhone, icon: Icons.storefront_rounded);
    final customer = ContactTile(
        action: 'اتصل بالعميل',
        name: order.customerName,
        phone: order.customerPhone,
        icon: Icons.person_rounded,
        whatsApp: true);
    // من يتّجه إليه الآن أولاً
    final (first, second) = order.stage == TripStage.toCustomer ? (customer, store) : (store, customer);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('بمن تتصل؟', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 14),
        first,
        const SizedBox(height: 8),
        second,
      ]),
    );
  }
}

/// جهةٌ واحدة: اللمسة تتّصل، وواتساب إلى جانبها
class ContactTile extends StatelessWidget {
  final String action;
  final String? name;
  final String? phone;
  final IconData icon;
  final bool whatsApp;

  const ContactTile(
      {super.key, required this.action, required this.name, required this.phone, required this.icon, this.whatsApp = false});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final number = phone;
    return Panel(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 8, 12),
      onTap: number == null ? null : () => Launch.call(number),
      child: Row(children: [
        CircleAvatar(
            backgroundColor: number == null ? AppColors.line : AppColors.go,
            foregroundColor: AppColors.ink,
            child: Icon(icon)),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(action, style: text.titleMedium),
            Text([if (name != null) name!, number ?? 'لا رقم مسجّل'].join('، '), style: text.bodySmall),
          ]),
        ),
        if (whatsApp && number != null)
          IconButton(
              tooltip: 'واتساب',
              icon: const Icon(Icons.chat_rounded, color: AppColors.success),
              onPressed: () => Launch.whatsApp(number)),
        if (number != null)
          const Padding(padding: EdgeInsets.all(10), child: Icon(Icons.call_rounded, color: AppColors.ink)),
      ]),
    );
  }
}
