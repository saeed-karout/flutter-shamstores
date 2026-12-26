import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// مخزن الجلسة.
///
/// الرمز كان نصاً صريحاً في SharedPreferences: يقرؤه من يصل إلى نسخةٍ
/// احتياطية من الهاتف، وهو دخولٌ كامل إلى حساب السائق. صار في Keystore
/// أندرويد وKeychain آيفون.
class SessionStore {
  static const _tokenKey = 'driver_token';
  static const _userKey = 'driver_user';

  final FlutterSecureStorage _secure;

  const SessionStore([this._secure = const FlutterSecureStorage()]);

  Future<({String? token, String? user})> read() async {
    final prefs = await SharedPreferences.getInstance();

    // نسخةٌ سابقة تركت الرمز مكشوفاً: يُنقل ثم يُمحى، فلا يُطلب من السائق
    // الدخول من جديد بسبب تحديث
    String? token;
    try {
      final legacy = prefs.getString(_tokenKey);
      if (legacy != null) {
        await _secure.write(key: _tokenKey, value: legacy);
        await prefs.remove(_tokenKey);
      }
      token = await _secure.read(key: _tokenKey);
    } catch (e) {
      // مفاتيح Keystore تفسد بعد استعادة نسخة احتياطية على جهازٍ آخر
      debugPrint('secure read failed: ${e.runtimeType}');
      await _secure.deleteAll();
    }
    return (token: token, user: prefs.getString(_userKey));
  }

  Future<void> save({required String token, required String user}) async {
    await _secure.write(key: _tokenKey, value: token);
    await saveUser(user);
  }

  Future<void> saveUser(String user) async =>
      (await SharedPreferences.getInstance()).setString(_userKey, user);

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_userKey);
    await prefs.remove(_tokenKey);
    await _secure.delete(key: _tokenKey);
  }
}
