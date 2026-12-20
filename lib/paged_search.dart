import 'package:flutter/foundation.dart';
import 'core.dart';

typedef FetchSearchPage = Future<SearchPage> Function(String query, int start);

class PagedSearch extends ChangeNotifier {
  PagedSearch(this.fetch);
  final FetchSearchPage fetch;
  final List<Map<String, dynamic>> results = [];
  String? query, error;
  bool loading = false, hasMore = false, _disposed = false;
  int offset = 1, _generation = 0;

  void clear() {
    _generation++;
    query = null;
    results.clear();
    loading = false;
    hasMore = false;
    error = null;
    offset = 1;
    notifyListeners();
  }

  Future<void> search(String term) async {
    final value = term.trim();
    if (value.isEmpty) return;
    _generation++;
    query = value;
    results.clear();
    offset = 1;
    hasMore = true;
    loading = false;
    error = null;
    notifyListeners();
    await loadMore();
  }

  Future<void> loadMore() async {
    if (loading || !hasMore || query == null || _disposed) return;
    final generation = _generation, term = query!, start = offset;
    loading = true;
    error = null;
    notifyListeners();
    try {
      final page = await fetch(term, start);
      if (_disposed || generation != _generation) return;
      final seen = results.map((e) => '${e['id']}').toSet();
      results.addAll(page.tracks.where((e) => seen.add('${e['id']}')));
      offset = start + 20;
      hasMore = page.hasMore;
    } catch (e) {
      if (!_disposed && generation == _generation) error = '$e';
    } finally {
      if (!_disposed && generation == _generation) {
        loading = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    super.dispose();
  }
}
