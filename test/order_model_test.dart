// تحليل صفوف الطلبات كما يردّها الخادم فعلاً.
//
// **لماذا هذا الاختبار موجود:** كان `estimatedDeliveryTime` يُقرأ `as String?`
// والعمود في القاعدة `Int?`. والتعيين التلقائي يكتب ٦٠ — فكل طلبٍ عُيّن
// تلقائياً كان يرمي `TypeError`، والرمية تخرج من `map` فتُلغي **القائمة
// كلها**. النتيجة: سائقٌ يرى «لا توجد طلبات جاهزة للاستلام» وثلاثة طلبات
// تنتظره في القاعدة، ولا خطأ ظاهر في أي مكان.
//
// العيّنة أدناه منسوخة من ردّ الإنتاج بحرفه، لا مُختلَقة.

import 'package:flutter_test/flutter_test.dart';
import 'package:sham_delivery/models/order_model.dart';

Map<String, dynamic> sampleRow({Object? estimated = 60}) => {
      'id': 'cmtq62uyz0001vz02jvll0d12',
      'orderNumber': 'ORD-MTQ62UYR-30',
      'customerName': 'Your Love',
      'customerPhone': '0957665455',
      'status': 'ready',
      // أعدادٌ صحيحة لا كسرية — JSON يفكّها `int` لا `double`
      'total': 550,
      'subtotal': 550,
      'discountAmount': 0,
      'deliveryFee': 0,
      'isPaid': false,
      'paymentMethod': 'cash',
      'orderType': 'delivery',
      'deliveryAddress': 'البرامكة، دمشق',
      'deliveryLat': 33.506682,
      'deliveryLng': 36.290889,
      'estimatedDeliveryTime': estimated,
      'createdAt': '2026-09-06T18:50:29.579Z',
      'isAvailable': false,
      'orderItems': const <dynamic>[],
    };

