// السباقات والتكرار: كل حالةٍ مئة مرّة، بزمن وصولٍ عشوائي.

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sham_delivery/services/delivery_outbox.dart';
import 'package:sham_delivery/services/order_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_server.dart';

Future<OrderService> driver(FakeServer server, String id) async {
  final api = server.client(id);
  final service = OrderService(api, DeliveryOutbox(api));
  await service.outbox.open(id);
  await service.refresh();
  return service;
}

Future<void> settle() => Future.delayed(const Duration(milliseconds: 40));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('عشرة سائقين على طلبٍ واحد ×100: فائزٌ واحد، والبقية يُقال لهم', () async {
    for (var round = 0; round < 100; round++) {
      final server = FakeServer(seed: round, maxDelayMs: 1)..addOrder('o');
      final drivers = await Future.wait([for (var i = 0; i < 10; i++) driver(server, 'd$i')]);
      final results = await Future.wait(drivers.map((d) => d.accept('o')));

      final winners = [for (var i = 0; i < 10; i++) if (results[i].ok) 'd$i'];
      expect(winners, [server.orders['o']!['assignedDriverId']], reason: 'الجولة $round');
      for (final (i, r) in results.indexed) {
        if (r.ok) continue;
        expect(r.message, isNotEmpty);
        expect(drivers[i].available, isEmpty, reason: 'الطلب المأخوذ يختفي فوراً عند الخاسر');
      }
    }
  });

  test('غير المتصل ×100: لا يرى ولا يقبل ولا يُرنّ له، ومن أنهى نوبته أثناء القبول لا يخسره', () async {
    for (var round = 0; round < 100; round++) {
      final server = FakeServer(seed: round, maxDelayMs: 1)
        ..legacy = round.isOdd
        ..offDuty.add('d1')
        ..addOrder('o')
        ..addOrder('mine', driver: 'd1');
      final d = await driver(server, 'd1');
      await d.fetchOnline();
      final rings = <String>[];
      d.newOrders.listen((o) => rings.add(o.id));
      expect((d.isOnline, d.available.length, d.assigned.length, d.waiting), (false, 0, 0, 2), reason: 'الجولة $round');
      expect(d.find('o'), isNull);
      expect((await d.accept('o')).ok, isFalse);
      expect(server.count('/accept'), 0);

      expect((await d.setOnline(true)).ok, isTrue);
      expect((d.available.length, d.assigned.length, d.waiting), (1, 1, 0));
      await Future<void>.delayed(Duration.zero);
      expect(rings, isEmpty, reason: 'ما كان ينتظره ليس جديداً');

      final accepting = d.accept('o');
      final leaving = d.setOnline(false);
      expect((await accepting).ok, isTrue);
      await leaving;
      expect((d.isOnline, d.active.single.id, d.assigned.length), (false, 'o', 0));
    }
  });

  test('الخادم يرفض من انتهت نوبته من جهازٍ آخر: يُقال السبب لا «لم يعد متاحاً»', () async {
    final server = FakeServer()..addOrder('o');
    final d = await driver(server, 'd1');
    server.offDuty.add('d1');
    final result = await d.accept('o');
    expect((result.ok, d.isOnline, d.available.length), (false, false, 0));
    expect(result.message, contains('غير متصل'));
    expect(server.orders['o']!['assignedDriverId'], isNull);
  });

  test('مئة ضغطةٍ على «اقبل» = نداءٌ واحد', () async {
    final server = FakeServer()..addOrder('o');
    final d = await driver(server, 'd1');
    final results = await Future.wait([for (var i = 0; i < 100; i++) d.accept('o')]);
    expect(results.every((r) => r.ok), isTrue);
    expect(server.count('/o/accept'), 1);
  });

  test('طلبان بضغطتين متتاليتين ×100: لا يُقبل إلا واحد', () async {
    for (var round = 0; round < 100; round++) {
      final server = FakeServer(seed: round, maxDelayMs: 1)
        ..addOrder('a')
        ..addOrder('b');
      final d = await driver(server, 'd1');
      final results = await Future.wait([d.accept('a'), d.accept('b')]);
      expect(results.where((r) => r.ok).length, 1);
      expect(server.orders.values.where((o) => o['status'] == 'delivering').length, 1);
      expect(server.count('/accept'), 1);
    }
  });

  test('ردّ القبول ضاع ×100: القائمة على الخادم تفصل، ولا يُقال «فشل» لمن فاز', () async {
    for (var round = 0; round < 100; round++) {
      final server = FakeServer(seed: round, maxDelayMs: 1)..addOrder('o');
      final d = await driver(server, 'd1');
      server.loseResponse = (m, p) => p.endsWith('/accept');
      expect((await d.accept('o')).ok, isTrue);
      expect(d.active.single.id, 'o');
    }
  });

  test('انقطع كلّ شيء أثناء القبول: لا نجاحٌ كاذب ولا فشلٌ كاذب', () async {
    final server = FakeServer()..addOrder('o');
    final d = await driver(server, 'd1');
    server.offline = true;
    final result = await d.accept('o');
    expect(result.ok, isFalse);
    expect(result.message, contains('انقطع الاتصال'));
    server.offline = false;
    expect((await d.accept('o')).ok, isTrue);
  });

  test('مئة تحديثٍ دفعةً واحدة تُدمج في نداءين', () async {
    final server = FakeServer()..addOrder('o');
    final d = await driver(server, 'd1');
    server.calls.clear();
    await Future.wait([for (var i = 0; i < 100; i++) d.refresh()]);
    expect(server.count('/driver/orders'), 2);
  });

  test('تحديثٌ بدأ قبل القبول لا يعيد الطلب إلى المتاحة ×100', () async {
    for (var round = 0; round < 100; round++) {
      final server = FakeServer(seed: round, maxDelayMs: 2)..addOrder('o');
      final d = await driver(server, 'd1');
      final refreshing = d.refresh();
      expect((await d.accept('o')).ok, isTrue);
      var flickered = false;
      d.addListener(() => flickered |= d.active.isEmpty);
      await refreshing;
      await d.refresh();
      expect(flickered, isFalse, reason: 'الجولة $round');
      expect(d.active.single.id, 'o');
    }
  });

  test('التنبيه لكل طلبٍ جديد مرّةً واحدة، ولو لم يتغيّر العدد', () async {
    final server = FakeServer()..addOrder('a');
    final d = await driver(server, 'd1');
    final alerts = <String>[];
    d.newOrders.listen((o) => alerts.add(o.id));
    server.orders.remove('a');
    server.addOrder('b');
    await d.refresh();
    await d.refresh();
    await settle();
    expect(alerts, ['b']);
  });

  test('ما يحضّره المحل بعد لا يظهر ولا يرنّ، ولو عيّنه له', () async {
    final server = FakeServer();
    final d = await driver(server, 'd1');
    final alerts = <String>[];
    d.newOrders.listen((o) => alerts.add('${o.id} ${o.status}'));
    server.addOrder('a', driver: 'd1', status: 'preparing');
    server.addOrder('p', driver: 'd1', status: 'pending');
    await d.refresh();
    expect((d.assigned.length, d.available.length, d.find('a')), (0, 0, null));
    server.orders['a']!['status'] = 'ready';
    await d.refresh();
    await d.refresh();
    await settle();
    expect(alerts, ['a ready']);
  });

  test('العرض يختفي مع مهلته، ويرنّ من جديد حين يعود الدور', () {
    fakeAsync((async) {
      final server = FakeServer(maxDelayMs: 0)
        ..addOrder('o')
        ..offDuty.add('d1');
      late OrderService d;
      driver(server, 'd1').then((v) => d = v);
      async.elapse(const Duration(seconds: 1));
      final rings = <String>[];
      d.newOrders.listen((o) => rings.add(o.offer!.id));

      // أُرسل الطلب وهو غير متصل: يصله لحظة اتصاله، ويرنّ له
      server.offer('o', 'd1');
      d.setOnline(true);
      async.elapse(const Duration(seconds: 1));
      expect((d.available.single.id, d.pendingOffer?.id, rings.length), ('o', 'o', 1));
      d.refresh();
      async.elapse(const Duration(seconds: 17));
      expect((d.available.length, rings.length), (1, 1), reason: 'تحديث القائمة لا يعيد الرنين');

      async.elapse(const Duration(seconds: 3));
      expect(d.available, isEmpty, reason: 'انتهت المهلة، ولا خبر من الخادم');
      server.offer('o', 'd1');
      d.refresh();
      async.elapse(const Duration(seconds: 1));
      expect((d.available.length, rings.toSet().length), (1, 2));
      d.dispose();
    });
  });

  test('«ليس الآن» ×100: لا يعود العرض نفسه ولو ضاع الرفض، ويعود الطلب بعرضٍ جديد', () async {
    for (var round = 0; round < 100; round++) {
      final server = FakeServer(seed: round, maxDelayMs: 2)
        ..addOrder('o')
        ..offer('o', 'd1');
      final d = await driver(server, 'd1');
      await d.fetchOnline();
      if (round.isOdd) server.failBefore = (_, path) => path.endsWith('/decline');
      final refreshing = d.refresh();
      final declining = d.decline('o');
      expect(d.available, isEmpty);
      await Future.wait([refreshing, declining]);
      await d.refresh();
      expect(d.available, isEmpty, reason: 'الجولة $round');
      server.offer('o', 'd1');
      await d.refresh();
      expect(d.available.length, 1);
      d.dispose();
    }
  });

  test('قبولٌ عند نهاية المهلة ×100: إمّا له وإمّا يُقال لماذا، ولا يبقى معلّقاً', () async {
    for (var round = 0; round < 100; round++) {
      final server = FakeServer(seed: round, maxDelayMs: 2)
        ..addOrder('o')
        ..offer('o', 'd1');
      final d = await driver(server, 'd1');
      await d.fetchOnline();
      final accepting = d.accept('o');
      final passing = Future<void>.delayed(Duration(microseconds: round * 30), () {
        if (server.orders['o']!['assignedDriverId'] == null) server.offer('o', 'd2');
      });
      final result = await accepting;
      await passing;
      await d.refresh();
      final mine = server.orders['o']!['assignedDriverId'] == 'd1';
      expect((result.ok, d.active.length, d.available.length), (mine, mine ? 1 : 0, 0), reason: 'الجولة $round');
      if (!mine) expect(result.message, contains('مهلة'));
      d.dispose();
    }
  });

  test('صفٌّ فاسد لا يُخفي البقية', () async {
    final server = FakeServer()..addOrder('a');
    server.orders['bad'] = {'status': 'ready', 'assignedDriverId': null};
    expect((await driver(server, 'd1')).available.single.id, 'a');
  });

  test('الاستلام من المحل: يتقدّم بلا شبكة ويُرسل عند عودتها', () async {
    final server = FakeServer()..addOrder('o', driver: 'd1', status: 'delivering');
    final d = await driver(server, 'd1');
    server.offline = true;
    expect((await d.markPickedUp('o')).ok, isTrue);
    expect(d.active.single.pickedUp, isTrue);
    server.offline = false;
    await d.refresh();
    await settle();
    expect(d.active.single.pickedUp, isTrue);
    expect(server.orders['o']!['driverReachedAt'], isNotNull);
  });

  test('الخروج يمحو كلّ أثر، وردٌّ متأخّر لا يعيده ×100', () async {
    for (var round = 0; round < 100; round++) {
      final server = FakeServer(seed: round, maxDelayMs: 1)..addOrder('o');
      final d = await driver(server, 'd1');
      final late = Future.wait([d.refresh(), d.fetchStats(), d.history(HistoryFilter.all).refresh()]);
      d.reset();
      await late;
      expect(d.available, isEmpty);
      expect(d.loaded, isFalse);
      expect(d.stats(EarningsPeriod.week), isNull);
      expect(d.history(HistoryFilter.all).items, isEmpty);
    }
  });

  test('سجلٌّ من ألف طلب: خمسون صفحة، وتمريرٌ محموم لا يكرّر ولا يُسقط', () async {
    final server = FakeServer();
    for (var i = 0; i < 1000; i++) {
      server.history.add({'id': 'h$i', 'orderNumber': '$i', 'status': i % 10 == 0 ? 'cancelled' : 'delivered'});
    }
    final d = await driver(server, 'd1');
    final list = d.history(HistoryFilter.all);
    await list.refresh();
    expect(list.items.length, 20);
    expect(list.total, 1000);
    while (list.hasMore) {
      await Future.wait([for (var i = 0; i < 5; i++) list.loadMore()]);
    }
    expect(list.items.map((o) => o.id).toSet().length, 1000);
    expect(server.count('/driver/history'), 50);

    // التصفية من الخادم: الملغاة موزّعة على كل الصفحات
    final cancelled = d.history(HistoryFilter.cancelled);
    await cancelled.refresh();
    expect(cancelled.total, 100);
    expect(cancelled.items.every((o) => o.isCancelled), isTrue);
  });

  test('أُلغيت رحلته ×100: تخرج من يده، ويُقال «أُلغي» مرّةً واحدة ولو توازت النداءات', () async {
    for (var round = 0; round < 100; round++) {
      final server = FakeServer(seed: round, maxDelayMs: 1)..addOrder('o', driver: 'd1', status: 'delivering');
      final d = await driver(server, 'd1');
      final told = <String>[];
      d.cancellations.listen((o) => told.add(o.id));
      server.cancel('o');
      await Future.wait([d.refresh(), d.refresh(), d.refresh()]);
      await settle();
      await d.refresh();
      await settle();
      expect(d.active, isEmpty, reason: 'الجولة $round');
      expect(told, ['o'], reason: 'الجولة $round');
      expect(d.find('o')!.isCancelled, isTrue);
    }
  });

  test('أُلغيت والشبكة مقطوعة عند السؤال عن السبب: يُسأل ثانيةً حين تعود', () async {
    final server = FakeServer()..addOrder('o', driver: 'd1', status: 'delivering');
    final d = await driver(server, 'd1');
    final told = <String>[];
    d.cancellations.listen((o) => told.add(o.id));
    server
      ..cancel('o')
      ..failBefore = (_, path) => path.endsWith('/history');
    await d.refresh();
    await settle();
    expect((d.active.length, told.length), (0, 0));
    server.failBefore = null;
    await d.refresh();
    await settle();
    expect(told, ['o']);
  });

  test('سلّمها، أو نُقلت لغيره: لا يُقال «أُلغي»', () async {
    final server = FakeServer()
      ..addOrder('mine', driver: 'd1', status: 'delivering')
      ..addOrder('moved', driver: 'd1', status: 'delivering');
    final d = await driver(server, 'd1');
    final told = <String>[];
    d.cancellations.listen((o) => told.add(o.id));
    server.orders['moved']!['assignedDriverId'] = 'd2';
    await d.deliver(d.active.firstWhere((o) => o.id == 'mine'), paymentMethod: 'cash');
    await d.refresh();
    await settle();
    expect((d.active.length, told.length), (0, 0));
    expect(d.find('moved'), isNull);
  });
}
