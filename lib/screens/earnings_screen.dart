import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/order_model.dart';
import '../services/order_service.dart';
import '../utils/constants.dart';
import '../utils/formatters.dart';
import '../widgets/ui.dart';

class EarningsScreen extends StatefulWidget {
  const EarningsScreen({super.key});

  @override
  State<EarningsScreen> createState() => _EarningsScreenState();
}

class _EarningsScreenState extends State<EarningsScreen> {
  static const _labels = {
    EarningsPeriod.today: 'اليوم',
    EarningsPeriod.week: 'الأسبوع',
    EarningsPeriod.month: 'الشهر',
  };
  EarningsPeriod _period = EarningsPeriod.today;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    if (mounted) await context.read<OrderService>().fetchStats(_period);
  }

  @override
  Widget build(BuildContext context) {
    final orders = context.watch<OrderService>();
    final stats = orders.stats(_period);
    return Scaffold(
      appBar: AppBar(title: const Text('الأرباح')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            SegmentedButton<EarningsPeriod>(
              showSelectedIcon: false,
              segments: [for (final e in _labels.entries) ButtonSegment(value: e.key, label: Text(e.value))],
              selected: {_period},
              onSelectionChanged: (s) {
                setState(() => _period = s.first);
                _load();
              },
            ),
            const SizedBox(height: 14),
            if (stats != null)
              ..._body(context, stats)
            else if (orders.statsError != null)
              MessageState(
                  icon: Icons.cloud_off_rounded,
                  title: orders.statsError!,
                  action: 'إعادة المحاولة',
                  onAction: _load)
            else
              const SkeletonList(count: 3, height: 130),
          ],
        ),
      ),
    );
  }

  List<Widget> _body(BuildContext context, DriverStats stats) {
    final text = Theme.of(context).textTheme;
    const soft = TextStyle(color: Colors.white70, fontSize: 13);
    const strong = TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700);
    return [
      Panel(
        color: AppColors.ink,
        borderColor: AppColors.ink,
        padding: const EdgeInsets.all(22),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('رسوم التوصيل من طلباتك المسلّمة', style: soft),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(Money.format(stats.totalEarnings),
                style: text.displaySmall?.copyWith(color: AppColors.go, fontSize: 40)),
          ),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${stats.completedOrders}', style: strong),
                const Text('طلب مسلّم', style: soft),
              ]),
            ),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(Money.format(stats.averageEarnings), style: strong),
                const Text('وسطي الطلب', style: soft),
              ]),
            ),
          ]),
        ]),
      ),
      const SizedBox(height: 8),
      Text('حصّتك من هذه الرسوم حسب اتفاقك مع المحل.', style: text.bodySmall),
      const SizedBox(height: 18),
      Text('آخر التسليمات', style: text.titleMedium),
      const SizedBox(height: 8),
      if (stats.recent.isEmpty)
        const MessageState(icon: Icons.payments_outlined, title: 'لا تسليمات في هذه الفترة')
      else
        Panel(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
          child: Column(children: [
            for (final (i, d) in stats.recent.indexed) ...[
              if (i > 0) const Divider(),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 11),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('طلب ${orderRef(d.orderNumber)}', maxLines: 1, overflow: TextOverflow.ellipsis),
                      Text(DateFmt.dateTime(d.createdAt), style: text.bodySmall),
                    ]),
                  ),
                  Text(Money.format(d.fee), style: text.titleMedium),
                ]),
              ),
            ],
          ]),
        ),
    ];
  }
}
