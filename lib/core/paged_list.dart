import 'package:flutter/foundation.dart';

import 'api_client.dart';

class PageResult<T> {
  final List<T> items;

  /// مفتاح الصفحة التالية — رقمٌ أو مؤشّر — و`null` عند النهاية
  final Object? next;
  final int? total;

  const PageResult(this.items, {this.next, this.total});
}

/// قائمةٌ تُحمَّل صفحةً صفحة.
///
/// تتكفّل بما يخطئ فيه التمرير اللانهائي عادةً: نداءان للصفحة نفسها، وعنصرٌ
/// يتكرّر لأن طلباً جديداً أزاح الصفحات، وردٌّ قديم يصل بعد التحديث فيخلط
/// قائمتين.
class PagedList<T> extends ChangeNotifier {
  final Future<PageResult<T>> Function(Object? page) fetch;
  final String Function(T item) idOf;

  PagedList({required this.fetch, required this.idOf});

  List<T> _items = const [];
  final Set<String> _ids = {};
  Object? _next;
  int? _total;
  bool _loaded = false;
  bool _loading = false;
  bool _loadingMore = false;
  String? _error;
  int _epoch = 0;
  bool _disposed = false;

  List<T> get items => _items;
  int? get total => _total;
  bool get loaded => _loaded;
  bool get loading => _loading;
  bool get loadingMore => _loadingMore;
  bool get hasMore => _loaded && _next != null;
  String? get error => _error;

  Future<void> refresh() async {
    final epoch = ++_epoch;
    _loading = true;
    _loadingMore = false;
    _error = null;
    _notify();
    try {
      final page = await fetch(null);
      if (epoch != _epoch) return;
      _ids.clear();
      _items = List.unmodifiable(page.items.where((e) => _ids.add(idOf(e))));
      _next = page.next;
      _total = page.total;
      _loaded = true;
    } catch (e) {
      if (epoch != _epoch) return;
      _error = ApiFailure.from(e).message;
    }
    _loading = false;
    _notify();
  }

  Future<void> loadMore() async {
    if (_loading || _loadingMore || !hasMore) return;
    final epoch = _epoch;
    _loadingMore = true;
    _error = null;
    _notify();
    try {
      final page = await fetch(_next);
      if (epoch != _epoch) return;
      _items = List.unmodifiable([..._items, ...page.items.where((e) => _ids.add(idOf(e)))]);
      _next = page.next;
      _total = page.total ?? _total;
    } catch (e) {
      if (epoch != _epoch) return;
      _error = ApiFailure.from(e).message;
    }
    _loadingMore = false;
    _notify();
  }

  void replaceWhere(bool Function(T) test, T Function(T) update) {
    _items = List.unmodifiable(_items.map((e) => test(e) ? update(e) : e));
    _notify();
  }

  T? find(String id) {
    for (final item in _items) {
      if (idOf(item) == id) return item;
    }
    return null;
  }

  void clear() {
    _epoch++;
    _items = const [];
    _ids.clear();
    _next = null;
    _total = null;
    _loaded = _loading = _loadingMore = false;
    _error = null;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    super.dispose();
  }
}
