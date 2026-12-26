import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;

import '../utils/constants.dart';

/// اتصال الزمن الحقيقي. الخادم يُلحق السائق بغرفته من الرمز.
class SocketService extends ChangeNotifier {
  io.Socket? _socket;
  bool _connected = false;
  Timer? _settle;
  final _orders = StreamController<void>.broadcast();
  final _notifications = StreamController<void>.broadcast();

  bool get isConnected => _connected;

  /// تغيّرٌ في طلب، أو عودة الاتصال بعد انقطاعٍ قد يكون فات فيه شيء
  Stream<void> get orderChanges => _orders.stream;
  Stream<void> get notifications => _notifications.stream;

  void connect(String token) {
    disconnect();
    final socket = io.io(
      AppConfig.socketUrl,
      io.OptionBuilder()
          // المكتبة على الهاتف لا تعرف غيره. وحين تقطعه الشبكة يحلّ محلّه
          // إشعار Firebase والمراجعة الدورية — راجع DriverSession
          .setTransports(['websocket'])
          .setAuth({'token': token})
          .enableForceNew()
          .enableReconnection()
          .setReconnectionDelay(2000)
          .setReconnectionDelayMax(15000)
          .build(),
    );
    _socket = socket;

    socket.onConnect((_) {
      _setConnected(true);
      _orders.add(null);
      // الخادم يُدخل السائق غرفته بعد قراءةٍ من قاعدته: ما يُبثّ في تلك
      // اللحظة لا يصل، فتُراجع القائمة مرّةً بعدها
      _settle?.cancel();
      _settle = Timer(const Duration(seconds: 3), () => _orders.add(null));
    });
    socket.onDisconnect((_) => _setConnected(false));
    socket.onConnectError((_) => _setConnected(false));

    // الخادم يبثّ مع كل طلب حدثين؛ التحديث يجمعهما في نداءٍ واحد
    socket.on('order:updated', (_) => _orders.add(null));
    socket.on('notification:new', (data) {
      _notifications.add(null);
      if (data is Map && data['type'] == 'order') _orders.add(null);
    });
  }

  void _setConnected(bool value) {
    if (_connected == value) return;
    _connected = value;
    notifyListeners();
  }

  void disconnect() {
    final socket = _socket;
    _socket = null;
    _settle?.cancel();
    socket?.dispose();
    _setConnected(false);
  }

  @override
  void dispose() {
    _settle?.cancel();
    _socket?.dispose();
    _socket = null;
    _orders.close();
    _notifications.close();
    super.dispose();
  }
}
