
import 'package:clock/clock.dart';

double _double(dynamic value, [double fallback = 0]) {
  if (value is num) return value.toDouble();
  return double.tryParse('${value ?? ''}') ?? fallback;
}

/// الإحداثيات: `null` لا صفر. الصفر نقطةٌ في خليج غينيا، وطلبٌ بلا موقع كان
/// يُرسم هناك وتُحسب مسافته بآلاف الكيلومترات.
double? _coordinate(dynamic value) {
  final parsed = value is num ? value.toDouble() : double.tryParse('${value ?? ''}');
  return parsed == null || parsed == 0 || !parsed.isFinite ? null : parsed;
}

bool _bool(dynamic value) => value == true || value == 1 || value == 'true' || value == '1';

String? _text(dynamic value) {
  if (value == null) return null;
  final text = value.toString().trim();
  return text.isEmpty ? null : text;
}

/// أين السائق من الطلب.
///
/// **الخادم يضع `delivering` لحظة القبول** لا لحظة الاستلام. فقراءة الحالة
/// وحدها كانت توجّه السائق إلى الزبون قبل أن يمرّ بالمحل. الفارق في
/// `driverReachedAt`: يُسجَّل حين يستلم الطلب فعلاً.
enum TripStage { waiting, toPickup, toCustomer, done }

/// الطلب يُعرض على سائقٍ واحد لثوانٍ، ثم ينتقل إلى غيره
class OrderOffer {
  final String id;
  final DateTime endsAt;

  const OrderOffer(this.id, this.endsAt);

  /// المهلة كاملةً كما يعطيها الخادم
  static const length = Duration(seconds: 20);

  /// الخادم يرسل ما بقي لا ساعة الانتهاء: ساعة الهاتف قد تخطئ بدقائق
  static OrderOffer? parse(Object? json) {
    if (json is! Map || json['expiresInMs'] is! num) return null;
    return OrderOffer('${json['offerId']}', clock.now().add(Duration(milliseconds: (json['expiresInMs'] as num).round())));
  }

  Duration get remaining {
    final left = endsAt.difference(clock.now());
    return left.isNegative ? Duration.zero : left;
  }

  bool get isOver => remaining == Duration.zero;
}

class DeliveryOrder {
  final String id;
  final String orderNumber;
  final String? customerName;
  final String? customerPhone;
  final String? customerAvatar;
  final String? deliveryAddress;
  final double? deliveryLat;
  final double? deliveryLng;
  final String status;
  final double total;
  final double subtotal;
  final double discountAmount;

  /// ما يدفعه العميل للتوصيل. صفرٌ حين يكون مجانياً له
  final double deliveryFee;

  /// أجرة السائق: كاملةٌ ولو كان التوصيل مجانياً للعميل، والفرق على المحلّ
  final double driverFee;
  final double depositPaid;
  final bool isPaid;
  final bool paymentCollected;
  final String paymentMethod;
  final String createdAt;
  final String? notes;
  final String? restaurantName;
  final String? restaurantLogo;

  /// مطعمٌ لا متجر. ومن خادمٍ أقدم: `false`
  final bool isRestaurant;
  final String? restaurantAddress;
  final String? restaurantPhone;
  final double? restaurantLat;
  final double? restaurantLng;

  /// بالدقائق. العمود عددٌ صحيح، وقراءته نصاً كانت تُسقط القائمة كلها.
  final int? estimatedDeliveryTime;
  final List<OrderItem> items;

  /// جاهزٌ ولم يُعيَّن لأحد بعد
  final bool isAvailable;

  /// `null` إن كان خارج دورة العرض: في يده، أو من خادمٍ أقدم
  final OrderOffer? offer;
  final bool pickedUp;

  /// التاجر وعد الزبون بمعاينة البضاعة قبل الدفع
  final bool inspectionAllowed;
  final bool isGift;
  final bool hidePrices;

  const DeliveryOrder({
    required this.id,
    required this.orderNumber,
    this.customerName,
    this.customerPhone,
    this.customerAvatar,
    this.deliveryAddress,
    this.deliveryLat,
    this.deliveryLng,
    required this.status,
    required this.total,
    this.subtotal = 0,
    this.discountAmount = 0,
    this.deliveryFee = 0,
    this.driverFee = 0,
    this.depositPaid = 0,
    this.isPaid = false,
    this.paymentCollected = false,
    this.paymentMethod = 'cash',
    required this.createdAt,
    this.notes,
    this.restaurantName,
    this.restaurantLogo,
    this.isRestaurant = false,
    this.restaurantAddress,
    this.restaurantPhone,
    this.restaurantLat,
    this.restaurantLng,
    this.estimatedDeliveryTime,
    this.items = const [],
    this.isAvailable = false,
    this.offer,
    this.pickedUp = false,
    this.inspectionAllowed = false,
    this.isGift = false,
    this.hidePrices = false,
  });

