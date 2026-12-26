import 'package:flutter/material.dart';

import '../models/order_model.dart';
import '../utils/constants.dart';
import '../utils/formatters.dart';
import 'order_money.dart';
import 'ui.dart';

/// تحصيل المبلغ قبل إتمام التسليم.
///
/// المال لا يُسجَّل بالنيابة عن أحد: لا يُفترض أنه قُبض، بل يؤكّده السائق
/// بسحبةٍ على المبلغ مكتوباً أمامه — فهو ما يُحاسَب عليه آخر النوبة.
class CollectPaymentSheet extends StatefulWidget {
  final DeliveryOrder order;

  const CollectPaymentSheet({super.key, required this.order});

  /// طريقة الدفع المؤكَّدة، أو `null` إن تراجع السائق
  static Future<String?> show(BuildContext context, DeliveryOrder order) => showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => CollectPaymentSheet(order: order));

  @override
  State<CollectPaymentSheet> createState() => _CollectPaymentSheetState();
}

class _CollectPaymentSheetState extends State<CollectPaymentSheet> {
  late String _method = widget.order.paymentMethod;

  @override
  Widget build(BuildContext context) {
    final order = widget.order;
    final text = Theme.of(context).textTheme;
    final due = Money.format(order.amountDue);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('خذ من ${order.customerName ?? 'العميل'}', style: text.titleLarge),
        const SizedBox(height: 6),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text(due, style: text.displaySmall?.copyWith(fontSize: 42)),
        ),
        const SizedBox(height: 6),
        MoneyBill(order: order),
        const SizedBox(height: 4),
        Text('أجرتك من هذا الطلب ${Money.format(order.deliveryFee)}', style: text.bodySmall),
        if (order.hidePrices)
          const Padding(
            padding: EdgeInsets.only(top: 10),
            child: Tag('هدية: لا تذكر السعر أمام المستلم',
                icon: Icons.card_giftcard_rounded, color: AppColors.warning, background: AppColors.warningSoft),
          ),
        const SizedBox(height: 20),
        Text('كيف دفع؟', style: text.titleMedium),
        const SizedBox(height: 8),
        SegmentedButton<String>(
          showSelectedIcon: false,
          segments: [
            for (final m in const ['cash', 'sham_cash', 'card'])
              ButtonSegment(value: m, label: Text(PaymentHelper.label(m)), icon: Icon(PaymentHelper.icon(m), size: 19)),
          ],
          selected: {_method},
          onSelectionChanged: (s) => setState(() => _method = s.first),
        ),
        const SizedBox(height: 22),
        SlideToConfirm(
          label: 'اسحب: قبضت $due',
          onConfirm: () async => Navigator.pop(context, _method),
        ),
        const SizedBox(height: 6),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('لم أقبض بعد')),
      ]),
    );
  }
}
