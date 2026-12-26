import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:sham_delivery/core/api_client.dart';

import 'fake_server.dart';

/// شبكةٌ ضعيفة بمقابس حقيقية: التطبيق ← وسيطٌ يبطّئ ويقطع ← الخادم.
///
/// [FakeServer] وحده يردّ خطأً فورياً حين «تنقطع الشبكة»، والواقع أسوأ:
/// الاتصال يبقى مفتوحاً ولا يصل شيء. هنا تُقاس المدد كما ينتظرها السائق.
class WeakNetwork {
  final FakeServer server;
  final HttpServer _http;
  final ServerSocket _proxy;
  final Set<Socket> _sockets = {};
  final Random _random;

  /// زمن كل اتجاه
  Duration latency;

  /// بايت في الثانية لكل اتجاه، و`null` بلا حدّ
  int? bandwidth;

  /// احتمال أن ينقطع الاتصال في منتصفه
  double dropRate = 0;

  /// لا يصل شيء ولا يُغلق شيء: برجٌ مزدحم أو انقطاع المزوّد والواي فاي يعمل
  bool stalled = false;

  WeakNetwork._(this.server, this._http, this._proxy, this.latency, this.bandwidth, int seed) : _random = Random(seed);

  static Future<WeakNetwork> start(FakeServer server,
      {Duration latency = Duration.zero, int? bandwidth, int seed = 1}) async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final net = WeakNetwork._(server, http, proxy, latency, bandwidth, seed);
    http.listen(net._serve);
    proxy.listen(net._relay);
    return net;
  }

  ApiClient client(String driver) => ApiClient(baseUrl: 'http://127.0.0.1:${_proxy.port}/api')..token = driver;

  Future<void> _serve(HttpRequest request) async {
    try {
      final body = await request.fold<List<int>>([], (all, part) => all..addAll(part));
      final json = request.headers.contentType?.mimeType == 'application/json' && body.isNotEmpty;
      final reply = await server.fetch(
          RequestOptions(
            path: request.uri.path,
            baseUrl: 'http://fake',
            method: request.method,
            queryParameters: {
              for (final e in request.uri.queryParameters.entries) e.key: int.tryParse(e.value) ?? e.value,
            },
            headers: {'Authorization': request.headers.value('authorization')},
            data: json ? jsonDecode(utf8.decode(body)) : null,
          ),
          null,
          null);
      request.response
        ..statusCode = reply.statusCode
        ..headers.contentType = ContentType.json;
      await request.response.addStream(reply.stream);
      await request.response.close();
    } catch (_) {
      // انقطع العميل
    }
  }

  Future<void> _relay(Socket client) async {
    _sockets.add(client);
    final Socket upstream;
    try {
      upstream = await Socket.connect(InternetAddress.loopbackIPv4, _http.port);
    } catch (_) {
      return client.destroy();
    }
    _sockets.add(upstream);
    // نصيب هذا الاتصال من الانقطاع يُقرَّر مرّةً واحدة، ويقع في أي اتجاه
    final doomed = _random.nextDouble() < dropRate ? _random.nextInt(2) : -1;
    void kill() {
      client.destroy();
      upstream.destroy();
      _sockets
        ..remove(client)
        ..remove(upstream);
    }

    _pipe(client, upstream, doomed == 0, kill);
    _pipe(upstream, client, doomed == 1, kill);
  }

  void _pipe(Socket from, Socket to, bool doomed, void Function() kill) {
    late final StreamSubscription<List<int>> sub;
    var chain = Future<void>.value();
    unawaited(to.done.catchError((_) {}));
    sub = from.listen((data) {
      chain = chain.then((_) async {
        await Future<void>.delayed(latency);
        if (doomed) return kill();
        for (var i = 0; i < data.length; i += 1024) {
          while (stalled) {
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
          final part = data.sublist(i, min(i + 1024, data.length));
          if (bandwidth != null) await Future<void>.delayed(Duration(microseconds: part.length * 1000000 ~/ bandwidth!));
          try {
            to.add(part);
          } catch (_) {
            return kill();
          }
        }
      });
      // ضغطٌ خلفي: المرسل يشعر ببطء الشبكة، لا بمخزنٍ يبتلع كل شيء
      if (bandwidth != null) sub.pause(chain);
    }, onDone: () => chain.whenComplete(kill), onError: (_) => kill(), cancelOnError: true);
  }

  Future<void> close() async {
    stalled = false;
    for (final s in _sockets.toList()) {
      s.destroy();
    }
    await _proxy.close();
    await _http.close(force: true);
  }
}
