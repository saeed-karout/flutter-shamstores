import 'package:flutter/material.dart';

class AppConfig {
  /// عنوان الـAPI.
  ///
  /// كان الافتراضي يشير إلى نشرٍ قديم على DigitalOcean لم يعد يعمل، فأي بناء
  /// بلا `--dart-define` كان يخرج تطبيقاً لا يتصل بشيء — والسائق يرى «تعذّر
  /// الاتصال بالخادم» ويظنّ العطل في هاتفه.
  static const String baseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://shamstores.com/api',
  );
  static const String socketUrl = String.fromEnvironment(
    'SOCKET_URL',
    defaultValue: 'https://shamstores.com',
  );
  static const String appName = 'Shamstores Driver';

  /// نمط خريطةٍ بديل (رابط `style.json`). فارغٌ يعني النمط المضمَّن.
  static const String mapStyleUrl = String.fromEnvironment('MAP_STYLE_URL');

  /// قصيرةٌ عمداً: شبكةٌ متوقّفة لا تردّ بعد عشرين ثانية ما لم تردّ قبلها،
  /// والسائق واقفٌ ينتظر. ما لم يصل يُعاد وحده.
  static const Duration connectTimeout = Duration(seconds: 10);
  static const Duration receiveTimeout = Duration(seconds: 20);

  /// القبول سباقٌ والسائق يحدّق في الزرّ
  static const Duration urgentTimeout = Duration(seconds: 12);

  /// صورةٌ على شبكة EDGE تحتاج دقيقةً ونصفاً، وترفع في الخلفية
  static const Duration uploadTimeout = Duration(minutes: 4);
}

class AppRoutes {
  static const String login = '/login';
  static const String home = '/home';
  static const String orderDetail = '/order-detail';
  static const String trip = '/trip';
}

/// لوحة التطبيق: حبرٌ أخضر على ورقٍ فاتح، والليموني للفعل التالي وحده.
///
/// السائق يقرأ تحت الشمس وبنظرة: التباين أولاً، ولونٌ واحد يقول «اضغط هنا».
class AppColors {
  static const Color ink = Color(0xFF0F2921);
  static const Color inkSoft = Color(0xFF1E4D3F);
  static const Color go = Color(0xFFC8E235);
  static const Color paper = Color(0xFFF3F6F1);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color line = Color(0xFFDFE6DD);
  static const Color muted = Color(0xFF56675F);
  static const Color success = Color(0xFF1F7A45);
  static const Color warning = Color(0xFF9A5B00);
  static const Color warningSoft = Color(0xFFFFF1D6);
  static const Color error = Color(0xFFBF2C2C);
  static const Color info = Color(0xFF1B62A5);
}

/// حالات الطلب.
///
/// **هذه القائمة تطابق تعداد Prisma حرفاً بحرف** — لا اجتهاد فيها. كانت تحوي
/// `accepted` و`completed` وهما لا وجود لهما في الخادم، وتُسقط `served` وهي
/// موجودة: فيقرأ السائق حالةً بالإنجليزية الخام حين تصله، ويرسل حالةً
/// يرفضها الخادم حين يغيّرها.
class OrderStatusHelper {
  static const List<String> all = [
    'pending',
    'preparing',
    'ready',
    'delivering',
    'delivered',
    'served',
    'cancelled',
  ];

  static String getLabel(String status) {
    const labels = {
      'pending': 'قيد الانتظار',
      'preparing': 'قيد التحضير',
      'ready': 'جاهز للاستلام',
      'delivering': 'في الطريق',
      'delivered': 'تم التسليم',
      'served': 'مكتمل',
      'cancelled': 'ملغي',
    };
    return labels[status] ?? status;
  }

  static Color getColor(String status) {
    const colors = {
      'pending': AppColors.info,
      'preparing': AppColors.warning,
      'ready': AppColors.info,
      'delivering': AppColors.ink,
      'delivered': AppColors.success,
      'served': AppColors.success,
      'cancelled': AppColors.error,
    };
    return colors[status] ?? AppColors.muted;
  }

  static IconData getIcon(String status) {
    const icons = {
      'pending': Icons.schedule,
      'preparing': Icons.restaurant_outlined,
      'ready': Icons.inventory_2_outlined,
      'delivering': Icons.delivery_dining,
      'delivered': Icons.verified_outlined,
      'served': Icons.task_alt,
      'cancelled': Icons.cancel_outlined,
    };
    return icons[status] ?? Icons.info_outline;
  }
}

class PaymentHelper {
  static String label(String method) {
    const labels = {
      'cash': 'نقداً',
      'card': 'بطاقة',
      'online': 'أونلاين',
      'sham_cash': 'شام كاش',
    };
    return labels[method] ?? method;
  }

  static IconData icon(String method) {
    const icons = {
      'cash': Icons.payments_outlined,
      'card': Icons.credit_card,
      'online': Icons.language,
      'sham_cash': Icons.phone_android,
    };
    return icons[method] ?? Icons.payments_outlined;
  }
}
