import 'dart:async';

import 'package:dio/dio.dart';

import '../utils/constants.dart';

enum FailureKind { network, unauthorized, conflict, notFound, rateLimited, rejected, server }

/// خطأ نداءٍ واحد بصيغةٍ يفهمها السائق وتقرّر عليها الشيفرة.
///
/// التفريق بين «لم يصل الردّ» و«رفض الخادم» جوهري: الأول قد يكون نجح فعلاً
/// ويُعاد، والثاني جوابٌ نهائي لا تنفع معه إعادة.
class ApiFailure implements Exception {
  final FailureKind kind;
  final String message;
  final int? status;

  const ApiFailure(this.kind, this.message, {this.status});

  /// لا نعرف ما جرى على الخادم: الطلب قد يكون نُفّذ والردّ وحده ضاع
  bool get isAmbiguous => kind == FailureKind.network || kind == FailureKind.server;

  factory ApiFailure.from(Object error, {String fallback = 'حدث خطأ غير متوقع. حاول مرة أخرى'}) {
    if (error is ApiFailure) return error;
    if (error is! DioException) return ApiFailure(FailureKind.server, fallback);

    final response = error.response;
    if (response == null) {
      return ApiFailure(
          FailureKind.network,
          switch (error.type) {
            DioExceptionType.connectionTimeout ||
            DioExceptionType.sendTimeout ||
            DioExceptionType.receiveTimeout =>
              'الشبكة ضعيفة ولم يصل الردّ',
            _ => 'لا يوجد اتصال بالإنترنت',
          });
    }

    final body = response.data;
    final text = body is Map && body['error'] is String ? body['error'] as String : null;
    final status = response.statusCode ?? 0;
    final kind = switch (status) {
      401 => FailureKind.unauthorized,
      404 => FailureKind.notFound,
      409 => FailureKind.conflict,
      429 => FailureKind.rateLimited,
      >= 500 => FailureKind.server,
      _ => FailureKind.rejected,
    };
    return ApiFailure(kind, text ?? fallback, status: status);
  }

  @override
  String toString() => 'ApiFailure($kind, $status)';
}

/// عميل HTTP واحد للتطبيق كلّه: عنوانٌ واحد، ورمزٌ واحد، ومكانٌ واحد يُكتشف
/// فيه انتهاء الجلسة.
class ApiClient {
  final Dio dio;
  String? token;

  /// يُستدعى مرّةً واحدة لكل جلسة حين يرفض الخادم الرمز
  void Function()? onUnauthorized;

  ApiClient({Dio? dio, String? baseUrl, Duration retryDelay = const Duration(milliseconds: 500)})
      : dio = dio ??
            Dio(BaseOptions(
              baseUrl: baseUrl ?? AppConfig.baseUrl,
              connectTimeout: AppConfig.connectTimeout,
              receiveTimeout: AppConfig.receiveTimeout,
              sendTimeout: AppConfig.receiveTimeout,
            )) {
    this.dio.interceptors.add(InterceptorsWrapper(
          onRequest: (options, handler) {
            final current = token;
            if (current != null) options.headers['Authorization'] = 'Bearer $current';
            // يُحفظ مع الطلب: ردٌّ متأخّر من جلسةٍ سابقة لا يُنهي الحالية
            options.extra['token'] = current;
            handler.next(options);
          },
          onError: (error, handler) async {
            final request = error.requestOptions;
            if (error.response?.statusCode == 401 && token != null && request.extra['token'] == token) {
              token = null;
              onUnauthorized?.call();
              return handler.next(error);
            }

            // القراءة وحدها تُعاد تلقائياً. الكتابة تُعاد من مكانها، حيث
            // يُعرف هل تكرارها آمن.
            final attempt = (request.extra['attempt'] as int?) ?? 0;
            // من انتظر المهلة كاملةً لا ينتظرها مرّتين أخريين: كانت القائمة
            // تعلق دقيقةً ونصفاً على شبكةٍ متوقّفة
            final timedOut = const {
              DioExceptionType.connectionTimeout,
              DioExceptionType.sendTimeout,
              DioExceptionType.receiveTimeout,
            }.contains(error.type);
            final transient =
                !timedOut && (error.response == null || (error.response!.statusCode ?? 0) >= 502);
            if (request.method == 'GET' && transient && attempt < 2 && error.type != DioExceptionType.cancel) {
              await Future<void>.delayed(retryDelay * (attempt + 1));
              request.extra['attempt'] = attempt + 1;
              try {
                return handler.resolve(await this.dio.fetch<dynamic>(request));
              } on DioException catch (e) {
                return handler.next(e);
              }
            }
            handler.next(error);
          },
        ));
  }

  bool get isAuthenticated => token != null;

  Future<Map<String, dynamic>> get(String path,
          {Map<String, dynamic>? query, Duration? timeout, CancelToken? cancel}) =>
      _send(() => dio.get<dynamic>(path,
          queryParameters: query, options: Options(receiveTimeout: timeout), cancelToken: cancel));

  Future<Map<String, dynamic>> post(String path, {Object? data, Duration? timeout, Duration? sendTimeout}) =>
      _send(() => dio.post<dynamic>(path,
          data: data, options: Options(receiveTimeout: timeout, sendTimeout: sendTimeout)));

  Future<Map<String, dynamic>> patch(String path, {Object? data}) =>
      _send(() => dio.patch<dynamic>(path, data: data));

  Future<Map<String, dynamic>> _send(Future<Response<dynamic>> Function() run) async {
    try {
      final body = (await run()).data;
      if (body is List) return {'success': true, 'data': body};
      if (body is! Map) throw const ApiFailure(FailureKind.server, 'ردّ غير مفهوم من الخادم');
      final map = Map<String, dynamic>.from(body);
      if (map['success'] == false) {
        throw ApiFailure(FailureKind.rejected, map['error'] as String? ?? 'رفض الخادم الطلب');
      }
      return map;
    } catch (e) {
      throw ApiFailure.from(e);
    }
  }
}
