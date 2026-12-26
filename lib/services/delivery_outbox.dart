import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api_client.dart';
import '../utils/constants.dart';

/// تسليمٌ وقع عند الباب ولم يُثبَّت على الخادم بعد.
class PendingDelivery {
  final String orderId;
  final String orderNumber;

  /// `null` لطلبٍ مدفوع مسبقاً — لا تحصيل فيه
  final String? paymentMethod;
  final double amount;
  final String? proofPath;

  /// رابط الصورة بعد رفعها: انقطاعٌ بعد الرفع لا يعيد رفعها من باقة السائق
  final String? proofUrl;
  final bool collected;

  /// التسليم ثابتٌ على الخادم، وبقيت الصورة وحدها
  final bool completed;

  /// سبب رفض الخادم النهائي. يبقى ظاهراً للسائق: مالٌ قبضه لا يُمحى بصمت.
  final String? rejection;

  const PendingDelivery({
    required this.orderId,
    required this.orderNumber,
    this.paymentMethod,
    this.amount = 0,
    this.proofPath,
    this.proofUrl,
    this.collected = false,
    this.completed = false,
    this.rejection,
  });

  PendingDelivery copyWith({
    String? proofPath,
    String? proofUrl,
    bool? collected,
    bool? completed,
    String? rejection,
    bool clearRejection = false,
  }) =>
      PendingDelivery(
        orderId: orderId,
        orderNumber: orderNumber,
        paymentMethod: paymentMethod,
        amount: amount,
        proofPath: proofPath ?? this.proofPath,
        proofUrl: proofUrl ?? this.proofUrl,
        collected: collected ?? this.collected,
        completed: completed ?? this.completed,
        rejection: clearRejection ? null : rejection ?? this.rejection,
      );

  Map<String, dynamic> toJson() => {
        'orderId': orderId,
        'orderNumber': orderNumber,
        'paymentMethod': paymentMethod,
        'amount': amount,
        'proofPath': proofPath,
        'proofUrl': proofUrl,
        'collected': collected,
        'completed': completed,
        'rejection': rejection,
      };

  factory PendingDelivery.fromJson(Map<String, dynamic> json) => PendingDelivery(
        orderId: json['orderId'] as String,
        orderNumber: json['orderNumber'] as String? ?? '',
        paymentMethod: json['paymentMethod'] as String?,
        amount: (json['amount'] as num?)?.toDouble() ?? 0,
        proofPath: json['proofPath'] as String?,
        proofUrl: json['proofUrl'] as String?,
        collected: json['collected'] == true,
        completed: json['completed'] == true,
        rejection: json['rejection'] as String?,
      );
}

enum DeliveryResult { delivered, queued, rejected }

class DeliveryOutcome {
  final DeliveryResult result;
  final String? message;

  const DeliveryOutcome(this.result, {this.message});
}

/// صندوق صادر للتسليمات.
///
/// التسليم حدثٌ وقع في الواقع: الزبون أخذ طلبه ودفع. وانقطاع الشبكة عند
/// الباب لا يجوز أن يُبقي السائق واقفاً يعيد الضغط، ولا أن يضيّع ما قبضه.
/// فيُكتب على الجهاز أولاً، ثم يُرسل، ويُعاد عند عودة الاتصال.
///
/// الإعادة آمنة: التحصيل عند الخادم سطرٌ واحد لكل طلب، والإكمال المكرّر
/// يردّ نجاحاً بلا أثر.
///
/// **المال والتسليم أولاً، والصورة بعدهما:** نداءان من مئتي بايت يعبران شبكةً
/// لا تعبرها صورة. كانت الصورة تُرفع أولاً، فتنتهي مهلتها كل مرّة ولا يصل
/// التسليم أبداً.
class DeliveryOutbox extends ChangeNotifier {
  final ApiClient api;

  /// كم يقف السائق أمام الشاشة قبل أن يُقال له «محفوظ» ويكمل طريقه
  final Duration patience;

  DeliveryOutbox(this.api, {this.patience = const Duration(seconds: 8)});

  /// ثبت التسليم على الخادم، الآن أو بعد ساعة
  void Function(String orderId)? onDelivered;

