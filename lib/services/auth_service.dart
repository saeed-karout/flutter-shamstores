import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/api_client.dart';
import '../core/session_store.dart';

class AuthUser {
  final String id;
  final String name;
  final String email;
  final String phone;
  final String role;

  const AuthUser({
    required this.id,
    required this.name,
    required this.email,
    required this.phone,
    required this.role,
  });

  factory AuthUser.fromJson(Map<String, dynamic> json) => AuthUser(
        id: json['id'].toString(),
        name: json['name'] as String? ?? '',
        email: json['email'] as String? ?? '',
        phone: json['phone'] as String? ?? '',
        role: json['role'] as String? ?? '',
      );
}

class AuthService extends ChangeNotifier {
  final ApiClient api;
  final SessionStore store;

  AuthService(this.api, [this.store = const SessionStore()]) {
    api.onUnauthorized = _expire;
  }

  AuthUser? _user;
  bool _busy = false;
  String? _error;

  /// الجلسة انتهت من جهة الخادم لا بطلب السائق — تُقال له في شاشة الدخول
  bool sessionExpired = false;

  AuthUser? get user => _user;
  bool get isLoading => _busy;
  String? get error => _error;
  bool get isAuthenticated => api.isAuthenticated && _user != null;

  /// يستعيد الجلسة المحفوظة. ينتهي بسرعة: التحقّق من الخادم يجري بعده في
  /// الخلفية، فلا ينتظر سائقٌ بشبكةٍ ضعيفة ليرى طلبه الحالي.
  Future<void> restore() async {
    try {
      final saved = await store.read();
      if (saved.token == null || saved.user == null) return;
      _user = AuthUser.fromJson(jsonDecode(saved.user!) as Map<String, dynamic>);
      api.token = saved.token;
      notifyListeners();
    } catch (e) {
      debugPrint('restore failed: ${e.runtimeType}');
      await store.clear();
    }
  }

  /// 401 هنا ينهي الجلسة عبر [ApiClient.onUnauthorized]؛ وانقطاع الشبكة
  /// يُبقيها
  Future<void> verify() async {
    try {
      final res = await api.get('/auth/me');
      final data = Map<String, dynamic>.from((res['data'] ?? res['user']) as Map);
      final fresh = AuthUser.fromJson(data);
      if (fresh.role != 'delivery_driver') return _expire();
      _user = fresh;
      await store.saveUser(jsonEncode(data));
      notifyListeners();
    } catch (e) {
      debugPrint('verify skipped: ${e.runtimeType}');
    }
  }

  Future<bool> login(String email, String password) async {
    if (_busy) return false;
    _busy = true;
    _error = null;
    sessionExpired = false;
    notifyListeners();
    try {
      final res = await api.post('/auth/login', data: {'email': email.trim(), 'password': password});
      final data = res['data'] is Map ? res['data'] as Map : res;
      final token = data['token'] ?? res['token'];
      final raw = data['user'] ?? res['user'];
      if (token is! String || raw is! Map) {
        _error = 'ردّ غير متوقّع من الخادم. حاول بعد قليل';
        return false;
      }
      final json = Map<String, dynamic>.from(raw);
      final user = AuthUser.fromJson(json);
      if (user.role != 'delivery_driver') {
        _error = 'هذا الحساب ليس حساب مندوب توصيل';
        return false;
      }
      await store.save(token: token, user: jsonEncode(json));
      api.token = token;
      _user = user;
      return true;
    } catch (e) {
      _error = ApiFailure.from(e, fallback: 'تعذّر تسجيل الدخول').message;
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> logout() async {
    try {
      if (api.isAuthenticated) await api.post('/auth/logout').timeout(const Duration(seconds: 4));
    } catch (_) {
      // الخروج محلّي أولاً: انقطاع الشبكة لا يحبس السائق في حسابه
    }
    await _clear();
  }

  void _expire() {
    if (_user == null) return;
    sessionExpired = true;
    _clear();
  }

  Future<void> _clear() async {
    api.token = null;
    _user = null;
    notifyListeners();
    await store.clear();
  }
}
