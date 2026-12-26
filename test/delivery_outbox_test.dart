// التسليم والمال: لا يضيع، ولا يُسجَّل مرّتين.

import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:sham_delivery/services/delivery_outbox.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_server.dart';

const cash = PendingDelivery(orderId: 'o', orderNumber: '1', paymentMethod: 'cash', amount: 50000);

Future<DeliveryOutbox> open(FakeServer server, [String driver = 'd1']) async {
  final box = DeliveryOutbox(server.client(driver));
  await box.open(driver);
  return box;
}

FakeServer withOrder([int seed = 1]) =>
    FakeServer(seed: seed, maxDelayMs: 1)..addOrder('o', driver: 'd1', status: 'delivering');

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('مئة ضغطةٍ على «سلّمت»: تحصيلٌ واحد وإكمالٌ واحد', () async {
    final server = withOrder();
    final box = await open(server);
    final results = await Future.wait([for (var i = 0; i < 100; i++) box.submit(cash)]);
    expect(results.every((r) => r.result == DeliveryResult.delivered), isTrue);
    expect(server.count('/confirm-payment'), 1);
    expect(server.count('/complete'), 1);
    expect(box.isEmpty, isTrue);
  });

  test('شبكةٌ تُضيّع نصف الردود ×100: المال مرّةً واحدة دائماً', () async {
    for (var round = 0; round < 100; round++) {
      SharedPreferences.setMockInitialValues({});
      final chaos = Random(round);
      final server = withOrder(round)
        ..loseResponse = ((_, __) => chaos.nextBool())
        ..failBefore = (_, __) => chaos.nextInt(4) == 0;
      final box = await open(server);
      await box.submit(cash);
      for (var i = 0; i < 60 && !box.isEmpty; i++) {
        await Future.wait([box.flush(), box.flush(), box.retry('o')]);
      }
      expect(box.isEmpty, isTrue, reason: 'الجولة $round');
      expect(server.collections['o'], 1);
      expect(server.completions['o'], 1);
      expect(server.orders['o']!['collectedAmount'], 50000);
    }
  });

  test('أُغلق التطبيق بلا شبكة: يُستعاد التسليم ويُرسل', () async {
    final server = withOrder()..offline = true;
    final first = await open(server);
    expect((await first.submit(cash)).result, DeliveryResult.queued);
    expect(first.isPending('o'), isTrue);

    final reopened = await open(server);
    expect(reopened.entries.single.amount, 50000);
    server.offline = false;
    await reopened.flush();
    expect(server.orders['o']!['status'], 'delivered');
    expect((await open(server)).isEmpty, isTrue);
  });

  test('هاتفٌ يتناوبه سائقان: لا يُرسل تسليم أحدهما باسم الآخر', () async {
    final server = withOrder()..offline = true;
    final box = await open(server);
    await box.submit(cash);
    box.close();
    final other = await open(server, 'd2');
    server.offline = false;
    await other.flush();
    expect(other.isEmpty, isTrue);
    expect(server.orders['o']!['status'], 'delivering');
    expect((await open(server)).entries, hasLength(1));
  });

  test('رُفض بعد أن حُفظ: يبقى ظاهراً ولا يُعاد تلقائياً', () async {
    final server = withOrder()..offline = true;
    final box = await open(server);
    await box.submit(cash);
    server
      ..offline = false
      ..orders['o']!['status'] = 'cancelled';
    await box.flush();
    expect(box.entries.single.rejection, isNotEmpty);
    expect(box.isPending('o'), isFalse);
    server.calls.clear();
    await box.flush();
    expect(server.calls, isEmpty);
  });

  test('الصورة تلحق التسليم ولا توقفه، ولا يُعاد رفعها إن ضاع ربطها', () async {
    final dir = await Directory.systemTemp.createTemp('proof');
    addTearDown(() => dir.delete(recursive: true));
    final photo = File('${dir.path}/p.jpg')..writeAsBytesSync([0xff, 0xd8]);
    final server = withOrder();
    final box = await open(server);
    final ok = await box.submit(PendingDelivery(orderId: 'o', orderNumber: '1', proofPath: photo.path, paymentMethod: 'cash'));
    expect(ok.result, DeliveryResult.delivered);
    await box.uploadProofs();
    expect(server.orders['o']!['proof'], 'https://img.test/p.jpg');
    expect(box.isEmpty, isTrue);

    server.addOrder('p', driver: 'd1', status: 'delivering');
    final lost = await box
        .submit(PendingDelivery(orderId: 'p', orderNumber: '2', proofPath: '${dir.path}/none.jpg', paymentMethod: 'cash'));
    expect(lost.result, DeliveryResult.delivered);
    await box.uploadProofs();
    expect(box.entries.single.completed, isTrue);
    expect(box.entries.single.rejection, contains('لم تعد على الجهاز'));
    await box.remove('p');

    // الرفع ينجح والربط ينقطع، ثم يُغلق التطبيق
    server.addOrder('q', driver: 'd1', status: 'delivering');
    server
      ..calls.clear()
      ..failBefore = (_, path) => path.endsWith('/proof');
    final kept = File('${dir.path}/q.jpg')..writeAsBytesSync([0xff, 0xd8]);
    await box.submit(PendingDelivery(orderId: 'q', orderNumber: '3', proofPath: kept.path, paymentMethod: 'cash'));
    await box.uploadProofs();
    expect(server.orders['q']!['status'], 'delivered');
    final reopened = await open(server);
    server.failBefore = null;
    await reopened.flush();
    await reopened.uploadProofs();
    expect(server.orders['q']!['proof'], isNotNull);
    expect((server.count('/upload'), server.completions['q'], reopened.isEmpty), (1, 1, true));
  });
}
