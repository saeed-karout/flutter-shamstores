import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../services/auth_service.dart';
import '../services/delivery_outbox.dart';
import '../services/driver_session.dart';
import '../services/location_service.dart';
import '../services/order_service.dart';
import '../services/push_service.dart';
import '../utils/constants.dart';
import '../widgets/driver_avatar.dart';
import '../widgets/sos_sheet.dart';
import '../widgets/ui.dart';
import 'profile_screen.dart';
import 'support_screen.dart';

class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key});

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> with WidgetsBindingObserver {
  bool? _notifications;
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // عاد من إعدادات النظام
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    context.read<LocationService>().check();
    final allowed = await PushService.notificationsAllowed();
    if (mounted) setState(() => _notifications = allowed);
  }

  Future<void> _logout() async {
    final orders = context.read<OrderService>();
    final session = context.read<DriverSession>();
    final pending = context.read<DeliveryOutbox>().entries.length;
    final warning = pending > 0
        ? 'لديك $pending تسليم لم يُرسل بعد. يبقى محفوظاً على هذا الهاتف ويُرسل حين تدخل بالحساب نفسه.'
        : orders.active.isNotEmpty
            ? 'معك طلب قيد التوصيل. لن يظهر موقعك للمحل بعد الخروج.'
            : 'لن تصلك طلبات حتى تدخل مجدداً.';
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('تسجيل الخروج؟'),
        content: Text(warning),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('ابقَ')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.error),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('اخرج')),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    setState(() => _leaving = true);
    await session.logout();
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthService>().user;
    final location = context.watch<LocationService>();
    final rating = context.watch<OrderService>().stats(EarningsPeriod.week)?.rating;
    final text = Theme.of(context).textTheme;
    if (user == null) return const SizedBox.shrink();
    final name = user.name.isEmpty ? 'السائق' : user.name;

    return Scaffold(
      appBar: AppBar(title: const Text('حسابي')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
        Row(children: [
          DriverAvatar(name: name, url: user.avatarUrl, radius: 30),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, style: text.titleLarge),
              Text(user.phone.isEmpty ? user.email : user.phone,
                  textDirection: TextDirection.ltr, style: text.bodySmall),
            ]),
          ),
          Tag(rating == null ? 'لا تقييم بعد' : rating.toStringAsFixed(1), icon: Icons.star_rounded),
        ]),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () =>
              Navigator.push(context, MaterialPageRoute(builder: (_) => const ProfileScreen())),
          icon: const Icon(Icons.edit_outlined),
          label: const Text('عدّل بياناتك وصورتك'),
        ),
        const SizedBox(height: 22),
        Text('جاهزية هاتفك لاستقبال الطلبات', style: text.titleMedium),
        const SizedBox(height: 8),
        Panel(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(children: [
            _ready('الموقع', location.access == LocationAccess.granted, location.access != LocationAccess.unknown,
                'مطلوب لترتيب الأقرب ورسم الطريق', () async {
              final access = await location.check(request: true);
              if (access == LocationAccess.deniedForever || access == LocationAccess.serviceOff) {
                await location.openSettings();
              }
            }),
            const Divider(indent: 18, endIndent: 18),
            _ready('الإشعارات', _notifications == true, _notifications != null,
                'بدونها لا يرنّ الهاتف عند وصول طلب', openAppSettings),
          ]),
        ),
        const SizedBox(height: 22),
        Text('المساعدة', style: text.titleMedium),
        const SizedBox(height: 8),
        Panel(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(children: [
            ListTile(
                leading: const Icon(Icons.sos_rounded, color: AppColors.error),
                title: const Text('أرقام الدعم والطوارئ'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => SosSheet.show(context)),
            const Divider(indent: 18, endIndent: 18),
            ListTile(
                leading: const Icon(Icons.support_agent_rounded),
                title: const Text('بلاغاتي'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () =>
                    Navigator.push(context, MaterialPageRoute(builder: (_) => const SupportScreen()))),
          ]),
        ),
        const SizedBox(height: 22),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(foregroundColor: AppColors.error),
          onPressed: _leaving ? null : _logout,
          icon: const Icon(Icons.logout_rounded),
          label: Text(_leaving ? 'نُنهي نوبتك…' : 'تسجيل الخروج'),
        ),
      ]),
    );
  }

  Widget _ready(String title, bool ok, bool known, String why, VoidCallback fix) => ListTile(
        leading: Icon(ok ? Icons.check_circle_rounded : Icons.error_outline_rounded,
            color: ok
                ? AppColors.success
                : known
                    ? AppColors.warning
                    : AppColors.muted),
        title: Text(title),
        subtitle: ok ? null : Text(why),
        trailing: ok || !known ? null : TextButton(onPressed: fix, child: const Text('اسمح')),
      );
}