void main() {
  group('DeliveryOrder.fromJson', () {
    test('يقبل الزمن المتوقّع عدداً صحيحاً — وهو ما يرسله الخادم', () {
      final order = DeliveryOrder.fromJson(sampleRow());

      expect(order.estimatedDeliveryTime, 60);
      expect(order.status, 'ready');
      expect(order.isReady, isTrue);
      expect(order.total, 550.0);
    });

    test('يقبل غيابه ونصّه أيضاً', () {
      expect(DeliveryOrder.fromJson(sampleRow(estimated: null)).estimatedDeliveryTime, isNull);
      expect(DeliveryOrder.fromJson(sampleRow(estimated: '45')).estimatedDeliveryTime, 45);
      expect(DeliveryOrder.fromJson(sampleRow(estimated: 'abc')).estimatedDeliveryTime, isNull);
    });

    test('الطلب الجاهز يقع في تبويب «الجديدة»', () {
      final rows = [sampleRow(), sampleRow(), sampleRow()];
      final orders = rows.map(DeliveryOrder.fromJson).toList();

      final newTab = orders.where((o) => o.status == 'ready' || o.status == 'pending');
      expect(newTab.length, 3, reason: 'ثلاثة طلبات جاهزة يجب أن تظهر، لا أن تُلغى القائمة');
    });

    test('صفرُ الإحداثيات يُقرأ غياباً لا نقطةً في خليج غينيا', () {
      final row = sampleRow()..['deliveryLat'] = 0..['deliveryLng'] = 0;
      final order = DeliveryOrder.fromJson(row);

      expect(order.deliveryLat, isNull);
      expect(order.hasDropPoint, isFalse);
    });

    test('القبول ليس استلاماً: الوجهة هي المحل حتى يُسجَّل الاستلام', () {
      final row = sampleRow()..['status'] = 'delivering';
      expect(DeliveryOrder.fromJson(row).stage, TripStage.toPickup);
      expect(DeliveryOrder.fromJson(row..['driverReachedAt'] = '2026-09-06T19:00:00Z').stage, TripStage.toCustomer);
    });

    test('شام كاش يُحصَّل كالنقد، والعربون يُخصم', () {
      final row = sampleRow()
        ..['paymentMethod'] = 'sham_cash'
        ..['depositAmount'] = 150
        ..['depositPaidAt'] = '2026-09-06T18:00:00Z';
      final order = DeliveryOrder.fromJson(row);
      expect(order.needsCollection, isTrue);
      expect(order.amountDue, 400);
      expect(DeliveryOrder.fromJson(row..['isPaid'] = true).needsCollection, isFalse);
    });

    test('الحساب يجمع دائماً إلى الإجمالي', () {
      final row = sampleRow()
        ..['total'] = 52000
        ..['subtotal'] = 50000
        ..['discountAmount'] = 3000
        ..['deliveryFee'] = 5000;
      final order = DeliveryOrder.fromJson(row);
      expect((order.productsTotal, order.deliveryFee, order.otherCharges, order.amountDue), (50000, 5000, 0, 52000));
      // طلبٌ قديم بلا ثمن المنتجات
      final old = DeliveryOrder.fromJson(row..['subtotal'] = null);
      expect((old.productsTotal, old.otherCharges), (50000, 0));
      expect(DeliveryOrder.fromJson(row..['subtotal'] = 49000).otherCharges, 1000);
    });

    test('التوصيل المجاني للعميل لا يُسقط أجرة السائق', () {
      final row = sampleRow()
        ..['total'] = 120000
        ..['subtotal'] = 120000
        ..['deliveryFee'] = 0
        ..['driverFee'] = 7000;
      final order = DeliveryOrder.fromJson(row);
      expect((order.driverFee, order.deliveryFee, order.amountDue, order.otherCharges), (7000, 0, 120000, 0));
      expect(order.copyWith(status: 'delivering').driverFee, 7000);
      // خادمٌ لم يُحدَّث بعد: الأجرة هي رسوم التوصيل كما كانت
      expect(DeliveryOrder.fromJson(sampleRow()..['deliveryFee'] = 5000).driverFee, 5000);

      final stats = DriverStats.fromJson(const {
        'recentDeliveries': [
          {'orderNumber': 'A', 'deliveryFee': 0, 'driverFee': 7000},
          {'orderNumber': 'B', 'deliveryFee': 5000},
        ],
      });
      expect(stats.recent.map((r) => r.fee), [7000, 5000]);
    });

    test('شعار المحل وصور الأصناف وخياراتها', () {
      OrderItem item(Map<String, dynamic> json) => OrderItem.fromJson({'id': 'i', 'quantity': 1, ...json});
      final order = DeliveryOrder.fromJson(sampleRow()
        ..['businessType'] = 'restaurant'
        ..['restaurantLogo'] = 'https://cdn.test/l.webp');
      expect((order.isRestaurant, order.copyWith(status: 'ready').restaurantLogo), (true, 'https://cdn.test/l.webp'));
      expect(item({'image': 'https://cdn.test/i.webp'}).image, 'https://cdn.test/i.webp');
      expect(
          item({
            'size': 'كبير',
            'selectedOptions': [
              {'name': 'الحجم', 'value': 'كبير'},
              {'value': 'ثوم'},
              {'name': 'فارغ'},
              'غريب',
            ],
          }).options,
          ['الحجم: كبير', 'ثوم'],
          reason: 'المقاس داخل الخيارات فلا يُكرَّر');
      // الطلبات القديمة
      expect(item({'size': 'وسط', 'addons': ['جبنة', {'name': 'مخلل'}]}).options, ['وسط', 'جبنة', 'مخلل']);
      expect(item({'selectedOptions': 'x', 'addons': 'y'}).options, isEmpty);
    });

    test('سائقٌ بلا تقييم لا يُعرض له صفر', () {
      expect(DriverStats.fromJson(const {'rating': 0}).rating, isNull);
    });
  });
}
