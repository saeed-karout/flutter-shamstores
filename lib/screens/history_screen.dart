import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/order_model.dart';
import '../services/order_service.dart';
import '../utils/constants.dart';
import '../utils/formatters.dart';
import '../widgets/ui.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  HistoryFilter _filter = HistoryFilter.all;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  void _load() {
    if (!mounted) return;
    final list = context.read<OrderService>().history(_filter);
    if (!list.loaded) list.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final list = context.read<OrderService>().history(_filter);
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('السجل'),
        actions: [
          ListenableBuilder(
            listenable: list,
            builder: (_, __) => list.total == null
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsetsDirectional.only(end: 18),
                    child: Text(counted(list.total!, 'طلب', 'طلبان', 'طلبات'), style: text.bodySmall)),
          ),
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<HistoryFilter>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: HistoryFilter.all, label: Text('الكل')),
                ButtonSegment(value: HistoryFilter.delivered, label: Text('مسلّمة')),
                ButtonSegment(value: HistoryFilter.cancelled, label: Text('ملغاة')),
              ],
              selected: {_filter},
              onSelectionChanged: (s) {
                setState(() => _filter = s.first);
                _load();
              },
            ),
          ),
        ),
        Expanded(
          child: PagedListView<DeliveryOrder>(
            key: ValueKey(_filter),
            list: list,
            empty: MessageState(
              icon: Icons.receipt_long_outlined,
              title: _filter == HistoryFilter.cancelled ? 'لا طلبات ملغاة' : 'لا طلبات في سجلّك بعد',
              body: _filter == HistoryFilter.cancelled ? null : 'كل طلب تسلّمه يظهر هنا.',
            ),
            itemBuilder: (context, order, previous) {
              final day = DateFmt.date(order.createdAt);
              final newDay = previous == null || DateFmt.date(previous.createdAt) != day;
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (newDay)
                  Padding(
                      padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
                      child: Text(day, style: text.bodySmall?.copyWith(fontWeight: FontWeight.w700))),
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Panel(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                    onTap: () => Navigator.pushNamed(context, AppRoutes.orderDetail, arguments: order.id),
                    child: Row(children: [
                      Icon(OrderStatusHelper.getIcon(order.status), color: OrderStatusHelper.getColor(order.status)),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(order.restaurantName ?? order.customerName ?? 'طلب',
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: text.titleMedium),
                          Text('#${order.orderNumber}، ${DateFmt.time(order.createdAt)}',
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodySmall),
                        ]),
                      ),
                      const SizedBox(width: 10),
                      Text(order.isCancelled ? 'ملغى' : Money.format(order.deliveryFee),
                          style: text.titleMedium
                              ?.copyWith(color: order.isCancelled ? AppColors.error : AppColors.ink)),
                    ]),
                  ),
                ),
              ]);
            },
          ),
        ),
      ]),
    );
  }
}