  factory DeliveryOrder.fromJson(Map<String, dynamic> json) {
    final business = json['restaurant'] ?? json['store'];
    final place = business is Map ? business : const {};
    final creator = json['creator'] is Map ? json['creator'] as Map : const {};
    final id = _text(json['id']);
    if (id == null) throw const FormatException('order without id');

    return DeliveryOrder(
      id: id,
      orderNumber: _text(json['orderNumber']) ?? '',
      customerName: _text(json['customerName']),
      customerPhone: _text(json['customerPhone']),
      customerAvatar: _text(json['customerAvatar'] ?? creator['avatarUrl']),
      deliveryAddress: _text(json['deliveryAddress']),
      deliveryLat: _coordinate(json['deliveryLat']),
      deliveryLng: _coordinate(json['deliveryLng']),
      status: _text(json['status']) ?? 'pending',
      total: _double(json['total']),
      subtotal: _double(json['subtotal']),
      discountAmount: _double(json['discountAmount']),
      deliveryFee: _double(json['deliveryFee']),
      // خادمٌ أقدم لا يرسلها: كانت الأجرة هي رسوم التوصيل
      driverFee: _double(json['driverFee'] ?? json['deliveryFee']),
      depositPaid: json['depositPaidAt'] == null ? 0 : _double(json['depositAmount']),
      isPaid: _bool(json['isPaid']),
      paymentCollected: json['paymentCollectedAt'] != null,
      paymentMethod: _text(json['paymentMethod']) ?? 'cash',
      createdAt: _text(json['createdAt']) ?? '',
      notes: _text(json['notes']),
      restaurantName: _text(json['restaurantName'] ?? place['name']),
      restaurantLogo: _text(json['restaurantLogo']),
      isRestaurant: json['businessType'] == 'restaurant',
      restaurantAddress: _text(json['restaurantAddress'] ?? place['address']),
      restaurantPhone: _text(json['restaurantPhone'] ?? place['phone']),
      restaurantLat: _coordinate(json['restaurantLat'] ?? place['latitude']),
      restaurantLng: _coordinate(json['restaurantLng'] ?? place['longitude']),
      estimatedDeliveryTime: switch (json['estimatedDeliveryTime']) {
        final num n => n.round(),
        final String s => int.tryParse(s),
        _ => null,
      },
      isAvailable: json['isAvailable'] == true,
      offer: OrderOffer.parse(json['offer']),
      pickedUp: json['driverReachedAt'] != null,
      inspectionAllowed: _bool(json['inspectionAllowed']),
      isGift: _bool(json['isGift']),
      hidePrices: _bool(json['giftHidePrices']),
      items: [
        for (final item in json['orderItems'] is List ? json['orderItems'] as List : const [])
          if (item is Map) OrderItem.fromJson(Map<String, dynamic>.from(item)),
      ],
    );
  }

  DeliveryOrder copyWith({String? status, bool? isAvailable, bool? pickedUp}) => DeliveryOrder(
        id: id,
        orderNumber: orderNumber,
        customerName: customerName,
        customerPhone: customerPhone,
        customerAvatar: customerAvatar,
        deliveryAddress: deliveryAddress,
        deliveryLat: deliveryLat,
        deliveryLng: deliveryLng,
        status: status ?? this.status,
        total: total,
        subtotal: subtotal,
        discountAmount: discountAmount,
        deliveryFee: deliveryFee,
        driverFee: driverFee,
        depositPaid: depositPaid,
        isPaid: isPaid,
        paymentCollected: paymentCollected,
        paymentMethod: paymentMethod,
        createdAt: createdAt,
        notes: notes,
        restaurantName: restaurantName,
        restaurantLogo: restaurantLogo,
        isRestaurant: isRestaurant,
        restaurantAddress: restaurantAddress,
        restaurantPhone: restaurantPhone,
        restaurantLat: restaurantLat,
        restaurantLng: restaurantLng,
        estimatedDeliveryTime: estimatedDeliveryTime,
        items: items,
        isAvailable: isAvailable ?? this.isAvailable,
        offer: offer,
        pickedUp: pickedUp ?? this.pickedUp,
        inspectionAllowed: inspectionAllowed,
        isGift: isGift,
        hidePrices: hidePrices,
      );

  /// النقد وشام كاش يُحصَّلان عند الباب، والخادم يشترط تسجيلهما قبل الإكمال.
  /// كان الشرط هنا للنقد وحده، فيعلق كل طلب شام كاش بلا طريقٍ لإكماله.
  bool get needsCollection =>
      !isPaid && !paymentCollected && (paymentMethod == 'cash' || paymentMethod == 'sham_cash');

