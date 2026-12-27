import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../core/api_client.dart';

/// إشعارات خارج التطبيق.
///
/// **لماذا لا يكفي السوكِت:** السوكِت يعمل ما دام التطبيق مفتوحاً. والسائق
/// يقفل هاتفه ويضعه في جيبه — عندها يقطع النظام الاتصال ولا يصله شيء. أي
/// أن الطلب يبقى معلّقاً حتى يفتح التطبيق بنفسه ليكتشفه، وهو عكس ما يُراد.
///
/// FCM يوقظ الهاتف من النظام نفسه، فيرنّ التنبيه والشاشة مطفأة.
///
/// **قناة عالية الأولوية بصوت خاص:** إشعارٌ صامت في درج الإشعارات لا يُرى
/// إلا مصادفةً. وطلبُ توصيل يبرد إن لم يُلتقط في دقائقه الأولى.
class PushService {
  static final FlutterLocalNotificationsPlugin _local = FlutterLocalNotificationsPlugin();

  /// قناة الطلبات — الصوت جزءٌ من تعريفها، ولا يتغيّر بعد إنشائها على
  /// الجهاز. لذلك يحمل المعرّف رقم نسخة: تغييرُ الصوت لاحقاً يحتاج قناةً
  /// جديدة، وإلا بقي الجهاز على القديم بلا سبب ظاهر.
  static const AndroidNotificationChannel _ordersChannel = AndroidNotificationChannel(
    'sham_orders_v2',
    'طلبات التوصيل',
    description: 'تنبيه عند وصول طلب جديد أو تغيّر حالته',
    importance: Importance.max,
    playSound: true,
    sound: RawResourceAndroidNotificationSound('notification'),
    enableVibration: true,
  );

  /// عرضُ طلبٍ مهلته ثوانٍ: نغمةٌ أطول، مستقلّة عن بقية الإشعارات.
  /// المعرّف يطابق `ANDROID_OFFERS_CHANNEL` في الخادم.
  static const AndroidNotificationChannel _offersChannel = AndroidNotificationChannel(
    'sham_offers_v1',
    'طلب جديد بانتظار قبولك',
    description: 'يرنّ حين يُعرض عليك طلب، ولك 20 ثانية لقبوله',
    importance: Importance.max,
    playSound: true,
    sound: RawResourceAndroidNotificationSound('order_offer'),
    audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
    enableVibration: true,
  );

  static bool _initialized = false;

  static void Function(Map<String, dynamic> data)? _onOpened;

  /// إشعارٌ أقلع التطبيق قبل أن تُبنى الشاشة التي تعرف كيف تفتحه
  static Map<String, dynamic>? _pendingOpen;

  /// ما تفعله الشاشة حين يفتح السائق التطبيق من إشعار
  static set onOpened(void Function(Map<String, dynamic> data)? handler) {
    _onOpened = handler;
    final pending = _pendingOpen;
    if (handler != null && pending != null) {
      _pendingOpen = null;
      _handleOpen(pending);
    }
  }

  static void _handleOpen(Map<String, dynamic> data) {
    final handler = _onOpened;
    if (handler == null) {
      _pendingOpen = data;
      return;
    }
    try {
      handler(data);
    } catch (e) {
      debugPrint('onOpened handler failed: $e');
    }
  }

  /// يُستدعى قبل `runApp`
  static Future<void> init() async {
    // نسخة الويب للمعاينة فقط، ولا إعداد Firebase لها
    if (_initialized || kIsWeb) return;
    try {
      await Firebase.initializeApp();

      const androidInit = AndroidInitializationSettings('@mipmap/logo');
      const iosInit = DarwinInitializationSettings(
        requestAlertPermission: true,
        requestBadgePermission: true,
        requestSoundPermission: true,
      );
      await _local.initialize(
        settings: const InitializationSettings(android: androidInit, iOS: iosInit),
        onDidReceiveNotificationResponse: (response) {
          final payload = response.payload;
          if (payload == null) return;
          try {
            _handleOpen(Map<String, dynamic>.from(jsonDecode(payload) as Map));
          } catch (_) {
            _handleOpen(const {});
          }
        },
      );

      final android = _local.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      await android?.createNotificationChannel(_ordersChannel);
      await android?.createNotificationChannel(_offersChannel);

      // أندرويد ١٣ فما فوق يمنع الإشعارات حتى يأذن المستخدم صراحةً
      await FirebaseMessaging.instance.requestPermission(alert: true, badge: true, sound: true);

      // الرسالة الواردة والتطبيق مفتوح لا يعرضها النظام تلقائياً — نعرضها
      // بأنفسنا، وإلا بدا التطبيق صامتاً وهو يستقبل
      FirebaseMessaging.onMessage.listen((message) {
        final type = message.data['type']?.toString();
        _received.add(type);
        // العرض يرنّ من التطبيق نفسه ما دام أمامه، فلا يُسمع مرّتين. وكذلك
        // الإلغاء: تنبيهه على الشاشة
        if (type != 'new_order' && type != cancelledType) _showForeground(message);
      });

      FirebaseMessaging.onBackgroundMessage(_backgroundHandler);

      // التطبيق في الخلفية والسائق ضغط الإشعار
      FirebaseMessaging.onMessageOpenedApp.listen(
        (message) => _handleOpen(Map<String, dynamic>.from(message.data)),
      );

      // التطبيق كان مقفلاً تماماً: الرسالة التي أقلعته تُقرأ مرّةً واحدة
      final initial = await FirebaseMessaging.instance.getInitialMessage();
      if (initial != null) {
        _handleOpen(Map<String, dynamic>.from(initial.data));
      }

      _initialized = true;
      debugPrint('PushService initialized');
    } catch (e) {
      // غياب Firebase لا يجوز أن يمنع التطبيق من الإقلاع: السائق يعمل
      // بالسوكِت والاستطلاع، والإشعار تحسينٌ لا شرط
      debugPrint('PushService init failed: $e');
    }
  }

