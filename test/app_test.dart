// التطبيق من الدخول إلى التسليم، كما يستعمله السائق.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app.dart';
import 'support/fake_server.dart';

void main() {
  testWidgets('من الدخول إلى قبض المبلغ', (tester) async {
    final server = FakeServer()..addOrder('o');
    final app = await TestApp.start(tester, server);

    await app.login();
    expect(find.text('5,000 ل.س'), findsWidgets);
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
    expect((server.collections['o'], server.completions['o']), (1, 1));

    await app.tap('عُد إلى الطلبات');
    expect(find.text('أنت خارج النوبة'), findsOneWidget);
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
      await app.tap('أرقام الطوارئ والمحل');
      expect(find.textContaining('112، '), findsOneWidget);
      Navigator.of(tester.element(find.text('الشرطة'))).pop();
      await app.settle();

      await app.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('الطلبات')));
      await tester.tap(find.byTooltip('الإشعارات، 3 غير مقروء'));
      await app.settle();
      await app.tap('علّمها مقروءة');
      await app.tap(find.byType(BackButton));

      await tester.drag(find.text('رسوم التوصيل').first, const Offset(0, -300));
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
}
