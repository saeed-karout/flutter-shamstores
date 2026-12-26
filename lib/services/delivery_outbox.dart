import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api_client.dart';

/// تسليمٌ وقع عند الباب ولم يُثبَّت على الخادم بعد.
class PendingDelivery {
  final String orderId;
  final String orderNumber;

  /// `null` لطلبٍ مدفوع مسبقاً — لا تحصيل فيه
  final String? paymentMethod;
  final double amount;
  final String? proofPath;
  final bool proofDone;
  final bool proofFailed;
  final bool collected;

  /// سبب رفض الخادم النهائي. يبقى ظاهراً للسائق: مالٌ قبضه لا يُمحى بصمت.
  final String? rejection;

  const PendingDelivery({
    required this.orderId,
    required this.orderNumber,
    this.paymentMethod,
    this.amount = 0,
    this.proofPath,
    this.proofDone = false,
    this.proofFailed = false,
    this.collected = false,
    this.rejection,
  });

  PendingDelivery copyWith({
    String? proofPath,
    bool? proofDone,
    bool? proofFailed,
    bool? collected,
    String? rejection,
    bool clearRejection = false,
  }) =>
      PendingDelivery(
        orderId: orderId,
        orderNumber: orderNumber,
        paymentMethod: paymentMethod,
        amount: amount,
        proofPath: proofPath ?? this.proofPath,
        proofDone: proofDone ?? this.proofDone,
        proofFailed: proofFailed ?? this.proofFailed,
        collected: collected ?? this.collected,
        rejection: clearRejection ? null : rejection ?? this.rejection,
      );

  Map<String, dynamic> toJson() => {
        'orderId': orderId,
        'orderNumber': orderNumber,
        'paymentMethod': paymentMethod,
        'amount': amount,
        'proofPath': proofPath,
        'proofDone': proofDone,
        'proofFailed': proofFailed,
        'collected': collected,
        'rejection': rejection,
      };

  factory PendingDelivery.fromJson(Map<String, dynamic> json) => PendingDelivery(
        orderId: json['orderId'] as String,
        orderNumber: json['orderNumber'] as String? ?? '',
        paymentMethod: json['paymentMethod'] as String?,
        amount: (json['amount'] as num?)?.toDouble() ?? 0,
        proofPath: json['proofPath'] as String?,
        proofDone: json['proofDone'] == true,
        proofFailed: json['proofFailed'] == true,
        collected: json['collected'] == true,
        rejection: json['rejection'] as String?,
      );
}

enum DeliveryResult { delivered, queued, rejected }

class DeliveryOutcome {
  final DeliveryResult result;
  final String? message;

  /// سُلّم الطلب لكن صورة الإثبات لم تُحفظ
  final bool proofFailed;

  const DeliveryOutcome(this.result, {this.message, this.proofFailed = false});
}

/// صندوق صادر للتسليمات.
///
/// التسليم حدثٌ وقع في الواقع: الزبون أخذ طلبه ودفع. وانقطاع الشبكة عند
/// الباب لا يجوز أن يُبقي السائق واقفاً يعيد الضغط، ولا أن يضيّع ما قبضه.
/// فيُكتب على الجهاز أولاً، ثم يُرسل، ويُعاد عند عودة الاتصال.
///
/// الإعادة آمنة: التحصيل عند الخادم سطرٌ واحد لكل طلب، والإكمال المكرّر
/// يردّ نجاحاً بلا أثر.
class DeliveryOutbox extends ChangeNotifier {
  final ApiClient api;

  DeliveryOutbox(this.api);

  String? _userId;
  final Map<String, PendingDelivery> _entries = {};
  final Map<String, Future<DeliveryOutcome>> _sending = {};
  Future<void>? _flushing;

  List<PendingDelivery> get entries => List.unmodifiable(_entries.values);
  bool get isEmpty => _entries.isEmpty;

  /// ينتظر الإرسال ولم يُرفض — طلبه لا يُعرض للسائق كأنه ما زال عليه
  bool isPending(String orderId) {
    final entry = _entries[orderId];
    return entry != null && entry.rejection == null;
  }

  String get _key => 'delivery_outbox_$_userId';

  /// لكل سائقٍ صندوقه: هاتفٌ يتناوبه اثنان لا يُرسل تسليم أحدهما باسم الآخر
  Future<void> open(String userId) async {
    _userId = userId;
    _entries.clear();
    final raw = (await SharedPreferences.getInstance()).getString(_key);
    if (raw != null) {
      try {
        for (final row in jsonDecode(raw) as List) {
          final entry = PendingDelivery.fromJson(Map<String, dynamic>.from(row as Map));
          _entries[entry.orderId] = entry;
        }
      } catch (e) {
        debugPrint('outbox unreadable: ${e.runtimeType}');
      }
    }
    notifyListeners();
  }

  void close() {
    _userId = null;
    _entries.clear();
    notifyListeners();
  }

  /// يحفظ التسليم ثم يرسله. ضغطتان على الزرّ تعودان بالنتيجة نفسها.
  Future<DeliveryOutcome> submit(PendingDelivery entry) {
    final running = _sending[entry.orderId];
    if (running != null) return running;
    return _track(entry.orderId, () async {
      final proof = entry.proofPath == null ? null : await _keepProof(entry.orderId, entry.proofPath!);
      await _put(entry.copyWith(proofPath: proof, clearRejection: true));
      final outcome = await _send(entry.orderId);
      // الرفض والسائق أمام الشاشة يُقال له الآن، ويبقى الطلب في قائمته
      if (outcome.result == DeliveryResult.rejected) await remove(entry.orderId);
      return outcome;
    });
  }

