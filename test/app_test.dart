// التطبيق من الدخول إلى التسليم، كما يستعمله السائق.

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sham_delivery/services/auth_service.dart';
import 'package:sham_delivery/utils/formatters.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app.dart';
import 'support/fake_server.dart';

void main() {
  test('الصورة تُرفع ثم يُحفظ رابطها، ورفعٌ فشل لا يغيّر شيئاً', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final server = FakeServer();
    final auth = AuthService(server.client('d1')..token = null);
    expect(await auth.login('d1@test.local', 'right'), isTrue);
    server.failBefore = (_, path) => path == '/upload';
    expect(await auth.updateProfile(name: 'سامر', phone: '', photo: Uint8List(4)), isNotNull);
    expect((auth.user!.name, auth.user!.avatarUrl, server.count('/auth/profile')), ('أحمد الخطيب', null, 0));

    server.failBefore = null;
    expect(await auth.updateProfile(name: 'سامر', phone: '', photo: Uint8List(4)), isNull);
    expect((auth.user!.name, auth.user!.avatarUrl), ('سامر', 'https://img.test/p.jpg'));
    // تبقى بعد إعادة تشغيل التطبيق
    final restarted = AuthService(server.client('d1')..token = null);
    await restarted.restore();
    expect(restarted.user!.avatarUrl, 'https://img.test/p.jpg');

    expect(await auth.updateProfile(name: 'سامر', phone: '', removePhoto: true), isNull);
    expect(auth.user!.avatarUrl, isNull);
  });

  testWidgets('من الدخول إلى قبض المبلغ', (tester) async {
    final server = FakeServer()
      ..addOrder('o')
      ..offDuty.add('d1');
    final app = await TestApp.start(tester, server);

    await app.login();
    expect(find.text('أنت خارج النوبة'), findsOneWidget);
    expect(find.text('5,000 ل.س'), findsNothing, reason: 'غير المتصل لا يرى طلباً');
    await app.tap('ابدأ النوبة');
    expect(server.offDuty, isEmpty);
    // المبالغ الأربعة على العرض نفسه، قبل أن يقبل
    expect(find.text('تأخذ من العميل'), findsOneWidget);
    expect(find.text('50,000 ل.س'), findsNWidgets(2), reason: 'ما يأخذه، وإجمالي الطلب');
    expect(find.text('أجرتك'), findsOneWidget);
    expect(find.text('5,000 ل.س'), findsWidgets);
    expect(find.text('ثمن المنتجات'), findsOneWidget);
    expect(find.text('45,000 ل.س'), findsOneWidget);
    expect(find.text('إجمالي الطلب'), findsOneWidget);
    expect(find.textContaining('0933000000'), findsNothing, reason: 'رقم الزبون لا يظهر قبل القبول');

    await app.tap('اقبل الطلب');
    expect(server.orders['o']!['assignedDriverId'], 'd1');
    expect(find.text('اسحب: استلمت الطلب'), findsOneWidget, reason: 'الوجهة الأولى هي المحل');

    await app.slide('اسحب: استلمت الطلب');
    expect(server.orders['o']!['driverReachedAt'], isNotNull);

    // بعيدٌ عن الزبون: يُسأل قبل أن يُسجَّل تسليم
    await app.slide('اسحب: سلّمت الطلب');
    expect(find.textContaining('من الزبون'), findsOneWidget);
    await app.tap('أتابع الطريق');
    expect(server.count('/complete'), 0);

    app.geo.moveTo(33.5051, 36.2551);
    await app.settle();
    await app.slide('اسحب: سلّمت الطلب');
    expect(find.text('اسحب: قبضت 50,000 ل.س'), findsOneWidget);
    await app.tap('لم أقبض بعد');
    expect(server.count('/confirm-payment'), 0, reason: 'التراجع لا يسجّل مالاً');

    await app.slide('اسحب: سلّمت الطلب');
    await app.slide('اسحب: قبضت 50,000 ل.س');
    expect(find.text('سُلّم الطلب'), findsOneWidget);
    expect(find.textContaining('أخذت من العميل 50,000 ل.س'), findsOneWidget);
    expect(find.textContaining('أجرتك 5,000 ل.س'), findsOneWidget);
    expect((server.collections['o'], server.completions['o']), (1, 1));

    await app.tap('عُد إلى الطلبات');
    expect(find.text('لا طلبات الآن'), findsOneWidget);
    await app.stop();
  });

  testWidgets('أنهى نوبته: تختفي العروض، ويبقى ما يوصله', (tester) async {
    final server = FakeServer()
      ..addOrder('o')
      ..addOrder('mine', driver: 'd1');
    final app = await TestApp.start(tester, server);
    await app.login();
    expect(find.text('اقبل الطلب'), findsWidgets);
    await app.tap('متصل، تصلك الطلبات');
    expect(server.offDuty, {'d1'});
    expect(find.text('اقبل الطلب'), findsNothing);
    expect(find.textContaining('طلبان جاهزان ينتظران سائقاً'), findsOneWidget);

    server.orders['mine']!['status'] = 'delivering';
    await app.settle(35000);
    expect(find.text('تابع الرحلة'), findsOneWidget, reason: 'البضاعة في يده');
    await app.stop();
  });

  testWidgets('عرضٌ بمهلة: زرّ القبول أمامه، والعدّ ينزل، ثم يختفي وحده', (tester) async {
    final server = FakeServer()
      ..addOrder('o')
      ..addOrder('later', driver: 'd1', status: 'preparing')
      ..offDuty.add('d1');
    final app = await TestApp.start(tester, server);
    await app.login();
    server.offer('o', 'd1');
    await app.tap('ابدأ النوبة');
    await app.settle(1000);
    expect(find.textContaining('قيد التحضير'), findsNothing);
    expect(find.textContaining('يحضّر'), findsNothing);
    // مرئيٌّ دون سحب اللوحة: المهلة لا تتّسع له
    expect(tester.getRect(find.text('اقبل الطلب')).bottom, lessThan(844 - 80));
    expect(find.textContaining('ثانية'), findsWidgets);
    await app.settle(21000);
    expect(find.text('اقبل الطلب'), findsNothing);
    expect(find.text('لا طلبات الآن'), findsOneWidget);
    await app.stop();
  });

  testWidgets('التفاصيل تشرح الطلب خطوةً خطوة، وزرّ القبول بحجمه أسفلها', (tester) async {
    final server = FakeServer()
      ..addOrder('o', extra: {
        'businessType': 'restaurant',
        'orderItems': [
          {
            'id': 'i1',
            'quantity': 2,
            'price': 22500,
            'menuItem': {'name': 'شاورما دجاج'},
            'selectedOptions': [
              {'name': 'الحجم', 'value': 'كبير'}
            ],
          },
        ],
      })
      ..offer('o', 'd1');
    final app = await TestApp.start(tester, server);
    await app.login();
    expect(find.text('اقبل الطلب'), findsOneWidget, reason: 'عرضٌ واحد: زرٌّ واحد في الشريط الثابت');
    await tester.tap(find.text('أجرتك'));
    await app.settle();
    expect(find.text('استلم من مطعم الشام'), findsOneWidget);
    expect(find.text('أوصله إلى الزبون'), findsOneWidget, reason: 'اسم الزبون بعد القبول لا قبله');
    expect(find.text('ريم الحلبي'), findsNothing);
    expect(find.text('تأخذ من العميل 50,000 ل.س'), findsOneWidget);
    final accept = find.ancestor(of: find.text('اقبل الطلب').hitTestable(), matching: find.byType(FilledButton));
    expect(tester.getSize(accept).height, lessThan(80));
    await tester.scrollUntilVisible(find.text('الحجم: كبير'), 200, scrollable: find.byType(Scrollable).last);
    await app.tap(find.text('اقبل الطلب').hitTestable());
    expect(server.orders['o']!['assignedDriverId'], 'd1');
    await app.stop();
  });

  testWidgets('«ليس الآن» من البطاقة: يختفي ويُبلَّغ الخادم', (tester) async {
    final server = FakeServer()
      ..addOrder('o')
      ..offer('o', 'd1');
    final app = await TestApp.start(tester, server);
    await app.login();
    await app.settle(1000);
    await app.tap('ليس الآن');
    expect(find.text('اقبل الطلب'), findsNothing);
    expect((server.count('/decline'), server.offers.length), (1, 0));
    await app.stop();
  });

  testWidgets('انتهت نوبته من جهازٍ آخر والتفاصيل مفتوحة: يُقال السبب ويعود بزرّ', (tester) async {
    final server = FakeServer()..addOrder('o');
    final app = await TestApp.start(tester, server);
    await app.login();
    await app.tap('5,000 ل.س');
    expect(find.text('طلب ${orderRef('N-o')}'), findsOneWidget);
    server.offDuty.add('d1');
    await app.settle(35000);
    expect(find.text('أنت خارج النوبة'), findsOneWidget);
    await app.tap('ابدأ النوبة');
    expect(find.text('طلب ${orderRef('N-o')}'), findsOneWidget);
    await app.tap('اقبل الطلب');
    expect(server.orders['o']!['assignedDriverId'], 'd1');
    await app.stop();
  });

  testWidgets('«اتصل» يعرض المتجر والعميل في المرحلتين', (tester) async {
    final server = FakeServer()..addOrder('o', driver: 'd1', status: 'delivering');
    final app = await TestApp.start(tester, server);
    await app.login();
    await app.tap('تابع الرحلة');
    for (final next in ['اتصل بالمتجر', 'اتصل بالعميل']) {
      await app.tap('اتصل');
      final other = next == 'اتصل بالمتجر' ? 'اتصل بالعميل' : 'اتصل بالمتجر';
      expect(find.textContaining('0111234567'), findsOneWidget);
      expect(find.textContaining('0933000000'), findsOneWidget);
      expect(tester.getTopLeft(find.text(next)).dy, lessThan(tester.getTopLeft(find.text(other)).dy),
          reason: 'من يتّجه إليه الآن أولاً');
      Navigator.of(tester.element(find.text(next))).pop();
      await app.settle();
      if (next == 'اتصل بالمتجر') await app.slide('اسحب: استلمت الطلب');
    }
    await app.stop();
  });

  testWidgets('أرقام SOS من الإدارة تتقدّم، وتبقى حين تنقطع الشبكة', (tester) async {
    final server = FakeServer()
      ..sosContacts.add({'label': 'دعم السائقين', 'phone': '0955444333', 'hint': 'على مدار الساعة'});
    final app = await TestApp.start(tester, server);
    await app.login();
    await app.tap('حسابي');
    server.offline = true;
    await app.tap('أرقام الدعم والطوارئ');
    expect(find.textContaining('0955444333'), findsOneWidget);
    expect(tester.getTopLeft(find.text('دعم السائقين')).dy, lessThan(tester.getTopLeft(find.text('الشرطة')).dy));
    expect(find.textContaining('آخر أرقام وصلت'), findsOneWidget);
    await app.stop();
  });

  testWidgets('السائق يعدّل اسمه وهاتفه', (tester) async {
    final server = FakeServer();
    final app = await TestApp.start(tester, server);
    await app.login();
    await app.tap('حسابي');
    await app.tap('عدّل بياناتك وصورتك');
    await tester.enterText(find.byType(TextFormField).at(1), 'abc');
    await app.tap('احفظ');
    expect(server.count('/auth/profile'), 0, reason: 'رقمٌ فاسد لا يُرسل');
    await tester.enterText(find.byType(TextFormField).at(0), 'سامر الحسن');
    await tester.enterText(find.byType(TextFormField).at(1), '0955123123');
    await app.tap('احفظ');
    expect(server.profiles['d1'], {'name': 'سامر الحسن', 'phone': '0955123123'});
    expect(find.text('سامر الحسن'), findsOneWidget);
    await app.stop();
  });

  testWidgets('سحبةٌ ناقصة لا تُسلّم شيئاً', (tester) async {
    final server = FakeServer()..addOrder('o', driver: 'd1', status: 'delivering');
    final app = await TestApp.start(tester, server);
    await app.login();
    await app.tap('تابع الرحلة');
    await tester.timedDrag(find.text('اسحب: استلمت الطلب'), const Offset(-120, 0), const Duration(milliseconds: 200));
    await tester.tap(find.text('اسحب: استلمت الطلب'));
    await app.settle();
    expect(server.count('/reached-restaurant'), 0);
    await app.stop();
  });

  testWidgets('سبقه سائقٌ آخر: يُقال له ويختفي الطلب', (tester) async {
    final server = FakeServer()..addOrder('o');
    final app = await TestApp.start(tester, server);
    await app.login();
    server.orders['o']!['assignedDriverId'] = 'd2';
    await app.tap('اقبل الطلب');
    expect(find.text('سبقك سائق آخر إلى هذا الطلب'), findsOneWidget);
    expect(find.text('اقبل الطلب'), findsNothing);
    await app.stop();
  });

  testWidgets('تسليمٌ بلا شبكة: يُحفظ، ثم يُرسل وحده', (tester) async {
    final server = FakeServer()
      ..addOrder('o', driver: 'd1', status: 'delivering', extra: {'driverReachedAt': '2026-01-01T00:00:00Z', 'isPaid': true});
    final app = await TestApp.start(tester, server);
    await app.login();
    await app.tap('تابع الرحلة');
    app.geo.moveTo(33.505, 36.255);
    await app.settle();
    server.offline = true;
    await app.slide('اسحب: سلّمت الطلب');
    expect(find.text('التسليم محفوظ'), findsOneWidget);
    await app.tap('عُد إلى الطلبات');
    expect(find.textContaining('محفوظ'), findsWidgets);

    server.offline = false;
    await app.settle(35000);
    expect(server.completions['o'], 1);
    expect(find.textContaining('محفوظ'), findsNothing);
    await app.stop();
  });

  testWidgets('شبكةٌ متوقّفة عند الباب: لا ينتظر، ويُرسل وحده', (tester) async {
    final server = FakeServer()
      ..addOrder('o', driver: 'd1', status: 'delivering', extra: {'driverReachedAt': '2026-01-01T00:00:00Z'});
    final app = await TestApp.start(tester, server);
    await app.login();
    await app.tap('تابع الرحلة');
    app.geo.moveTo(33.505, 36.255);
    await app.settle();
    server.stalled = true;
    await app.slide('اسحب: سلّمت الطلب');
    await app.slide('اسحب: قبضت 50,000 ل.س');
    await app.settle(8000);
    expect(find.text('التسليم محفوظ'), findsOneWidget, reason: 'ثماني ثوانٍ لا نصف دقيقة');
    await app.tap('عُد إلى الطلبات');
    expect(find.textContaining('أخذت 50,000 ل.س'), findsOneWidget);
    server.stalled = false;
    await app.settle(3000);
    expect((server.collections['o'], server.completions['o']), (1, 1));
    expect(find.textContaining('محفوظ'), findsNothing);
    await app.stop();
  });

  testWidgets('أُغلق التطبيق في منتصف الرحلة وفُتح بلا إنترنت: الطلب ورقم العميل باقيان', (tester) async {
    final server = FakeServer()..addOrder('o', driver: 'd1', status: 'delivering');
    var app = await TestApp.start(tester, server);
    await app.login();
    await app.stop();
    server.offline = true;
    app = await TestApp.start(tester, server, keepStorage: true);
    expect(find.text('متصل، تصلك الطلبات'), findsOneWidget);
    expect(find.textContaining('الإنترنت مقطوع أو ضعيف'), findsOneWidget);
    await app.tap('تابع الرحلة');
    await app.tap('اتصل');
    expect(find.textContaining('0933000000'), findsOneWidget);
    await app.stop();
  });

  testWidgets('انتهت الجلسة والرحلة مفتوحة: تُغلق ويُقال السبب', (tester) async {
    final server = FakeServer()..addOrder('o', driver: 'd1', status: 'delivering');
    final app = await TestApp.start(tester, server);
    await app.login();
    await app.tap('تابع الرحلة');
    server.revoked.add('d1');
    await app.settle(35000);
    expect(find.text('دخول السائق'), findsOneWidget);
    expect(find.textContaining('انتهت جلستك'), findsOneWidget);
    await app.stop();
  });

  // هاتفٌ صغير بخطٍّ مكبَّر: أيّ فيضٍ في التخطيط يُسقط الاختبار
  for (final (size, scale) in [(const Size(320, 568), 1.3), (const Size(390, 844), 1.6)]) {
    testWidgets('كل الشاشات على ${size.width.toInt()} بخطٍّ ×$scale', (tester) async {
      final server = FakeServer()
        ..addOrder('o', extra: {'notes': 'الجرس معطّل، اتصل عند الوصول', 'isGift': true, 'giftHidePrices': true})
        ..addOrder('p', driver: 'd1', status: 'preparing');
      for (var i = 0; i < 45; i++) {
        server.history.add({
          'id': 'h$i',
          'orderNumber': 'ORD-MTQ62UYR-$i',
          'status': i % 5 == 0 ? 'cancelled' : 'delivered',
          'deliveryFee': 7500,
          'restaurantName': 'مطعم الشام للمأكولات الشرقية',
          'createdAt': DateTime.now().subtract(Duration(hours: i * 7)).toUtc().toIso8601String(),
        });
        server.notifications.add({'id': 'n$i', 'type': 'new_order', 'title': 'طلب متاح', 'message': 'من مطعم الشام', 'isRead': i > 2});
      }
      server.tickets.add({'id': 't', 'subject': 'مبلغ أو تحصيل', 'description': 'فرق في المبلغ', 'status': 'open'});
      final app = await TestApp.start(tester, server, size: size, textScale: scale);
      await app.login();

      await app.tap('السجل');
      for (var i = 0; i < 12; i++) {
        await tester.drag(find.byType(ListView).last, const Offset(0, -900));
        await app.settle(300);
      }
      expect(server.count('/driver/history'), 3, reason: 'ثلاث صفحات لخمسة وأربعين طلباً');
      await app.tap('ملغاة');
      await app.tap('الأرباح');
      expect(find.text('125,000 ل.س'), findsOneWidget);
      await app.tap('حسابي');
      await tester.drag(find.byType(ListView).last, const Offset(0, -500));
      await app.settle();
      await app.tap('بلاغاتي');
      await app.tap('بلاغ جديد');
      await tester.enterText(find.byType(TextField), 'فرقٌ في مبلغ أمس');
      await app.tap('أرسل البلاغ');
      expect(server.tickets, hasLength(2));
      await app.tap(find.byType(BackButton));
      await app.tap('أرقام الدعم والطوارئ');
      expect(find.textContaining('112، '), findsOneWidget);
      Navigator.of(tester.element(find.text('الشرطة'))).pop();
      await app.settle();

      await app.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('الطلبات')));
      await tester.tap(find.byTooltip('الإشعارات، 3 غير مقروء'));
      await app.settle();
      await app.tap('علّمها مقروءة');
      await app.tap(find.byType(BackButton));

      await tester.drag(find.text('أجرتك').first, const Offset(0, -300));
      await app.settle();
      await app.tap('اقبل الطلب');
      await app.tap(find.byTooltip('تفاصيل الطلب'));
      await app.tap('تابع الرحلة');
      await tester.ensureVisible(find.text('اسحب: استلمت الطلب'));
      await tester.timedDrag(find.text('اسحب: استلمت الطلب'), Offset(-size.width + 30, 0), const Duration(milliseconds: 300));
      await app.settle();
      app.geo.moveTo(33.505, 36.255);
      await app.settle();
      await tester.ensureVisible(find.text('اسحب: سلّمت الطلب'));
      await tester.timedDrag(find.text('اسحب: سلّمت الطلب'), Offset(-size.width + 30, 0), const Duration(milliseconds: 300));
      await app.settle();
      expect(find.text('كيف دفع؟'), findsOneWidget);
      await app.stop();
    });
  }

  testWidgets('ألغته الإدارة والرحلة مفتوحة: تتوقّف ويُقال السبب', (tester) async {
    final server = FakeServer()..addOrder('o', driver: 'd1', status: 'delivering');
    final app = await TestApp.start(tester, server);
    await app.login();
    await app.tap('تابع الرحلة');
    expect(find.text('اسحب: استلمت الطلب'), findsOneWidget);
    server.cancel('o');
    await tester.pump(const Duration(seconds: 31));
    await app.settle();
    expect(find.text('أُلغي هذا الطلب'), findsOneWidget);
    expect(find.textContaining('فأعدها إلى المحل'), findsOneWidget);
    expect(find.text('اسحب: استلمت الطلب'), findsNothing);
    await app.tap('عُد إلى الطلبات');
    expect(find.text('تابع الرحلة'), findsNothing);
    await app.stop();
  });

  testWidgets('ألغته الإدارة وهو في شاشةٍ أخرى: تنبيهٌ يُقرأ ويُغلق', (tester) async {
    final server = FakeServer()..addOrder('o', driver: 'd1', status: 'delivering');
    final app = await TestApp.start(tester, server);
    await app.login();
    server.cancel('o');
    await tester.pump(const Duration(seconds: 31));
    await app.settle();
    expect(find.text('أُلغي هذا الطلب'), findsOneWidget);
    expect(find.textContaining('N-o'), findsOneWidget);
    await app.tap('فهمت');
    expect(find.text('أُلغي هذا الطلب'), findsNothing);
    await app.stop();
  });

  testWidgets('محلٌّ بلا موقع ولا أجرة: يُقال من الناقص، والعنوان المكتوب ظاهر', (tester) async {
    final server = FakeServer()
      ..addOrder('o', driver: 'd1', status: 'delivering', extra: {
        'deliveryFee': 0,
        'driverFee': 0,
        'total': 45000,
        'deliveryLat': null,
        'deliveryLng': null,
        'restaurant': {'name': 'متجر التقنية', 'address': 'حمص، شارع الدبلان', 'phone': '0111234567'},
      });
    final app = await TestApp.start(tester, server);
    await app.login();
    await app.tap('تابع الرحلة');
    expect(find.text('لم يحدّد المحل موقعه على الخريطة'), findsOneWidget);
    expect(find.text('حمص، شارع الدبلان'), findsOneWidget);
    expect(find.textContaining('ثم إلى العميل: المزة'), findsOneWidget);
    expect(find.text('ابحث عن العنوان'), findsOneWidget);
    expect(find.text('لم يحدّدها المحل'), findsOneWidget);
    expect(find.textContaining('مجاني'), findsNothing);

    await app.slide('اسحب: استلمت الطلب');
    expect(find.text('لم يحدّد العميل موقعه على الخريطة'), findsOneWidget);
    expect(find.textContaining('المزة، شارع الجلاء'), findsOneWidget);
    await app.stop();
  });

  testWidgets('توصيلٌ مجاني فعلاً: مجاني للعميل، وأجرة السائق كاملة', (tester) async {
    final server = FakeServer()..addOrder('o', extra: {'deliveryFee': 0, 'driverFee': 7000, 'total': 45000});
    final app = await TestApp.start(tester, server);
    await app.login();
    expect(find.text('مجاني للعميل'), findsOneWidget);
    expect(find.text('7,000 ل.س'), findsWidgets);
    await app.stop();
  });
}
