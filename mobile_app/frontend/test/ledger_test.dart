import 'package:flutter_test/flutter_test.dart';
import 'package:vehnway/services/supabase/ledger_service.dart';

LedgerEntry _e(int id, String at, String type, num amount, {String? to}) =>
    LedgerEntry.fromRow({
      'ledger_id': id,
      'created_at': at,
      'type': type,
      'amount': amount,
      'receiver_id': to ?? 'me',
    }, 'me');

void main() {
  final all = [
    _e(1, '2026-11-01T06:00:00+00:00', 'frozen', 10),
    _e(2, '2026-12-20T06:00:00+00:00', 'frozen', 4.5),
    // Thaws days after the trip: frozen goes down, liquid goes up.
    _e(3, '2026-12-27T06:00:00+00:00', 'frozen', -10),
    _e(4, '2026-12-27T06:00:00+00:00', 'liquid', 10),
    // 20:00 UTC is already the 28th in India.
    _e(5, '2026-12-27T20:00:00+00:00', 'liquid', 2.5),
    _e(6, '2026-12-28T06:00:00+00:00', 'bazaar_purchase', 3, to: 'shop'),
  ];
  final today = DateTime(2026, 12, 28, 21);

  test('the graph for All ends at the balance', () {
    final liquid = LedgerService.trend(all, frozen: false, today: today);
    expect(liquid.from, DateTime.utc(2026, 12, 27));
    expect(liquid.totals, [0, 10, 9.5]);
    expect(liquid.entries, 3);
    final frozen = LedgerService.trend(all, frozen: true, today: today);
    expect(frozen.from, DateTime.utc(2026, 11));
    expect(frozen.totals.first, 0);
    expect(frozen.totals[1], 10);
    expect(frozen.totals.last, 4.5);
    expect(frozen.totals.length, 59);
  });

  test('a shorter timeframe only has the changes in it', () {
    final t = LedgerService.trend(
      all,
      frozen: true,
      today: today,
      from: DateTime(2026, 12, 22),
    );
    expect(t.totals, [0, 0, 0, 0, 0, 0, -10, -10]);
    expect(LedgerService.trend([], frozen: true, today: today).totals, [0, 0]);
  });

  test('thawing is not counted as earning twice, spending not at all', () {
    expect(LedgerService.earnedSince(all, DateTime(2026)), 17);
    expect(LedgerService.earnedSince(all, DateTime(2026, 12, 28)), 2.5);
  });

  test('only new entries are fetched, unless the count is off', () async {
    final server = [
      for (var i = 1; i <= 2300; i++)
        _e(i, '2026-12-01T00:00:00Z', 'frozen', 1),
    ];
    final asked = <int>[];
    Future<List<LedgerEntry>> page(int after) async {
      asked.add(after);
      return server
          .where((e) => e.id > after)
          .take(LedgerService.pageSize)
          .toList();
    }

    Future<int> count() async => server.length;
    final first = await LedgerService.sync(const [], page, count);
    expect(first.length, 2300);
    expect(asked, [0, 1000, 2000]);

    asked.clear();
    server.add(_e(2301, '2026-12-02T00:00:00Z', 'liquid', 1));
    final saved = [for (final e in first) LedgerEntry.unpack(e.pack())];
    final second = await LedgerService.sync(saved, page, count);
    expect(second.length, 2301);
    expect(asked, [2300]);

    server.removeAt(5);
    final third = await LedgerService.sync(second, page, count);
    expect(third.length, 2300);
    expect(third.any((e) => e.id == 6), isFalse);
  });
}