  /// أُلغي طلبٌ في يد السائق
  static const cancelledType = 'order_cancelled';

  static final _received = StreamController<String?>.broadcast();

  /// وصل إشعارٌ والتطبيق مفتوح: قد يكون السوكِت مقطوعاً وفي الخبر طلب
  static Stream<String?> get received => _received.stream;

  static Future<void> _showForeground(RemoteMessage message) async {
    final notification = message.notification;
    final title = notification?.title ?? message.data['title']?.toString();
    final body = notification?.body ?? message.data['body']?.toString();
    if (title == null && body == null) return;

    await _local.show(
      id: message.hashCode,
      title: title ?? 'شام ستورز',
      body: body ?? '',
      payload: jsonEncode(message.data),
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          _ordersChannel.id,
          _ordersChannel.name,
          channelDescription: _ordersChannel.description,
          importance: Importance.max,
          priority: Priority.high,
          sound: const RawResourceAndroidNotificationSound('notification'),
          playSound: true,
          enableVibration: true,
          styleInformation: BigTextStyleInformation(body ?? ''),
        ),
        iOS: const DarwinNotificationDetails(presentAlert: true, presentSound: true),
      ),
    );
  }

  /// عرضٌ وصل والتطبيق خلف الشاشة. الوسم هو وسم إشعار الخادم: أيّهما وصل
  /// ثانياً يحلّ محلّ الأول، فلا يرى السائق اثنين ولا يفوته إن تأخّر أحدهما.
  static Future<void> showOffer(
      {required String orderId, required String title, required String body, required Duration remaining}) async {
    if (!_initialized) return;
    try {
      await _local.show(
        id: 0,
        title: title,
        body: body,
        payload: jsonEncode({'orderId': orderId, 'type': 'new_order'}),
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _offersChannel.id,
            _offersChannel.name,
            channelDescription: _offersChannel.description,
            importance: Importance.max,
            priority: Priority.max,
            category: AndroidNotificationCategory.call,
            tag: 'offer-$orderId',
            onlyAlertOnce: true,
            timeoutAfter: remaining.inMilliseconds,
          ),
          iOS: const DarwinNotificationDetails(presentAlert: true, presentSound: true),
        ),
      );
    } catch (e) {
      debugPrint('showOffer failed: ${e.runtimeType}');
    }
  }

  /// انتهى العرض أو قُبل: إشعارٌ يبقى يفتح طلباً لم يعد له
  static Future<void> clearOffer(String orderId) async {
    if (!_initialized) return;
    try {
      await _local.cancel(id: 0, tag: 'offer-$orderId');
    } catch (e) {
      debugPrint('clearOffer failed: ${e.runtimeType}');
    }
  }

  static StreamSubscription<String>? _tokenRefresh;

  /// يُسجَّل عند كل دخول: الرمز يتغيّر مع إعادة التثبيت والتدوير الدوري،
  /// ورمزٌ ميّت عند الخادم يعني إشعاراً يصمت بلا أن يلاحظ أحد.
  ///
  /// `false` إن لم يصل الرمز، ليُعاد حين تعود الشبكة.
  static Future<bool> registerToken(ApiClient api) async {
    if (!_initialized) return true;
    try {
      final token = await FirebaseMessaging.instance.getToken().timeout(const Duration(seconds: 20));
      if (token == null) return false;
      await api.post('/delivery/driver/fcm-token', data: {'fcmToken': token});
      // مستمعٌ واحد: كان كل دخولٍ يضيف آخر، فيُسجَّل الرمز مرّاتٍ وبجلسةٍ قديمة
      await _tokenRefresh?.cancel();
      _tokenRefresh = FirebaseMessaging.instance.onTokenRefresh.listen((fresh) async {
        try {
          await api.post('/delivery/driver/fcm-token', data: {'fcmToken': fresh});
        } catch (e) {
          debugPrint('FCM refresh failed: $e');
        }
      });
      return true;
    } catch (e) {
      debugPrint('registerToken failed: ${e.runtimeType}');
      return false;
    }
  }

  /// هاتفٌ سلّمه السائق لغيره لا تصله إشعارات طلباته
  static Future<void> unregisterToken(ApiClient api) async {
    await _tokenRefresh?.cancel();
    _tokenRefresh = null;
    if (!_initialized) return;
    try {
      if (api.isAuthenticated) await api.post('/delivery/driver/fcm-token', data: {'fcmToken': null});
      await FirebaseMessaging.instance.deleteToken();
    } catch (e) {
      debugPrint('unregisterToken failed: ${e.runtimeType}');
    }
  }

  /// `null` حين لا يمكن معرفته (بلا Firebase)
  static Future<bool?> notificationsAllowed() async {
    if (!_initialized) return null;
    final settings = await FirebaseMessaging.instance.getNotificationSettings();
    return settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;
  }
}

/// معالج الخلفية **يجب** أن يكون دالّة عليا مُعلَّمة — يعمل في عزلة Dart
/// منفصلة لا ترى حالة التطبيق.
@pragma('vm:entry-point')
Future<void> _backgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  debugPrint('Background message: ${message.messageId}');
}
