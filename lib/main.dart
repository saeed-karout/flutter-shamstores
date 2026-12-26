import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';

import 'core/api_client.dart';
import 'screens/gate.dart';
import 'screens/order_detail_screen.dart';
import 'screens/trip_screen.dart';
import 'services/auth_service.dart';
import 'services/delivery_outbox.dart';
import 'services/driver_session.dart';
import 'services/inbox_service.dart';
import 'services/location_service.dart';
import 'services/order_service.dart';
import 'services/push_service.dart';
import 'services/route_service.dart';
import 'services/socket_service.dart';
import 'utils/app_theme.dart';
import 'utils/constants.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // بلا هذا يرمي `DateFormat(..., 'ar')` استثناء LocaleDataException
  await initializeDateFormatting('ar');
  // قبل runApp: معالج الخلفية يُسجَّل قبل أن يوقظ النظام التطبيق برسالة
  await PushService.init();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp, DeviceOrientation.portraitDown]);
  runApp(ShamDeliveryApp(api: ApiClient()));
}

class ShamDeliveryApp extends StatelessWidget {
  final ApiClient api;

  /// تُستبدل في الاختبارات فقط
  final SocketService Function()? socket;
  final RouteService? routes;

  const ShamDeliveryApp({super.key, required this.api, this.socket, this.routes});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        // عميلٌ واحد ورمزٌ واحد لكل الخدمات
        Provider.value(value: api),
        Provider(create: (_) => routes ?? RouteService()),
        ChangeNotifierProvider(create: (_) => AuthService(api)),
        ChangeNotifierProvider(create: (_) => DeliveryOutbox(api)),
        ChangeNotifierProvider(create: (c) => OrderService(api, c.read<DeliveryOutbox>())),
        ChangeNotifierProvider(create: (_) => LocationService(api)),
        ChangeNotifierProvider(create: (_) => InboxService(api)),
        ChangeNotifierProvider(create: (_) => socket?.call() ?? SocketService()),
        ChangeNotifierProvider(
          lazy: false,
          create: (c) => DriverSession(
            api: api,
            auth: c.read<AuthService>(),
            orders: c.read<OrderService>(),
            inbox: c.read<InboxService>(),
            location: c.read<LocationService>(),
            socket: c.read<SocketService>(),
          ),
        ),
      ],
      child: MaterialApp(
        title: AppConfig.appName,
        debugShowCheckedModeBanner: false,
        // الوضع الفاتح دائماً: مظهرٌ واحد لكل السائقين مهما كان ضبط هاتفهم
        theme: AppTheme.lightTheme,
        themeMode: ThemeMode.light,
        locale: const Locale('ar', 'SA'),
        supportedLocales: const [Locale('ar', 'SA'), Locale('en', 'US')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
          value: const SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: Brightness.dark,
            statusBarBrightness: Brightness.light,
            systemNavigationBarColor: AppColors.surface,
            systemNavigationBarIconBrightness: Brightness.dark,
          ),
          child: child!,
        ),
        home: const Gate(),
        onGenerateRoute: (settings) {
          final id = settings.arguments;
          if (id is! String) return null;
          return switch (settings.name) {
            AppRoutes.orderDetail =>
              MaterialPageRoute(settings: settings, builder: (_) => OrderDetailScreen(orderId: id)),
            AppRoutes.trip => MaterialPageRoute(settings: settings, builder: (_) => TripScreen(orderId: id)),
            _ => null,
          };
        },
      ),
    );
  }
}