  String? _userId;
  final Map<String, PendingDelivery> _entries = {};
  final Map<String, Future<DeliveryOutcome>> _sending = {};
  Future<void>? _flushing;
  Future<void>? _uploading;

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
    var watching = true;
    final sent = _track(entry.orderId, () async {
      final proof = entry.proofPath == null ? null : await _keepProof(entry.orderId, entry.proofPath!);
      await _put(entry.copyWith(proofPath: proof, clearRejection: true));
      final outcome = await _send(entry.orderId);
      // الرفض والسائق أمام الشاشة يُقال له الآن، ويبقى الطلب في قائمته. ومن
      // غادرها يجده في بطاقةٍ على الرئيسية
      if (outcome.result == DeliveryResult.rejected && watching) await remove(entry.orderId);
      return outcome;
    });
    // الإرسال يكمل في الخلفية: لا يقف السائق عند الباب ينتظر شبكةً متوقّفة
    return sent.timeout(patience, onTimeout: () {
      watching = false;
      return const DeliveryOutcome(DeliveryResult.queued);
    });
  }

  Future<void> flush() => _flushing ??= _flush().whenComplete(() => _flushing = null);

  Future<void> _flush() async {
    for (final id in _entries.keys.toList()) {
      final entry = _entries[id];
      if (entry == null || entry.completed || entry.rejection != null || _sending.containsKey(id)) continue;
      final outcome = await _track(id, () => _send(id));
      // الشبكة ما زالت مقطوعة: لا فائدة من تجربة البقية
      if (outcome.result == DeliveryResult.queued) return;
    }
    // لا تُنتظر: صورةٌ تُرفع في دقيقتين لا تؤخّر تسليماً آخر ولا قائمة الطلبات
    unawaited(uploadProofs());
  }

  Future<void> uploadProofs() => _uploading ??= _uploadProofs().whenComplete(() => _uploading = null);

  Future<void> _uploadProofs() async {
    final userId = _userId;
    for (final id in _entries.keys.toList()) {
      final entry = _entries[id];
      if (entry == null || !entry.completed || entry.rejection != null) continue;
      try {
        await _uploadProof(entry);
        if (_userId != userId) return;
        await remove(id);
      } on ApiFailure catch (e) {
        if (_userId != userId) return;
        if (_shouldWait(e)) return;
        await _put(_entries[id]?.copyWith(rejection: e.message) ?? entry);
      }
    }
  }

  Future<DeliveryOutcome> retry(String orderId) async {
    final entry = _entries[orderId];
    if (entry == null) return const DeliveryOutcome(DeliveryResult.delivered);
    final running = _sending[orderId];
    if (running != null) return running;
    await _put(entry.copyWith(clearRejection: true));
    if (entry.completed) {
      await uploadProofs();
      return const DeliveryOutcome(DeliveryResult.delivered);
    }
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
      if (_userId == userId) {
        if (entry.proofPath == null) {
          await remove(id);
        } else {
          await _put(entry.copyWith(completed: true));
          unawaited(uploadProofs());
        }
        onDelivered?.call(id);
      }
      return const DeliveryOutcome(DeliveryResult.delivered);
    } on ApiFailure catch (e) {
      if (_shouldWait(e)) return DeliveryOutcome(DeliveryResult.queued, message: e.message);
      final entry = _entries[id];
      if (entry != null) await _put(entry.copyWith(rejection: e.message));
      return DeliveryOutcome(DeliveryResult.rejected, message: e.message);
    }
  }

  bool _shouldWait(ApiFailure e) => switch (e.kind) {
        FailureKind.network || FailureKind.unauthorized || FailureKind.rateLimited || FailureKind.server => true,
        _ => false,
      };

  /// الصورة تُرفع إلى مخزن الصور ثم يُربط رابطها بالطلب.
  ///
  /// كان التطبيق يرسلها ملفاً إلى `/proof` مباشرةً، والمسار لا يقرأ إلا
  /// رابطاً: فيردّ الخادم نجاحاً والصورة ضائعة.
  Future<void> _uploadProof(PendingDelivery entry) async {
    var url = entry.proofUrl;
    if (url == null) {
      final Uint8List bytes;
      try {
        bytes = await XFile(entry.proofPath!).readAsBytes();
      } catch (_) {
        throw const ApiFailure(FailureKind.rejected, 'صورة الإثبات لم تعد على الجهاز');
      }
      final uploaded = await api.post(
        '/upload',
        sendTimeout: AppConfig.uploadTimeout,
        // الصورة تدخل مخزن الهاتف فوراً وتخرج ببطء: انتظار الردّ يشمل إرسالها
        timeout: AppConfig.uploadTimeout,
        data: FormData.fromMap({
          'type': 'misc',
          'image': MultipartFile.fromBytes(bytes,
              filename: 'proof.jpg', contentType: DioMediaType('image', 'jpeg')),
        }),
      );
      final link = (uploaded['data'] as Map?)?['imageUrl'];
      if (link is! String) throw const ApiFailure(FailureKind.rejected, 'لم يُعِد الخادم رابط الصورة');
      url = link;
      if (_entries.containsKey(entry.orderId)) await _put(_entries[entry.orderId]!.copyWith(proofUrl: url));
    }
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