  /// ما يقبضه السائق: الإجمالي ناقصاً عربوناً دُفع مسبقاً
  double get amountDue => (total - depositPaid).clamp(0, double.infinity).toDouble();

  /// ثمن المنتجات قبل الخصم. الطلبات القديمة بلا `subtotal`، فيُستخرج.
  double get productsTotal => subtotal > 0 ? subtotal : total - deliveryFee + discountAmount;

  /// ما في الإجمالي ولا يفسّره منتجٌ ولا خصمٌ ولا توصيل. صفرٌ في العادة، وإن
  /// وُجد يُعرض سطراً بدل أن يرى السائق جمعاً لا يستقيم.
  double get otherCharges => total - (productsTotal - discountAmount + deliveryFee);

  TripStage get stage => switch (status) {
        'delivering' => pickedUp ? TripStage.toCustomer : TripStage.toPickup,
        'delivered' || 'served' || 'cancelled' => TripStage.done,
        _ => TripStage.waiting,
      };

  bool get isReady => status == 'ready';
  bool get isDelivering => status == 'delivering';
  bool get isCompleted => status == 'delivered' || status == 'served';
  bool get isCancelled => status == 'cancelled';

  bool get hasPickupPoint => restaurantLat != null && restaurantLng != null;
  bool get hasDropPoint => deliveryLat != null && deliveryLng != null;

  int get itemCount => items.fold(0, (sum, item) => sum + item.quantity);

  String get itemsSummary =>
      items.isEmpty ? 'لا تفاصيل للأصناف' : items.map((i) => '${i.itemName} ×${i.quantity}').join('، ');
}

class OrderItem {
  final String id;
  final String itemName;
  final int quantity;
  final double price;
  final String? image;

  /// ما اختاره الزبون: «اللون: أسود»، «كبير»، «جبنة إضافية»
  final List<String> options;
  final String? notes;

  const OrderItem({
    required this.id,
    required this.itemName,
    required this.quantity,
    required this.price,
    this.image,
    this.options = const [],
    this.notes,
  });

  /// الخيارات المفصّلة إن وُجدت، وإلا المقاس والإضافات كما كانت تُحفظ قديماً
  static List<String> _options(Map<String, dynamic> json) {
    final selected = [
      for (final option in json['selectedOptions'] is List ? json['selectedOptions'] as List : const [])
        if (option is Map && _text(option['value']) != null)
          [_text(option['name']), _text(option['value'])].nonNulls.join(': '),
    ];
    if (selected.isNotEmpty) return selected;
    return [
      _text(json['size']),
      for (final addon in json['addons'] is List ? json['addons'] as List : const [])
        _text(addon is Map ? addon['name'] : addon),
    ].nonNulls.toList();
  }

  factory OrderItem.fromJson(Map<String, dynamic> json) {
    final source = json['menuItem'] ?? json['product'];
    return OrderItem(
      id: _text(json['id']) ?? '',
      itemName: _text(source is Map ? source['name'] : null) ?? 'صنف',
      quantity: _double(json['quantity'], 1).round(),
      price: _double(json['price']),
      image: _text(json['image']),
      options: _options(json),
      notes: _text(json['notes']),
    );
  }
}

class RecentDelivery {
  final String orderNumber;
  final double fee;
  final String createdAt;

  const RecentDelivery(this.orderNumber, this.fee, this.createdAt);
}

class DriverStats {
  final int todayOrders;
  final int completedOrders;
  final double todayEarnings;
  final double totalEarnings;
  final double averageEarnings;

  /// `null` لسائقٍ لم يُقيَّم بعد. الصفر كان يُعرض «0★» كأنه تقييمٌ سيّئ.
  final double? rating;
  final List<RecentDelivery> recent;

  const DriverStats({
    this.todayOrders = 0,
    this.completedOrders = 0,
    this.todayEarnings = 0,
    this.totalEarnings = 0,
    this.averageEarnings = 0,
    this.rating,
    this.recent = const [],
  });

  factory DriverStats.fromJson(Map<String, dynamic> json) {
    final rating = _double(json['rating']);
    final summary = json['summary'] is Map ? json['summary'] as Map : const {};
    return DriverStats(
      todayOrders: _double(json['todayOrders']).round(),
      completedOrders: _double(json['completedOrders']).round(),
      todayEarnings: _double(json['todayEarnings']),
      totalEarnings: _double(json['totalEarnings']),
      averageEarnings: _double(summary['averageEarnings']),
      rating: rating > 0 ? rating : null,
      recent: [
        for (final row in json['recentDeliveries'] is List ? json['recentDeliveries'] as List : const [])
          if (row is Map)
            RecentDelivery('${row['orderNumber'] ?? ''}', _double(row['driverFee'] ?? row['deliveryFee']), '${row['createdAt'] ?? ''}'),
      ],
    );
  }
}
