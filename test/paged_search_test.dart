import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:volnaya/core.dart';
import 'package:volnaya/paged_search.dart';

void main() {
  test('clearing search ignores an in-flight result', () async {
    final pending = Completer<SearchPage>();
    final search = PagedSearch((_, _) => pending.future);
    final request = search.search('unfinished');
    search.clear();
    pending.complete(
      SearchPage([
        {'id': 'old'},
      ], false),
    );
    await request;
    expect(search.query, isNull);
    expect(search.results, isEmpty);
    expect(search.loading, false);
    search.dispose();
  });
  test(
    'pages append distinct tracks, retry the failed page and stop at the end',
    () async {
      final requests = <int>[];
      var fail = true;
      final search = PagedSearch((query, start) async {
        requests.add(start);
        if (start == 21 && fail) {
          fail = false;
          throw Exception('network');
        }
        if (start == 1) {
          return SearchPage([
            {'id': 'a'},
            {'id': 'b'},
          ], true);
        }
        return SearchPage([
          {'id': 'b'},
          {'id': 'c'},
        ], false);
      });
      await search.search(' jazz ');
      await search.loadMore();
      expect(search.error, contains('network'));
      expect(search.results.map((e) => e['id']), ['a', 'b']);
      await search.loadMore();
      await search.loadMore();
      expect(requests, [1, 21, 21]);
      expect(search.results.map((e) => e['id']), ['a', 'b', 'c']);
      expect(search.hasMore, false);
      search.dispose();
    },
  );
  test(
    'late response from earlier query cannot replace a newer search',
    () async {
      final first = Completer<SearchPage>();
      final search = PagedSearch(
        (query, _) => query == 'old'
            ? first.future
            : Future.value(
                SearchPage([
                  {'id': 'new'},
                ], false),
              ),
      );
      final old = search.search('old');
      await search.search('new');
      first.complete(
        SearchPage([
          {'id': 'old'},
        ], false),
      );
      await old;
      expect(search.query, 'new');
      expect(search.results.single['id'], 'new');
      expect(search.loading, false);
      search.dispose();
    },
  );
}
