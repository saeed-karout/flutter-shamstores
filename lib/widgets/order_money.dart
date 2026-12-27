import 'package:flutter/material.dart';

import '../models/order_model.dart';
import '../utils/constants.dart';
import '../utils/formatters.dart';

/// أسئلة السائق عن المال، بكلماتٍ واحدة في كل الشاشات: كم آخذ من العميل؟
/// وكم أجرتي؟ وكم ثمن المنتجات والطلب كاملاً؟
extension OrderMoney on DeliveryOrder {
  /// لا العميل يدفعها ولا السائق يأخذها: المحل لم يضبط أجرته بعد، وليس وعداً
  /// بتوصيلٍ مجاني
  bool get deliveryFeeUnset => deliveryFee <= 0 && driverFee <= 0;

  String get deliveryFeeLabel => deliveryFee > 0
      ? Money.format(deliveryFee)
      : deliveryFeeUnset
          ? 'لم يحدّدها المحل'
          : 'مجاني للعميل';

  String get driverFeeLabel => deliveryFeeUnset ? 'لم يحدّدها المحل' : Money.format(driverFee);

  bool get _transfer => paymentMethod == 'sham_cash';

  /// ما يجري بينه وبين العميل عند الباب
  String get collectLabel {
    if (needsCollection) return _transfer ? 'يحوّل العميل شام كاش' : 'تأخذ من العميل';
    if (paymentCollected) return _transfer ? 'حوّل العميل شام كاش' : 'أخذت من العميل';
    return isPaid ? 'لا تأخذ من العميل شيئاً' : 'طريقة الدفع';
  }

  String get collectValue => needsCollection || paymentCollected
      ? Money.format(amountDue)
      : isPaid
          ? 'مدفوع مسبقاً'
          : PaymentHelper.label(paymentMethod);
}

/// الرقمان اللذان يقرّر بهما ويعمل بهما، جنباً إلى جنب
class MoneyPair extends StatelessWidget {
  final DeliveryOrder order;

  const MoneyPair({super.key, required this.order});

  @override
  Widget build(BuildContext context) {
    final collect = order.needsCollection;
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: _box(context, order.collectLabel, order.collectValue,
              collect ? AppColors.warningSoft : AppColors.paper, collect ? AppColors.warning : AppColors.success),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _box(context, 'أجرتك', order.driverFeeLabel, AppColors.go.withValues(alpha: 0.28), AppColors.ink),
        ),
      ]),
    );
  }

  Widget _box(BuildContext context, String label, String value, Color background, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(16)),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(label, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppColors.ink)),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(value, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: color, height: 1.5)),
              ),
            ]),
      );
}

/// المنتجات + التوصيل = إجمالي الطلب، في صفٍّ واحد
class MoneyEquation extends StatelessWidget {
  final DeliveryOrder order;

  const MoneyEquation({super.key, required this.order});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget part(String label, String value) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: text.bodySmall),
            FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: text.titleSmall)),
          ]),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        part(order.discountAmount > 0 ? 'المنتجات بعد الخصم' : 'ثمن المنتجات',
            Money.format(order.productsTotal - order.discountAmount)),
        const SizedBox(width: 8),
        part('التوصيل', order.deliveryFeeLabel),
        const SizedBox(width: 8),
        part('إجمالي الطلب', Money.format(order.total)),
      ]),
    );
  }
}

/// الحساب سطراً سطراً، ويجمع دائماً إلى الإجمالي
class MoneyBill extends StatelessWidget {
  final DeliveryOrder order;

  const MoneyBill({super.key, required this.order});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget line(String label, String value, {bool strong = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            Expanded(child: Text(label, style: strong ? text.titleMedium : text.bodyMedium)),
            const SizedBox(width: 10),
            Text(value, style: strong ? text.titleMedium : text.bodyMedium),
          ]),
        );
    final other = order.otherCharges;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      line('ثمن المنتجات', Money.format(order.productsTotal)),
      if (order.discountAmount > 0) line('خصم', Money.format(-order.discountAmount)),
      line('التوصيل', order.deliveryFeeLabel),
      if (other.abs() >= 1) line(other > 0 ? 'رسوم أخرى' : 'تعديل على المبلغ', Money.format(other)),
      const Divider(height: 14),
      line('إجمالي الطلب', Money.format(order.total), strong: true),
      if (order.depositPaid > 0) line('عربون دفعه العميل مسبقاً', Money.format(-order.depositPaid)),
    ]);
  }
}