  Future<void> flush() => _flushing ??= _flush().whenComplete(() => _flushing = null);

  Future<void> _flush() async {
    for (final id in _entries.keys.toList()) {
      if (_sending.containsKey(id) || _entries[id]?.rejection != null) continue;
      final outcome = await _track(id, () => _send(id));
      // الشبكة ما زالت مقطوعة: لا فائدة من تجربة البقية
      if (outcome.result == DeliveryResult.queued) return;
    }
  }

  Future<DeliveryOutcome> retry(String orderId) async {
    final entry = _entries[orderId];
    if (entry == null) return const DeliveryOutcome(DeliveryResult.delivered);
    final running = _sending[orderId];
    if (running != null) return running;
    await _put(entry.copyWith(clearRejection: true));
    return _track(orderId, () => _send(orderId));
  }

  Future<void> remove(String orderId) async {
    final entry = _entries.remove(orderId);
    await _save();
    notifyListeners();
    final path = entry?.proofPath;
    if (path != null && !kIsWeb) {
      try {
        await File(path).delete();
      } catch (_) {
        // ملفٌ حذفه النظام قبلنا
      }
    }
  }

  Future<DeliveryOutcome> _track(String id, Future<DeliveryOutcome> Function() run) {
    // قوسان لا سهم: `remove` يعيد الـFuture نفسه فينتظر نفسه إلى الأبد
    final future = run().whenComplete(() {
      _sending.remove(id);
    });
    _sending[id] = future;
    return future;
  }

  Future<DeliveryOutcome> _send(String id) async {
    final userId = _userId;
    try {
      var entry = _entries[id]!;

      if (entry.proofPath != null && !entry.proofDone) {
        var failed = false;
        try {
          await _uploadProof(entry);
        } on ApiFailure catch (e) {
          if (_shouldWait(e, waitOnServerError: false)) rethrow;
          failed = true; // صورةٌ رفضها الخادم لا توقف تسليماً وقع
        }
        entry = entry.copyWith(proofDone: true, proofFailed: failed);
        await _put(entry);
      }

      if (entry.paymentMethod != null && !entry.collected) {
        try {
          await api.post('/delivery/orders/$id/confirm-payment', data: {
            'paymentMethod': entry.paymentMethod,
            'amountCollected': entry.amount,
          });
        } on ApiFailure catch (e) {
          // 404: خرج الطلب من «في الطريق» — ربما اكتمل في محاولةٍ ضاع ردّها.
          // الإكمال أدناه يفصل.
          if (e.kind != FailureKind.notFound) rethrow;
        }
        entry = entry.copyWith(collected: true);
        await _put(entry);
      }

      await api.post('/delivery/orders/$id/complete');
      if (_userId == userId) await remove(id);
      return DeliveryOutcome(DeliveryResult.delivered, proofFailed: entry.proofFailed);
    } on ApiFailure catch (e) {
      if (_shouldWait(e)) return DeliveryOutcome(DeliveryResult.queued, message: e.message);
      final entry = _entries[id];
      if (entry != null) await _put(entry.copyWith(rejection: e.message));
      return DeliveryOutcome(DeliveryResult.rejected, message: e.message);
    }
  }

  bool _shouldWait(ApiFailure e, {bool waitOnServerError = true}) => switch (e.kind) {
        FailureKind.network || FailureKind.unauthorized || FailureKind.rateLimited => true,
        FailureKind.server => waitOnServerError,
        _ => false,
      };

  /// الصورة تُرفع إلى مخزن الصور ثم يُربط رابطها بالطلب.
  ///
  /// كان التطبيق يرسلها ملفاً إلى `/proof` مباشرةً، والمسار لا يقرأ إلا
  /// رابطاً: فيردّ الخادم نجاحاً والصورة ضائعة.
  Future<void> _uploadProof(PendingDelivery entry) async {
    final Uint8List bytes;
    try {
      bytes = await XFile(entry.proofPath!).readAsBytes();
    } catch (_) {
      throw const ApiFailure(FailureKind.rejected, 'صورة الإثبات لم تعد على الجهاز');
    }
    final uploaded = await api.post(
      '/upload',
      data: FormData.fromMap({
        'type': 'misc',
        'image': MultipartFile.fromBytes(bytes,
            filename: 'proof.jpg', contentType: DioMediaType('image', 'jpeg')),
      }),
    );
    final url = (uploaded['data'] as Map?)?['imageUrl'];
    if (url is! String) throw const ApiFailure(FailureKind.rejected, 'لم يُعِد الخادم رابط الصورة');
    await api.post('/delivery/orders/${entry.orderId}/proof', data: {'proofType': 'photo', 'imageUrl': url});
  }

  /// الكاميرا تكتب في مجلدٍ مؤقت يفرغه النظام متى شاء
  Future<String> _keepProof(String orderId, String path) async {
    if (kIsWeb) return path;
    try {
      final dir = await getApplicationSupportDirectory();
      final target = '${dir.path}/proof_$orderId.jpg';
      if (path != target) await File(path).copy(target);
      return target;
    } catch (_) {
      return path;
    }
  }

  Future<void> _put(PendingDelivery entry) async {
    if (_userId == null) return;
    _entries[entry.orderId] = entry;
    await _save();
    notifyListeners();
  }

  Future<void> _save() async {
    if (_userId == null) return;
    await (await SharedPreferences.getInstance())
        .setString(_key, jsonEncode(_entries.values.map((e) => e.toJson()).toList()));
  }
}
