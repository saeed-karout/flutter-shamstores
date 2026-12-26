// شبكة سوريا بمقابس حقيقية: بطءٌ وانقطاعٌ وتوقّف. المدد تُقاس كما ينتظرها السائق.

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sham_delivery/services/delivery_outbox.dart';
import 'package:sham_delivery/services/order_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_server.dart';
import 'support/weak_network.dart';

Future<OrderService> launch(WeakNetwork net, String id) async {
  final api = net.client(id);
  final service = OrderService(api, DeliveryOutbox(api));
  await service.outbox.open(id);
  await service.restore(id);
  return service;
}

Future<bool> until(bool Function() done, Duration limit) async {
  final watch = Stopwatch()..start();
  while (!done()) {
    if (watch.elapsed > limit) return false;
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  return true;
}

Future<String> photo(int bytes) async {
  final dir = await Directory.systemTemp.createTemp('weak');
  addTearDown(() => dir.delete(recursive: true).catchError((_) => dir));
  return (File('${dir.path}/p.jpg')..writeAsBytesSync(Uint8List(bytes))).path;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('EDGE وشبكةٌ متوقّفة: لا انتظار طويل ولا تسليم ضائع', () async {
    Future<void> slowPhoto() async {
      // 40 كيلوبت في الثانية وثانيةٌ ذهاباً وإياباً
      final server = FakeServer()..addOrder('o', driver: 'd1', status: 'delivering');
      final net = await WeakNetwork.start(server, latency: const Duration(milliseconds: 500), bandwidth: 5000);
      final d = await launch(net, 'd1');
      await d.refresh();
      final watch = Stopwatch()..start();
      final result = await d.deliver(d.active.single, paymentMethod: 'cash', proofPath: await photo(90000));
      expect(result.result, DeliveryResult.delivered);
      expect(watch.elapsed.inSeconds, lessThan(8));
      expect(server.orders['o']!['proof'], isNull, reason: 'التسليم سبق الصورة');
      expect(await until(() => d.outbox.isEmpty, const Duration(seconds: 50)), isTrue);
      expect(server.orders['o']!['proof'], isNotNull);
      expect((server.count('/upload'), server.collections['o'], server.completions['o']), (1, 1, 1));
      await net.close();
    }

    Future<void> stalledDoor() async {
      final server = FakeServer()..addOrder('o', driver: 'd1', status: 'delivering');
      final net = await WeakNetwork.start(server);
      final d = await launch(net, 'd1');
      await d.refresh();
      net.stalled = true;
      final watch = Stopwatch()..start();
      final result = await d.deliver(d.active.single, paymentMethod: 'cash');
      expect(result.result, DeliveryResult.queued);
      expect(watch.elapsed.inSeconds, lessThan(10));
      expect(d.active, isEmpty, reason: 'لا يُعرض كأنه ما زال عليه');
      net.stalled = false;
      expect(await until(() => d.outbox.isEmpty, const Duration(seconds: 5)), isTrue);
      expect((server.collections['o'], server.completions['o']), (1, 1));
      await net.close();
    }

    Future<void> stalledAccept() async {
      final server = FakeServer()..addOrder('o');
      final net = await WeakNetwork.start(server);
      final d = await launch(net, 'd1');
      await d.refresh();
      net.stalled = true;
      final watch = Stopwatch()..start();
      final result = await d.accept('o');
      expect(result.ok, isFalse);
      expect(watch.elapsed.inSeconds, lessThan(27));
      // وصل القبول حين عادت الشبكة: الطلب له، ويظهر
      net.stalled = false;
      await until(() => server.orders['o']!['status'] == 'delivering', const Duration(seconds: 2));
      await d.refresh();
      expect(d.active.length + d.available.length, 1);
      await net.close();
    }

    Future<void> stalledList() async {
      final server = FakeServer();
      final net = await WeakNetwork.start(server);
      final d = await launch(net, 'd1');
      await d.refresh();
      net.stalled = true;
      final watch = Stopwatch()..start();
      await d.refresh();
      expect(watch.elapsed.inSeconds, lessThan(23));
      expect(d.error, contains('ضعيفة'));

      // تبدّلت الشبكة والنداء معلّق على الاتصال الميّت
      final hung = d.refresh();
      await Future<void>.delayed(const Duration(seconds: 1));
      server.addOrder('new');
      net.stalled = false;
      watch.reset();
      unawaited(d.refresh(restart: true));
      await hung;
      expect(watch.elapsed.inSeconds, lessThan(2));
      expect((d.error, d.find('new') != null), (null, true));
      await net.close();
    }

    await Future.wait([slowPhoto(), stalledDoor(), stalledAccept(), stalledList()]);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('ثلث الاتصالات تنقطع والتطبيق يُغلق أثناءها، 30 رحلة: لا مال ولا صورة ولا مرحلة تضيع', () async {
    Future<void> trip(int seed) async {
      final id = 'd$seed', order = 'o$seed';
      final server = FakeServer(seed: seed)..addOrder(order);
      final net = await WeakNetwork.start(server, latency: const Duration(milliseconds: 15), seed: seed)..dropRate = 0.35;
      final random = Random(seed);
      final proof = await photo(20000);
      var d = await launch(net, id);
      Future<void> maybeRestart() async {
        if (random.nextInt(3) != 0) return;
        // النظام قتل التطبيق: نداءاته تموت معه
        d.outbox.close();
        d.api.dio.close(force: true);
        d = await launch(net, id);
      }

      for (var i = 0; i < 60 && server.orders[order]!['status'] != 'delivering'; i++) {
        await d.refresh();
        await d.accept(order);
      }
      for (var i = 0; i < 60 && d.active.isEmpty; i++) {
        await d.refresh();
      }
      await d.markPickedUp(order);
      await maybeRestart();
      expect(d.active.single.pickedUp, isTrue, reason: 'الرحلة $seed: الاستلام يبقى بعد إعادة التشغيل');
      for (var i = 0; i < 60 && server.orders[order]!['driverReachedAt'] == null; i++) {
        await d.refresh();
        await Future<void>.delayed(const Duration(milliseconds: 60));
      }
      await d.deliver(d.active.single, paymentMethod: 'cash', proofPath: proof);
      await maybeRestart();
      for (var i = 0; i < 100 && !d.outbox.isEmpty; i++) {
        await d.outbox.flush();
        await d.outbox.uploadProofs();
      }
      expect(d.outbox.entries.map((e) => e.rejection), isEmpty, reason: 'الرحلة $seed');
      final row = server.orders[order]!;
      expect((row['status'], row['proof'] != null, row['driverReachedAt'] != null), ('delivered', true, true));
      expect((server.collections[order], server.completions[order]), (1, 1), reason: 'الرحلة $seed');
      await net.close();
    }

    for (var from = 0; from < 30; from += 10) {
      await Future.wait([for (var i = from; i < from + 10; i++) trip(i)]);
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('الخروج يمحو عناوين العملاء من الهاتف، وسائقٌ آخر لا يراها', () async {
    final server = FakeServer()
      ..addOrder('mine', driver: 'd1', status: 'delivering')
      ..addOrder('stranger');
    final net = await WeakNetwork.start(server);
    final d = await launch(net, 'd1');
    await d.refresh();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('driver_orders_d1')!;
    expect((saved.contains('mine'), saved.contains('stranger')), (true, false), reason: 'العروض لا تُحفظ');
    expect((await launch(net, 'd2')).active, isEmpty);
    d.reset();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(prefs.getString('driver_orders_d1'), isNull);
    await net.close();
  });
}
