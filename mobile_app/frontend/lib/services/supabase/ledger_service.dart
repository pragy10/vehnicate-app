import 'package:firebase_auth/firebase_auth.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide User;
import 'package:vehnway/services/cache_service.dart';
import 'package:vehnway/utils/app_logger.dart';
import 'package:vehnway/utils/ist_date_time.dart';

import 'supabase_core_service.dart';

/// One change to the user's Ellars.
class LedgerEntry {
  const LedgerEntry({
    required this.id,
    required this.at,
    required this.frozen,
    required this.amount,
    required this.received,
  });
  final int id;
  final DateTime at;

  /// Frozen Ellars; otherwise liquid.
  final bool frozen;

  /// Signed: below zero when it lowered the balance.
  final double amount;

  /// False for Ellars the user spent.
  final bool received;

  factory LedgerEntry.fromRow(Map<String, dynamic> row, String uid) {
    final received = row['receiver_id'] == uid;
    final amount = (row['amount'] as num?)?.toDouble() ?? 0;
    return LedgerEntry(
      id: (row['ledger_id'] as num).toInt(),
      at: parseUtc(row['created_at']),
      // Everything else ("liquid", Bazaar purchases) is paid in liquid ones.
      frozen: row['type'] == 'frozen',
      amount: received ? amount : -amount,
      received: received,
    );
  }

  List<Object> pack() => [
    id,
    at.millisecondsSinceEpoch,
    frozen,
    amount,
    received,
  ];

  factory LedgerEntry.unpack(List<dynamic> p) => LedgerEntry(
    id: p[0] as int,
    at: DateTime.fromMillisecondsSinceEpoch(p[1] as int, isUtc: true),
    frozen: p[2] as bool,
    amount: (p[3] as num).toDouble(),
    received: p[4] as bool,
  );
}

/// The user's Ellar history from the `ledger` table, with a copy on the phone
/// so only new entries are downloaded. `sessions` can't tell this: Ellars of a
/// trip often thaw, or are taken back, days after it.
class LedgerService {
  static final LedgerService _instance = LedgerService._internal();
  factory LedgerService() => _instance;
  LedgerService._internal();

  static const pageSize = 1000; // the most the server returns at once

  final _core = SupabaseCoreService();

  static String? get _uid => FirebaseAuth.instance.currentUser?.uid;

  // In the user box, which is emptied on logout.
  static String _key(String uid) => 'ledger:$uid';

  /// What the phone has, oldest first.
  List<LedgerEntry> cached() {
    try {
      final uid = _uid;
      if (uid == null) return const [];
      final data = Hive.box(CacheService.boxUserData).get(_key(uid)) as List?;
      return [for (final p in data ?? const []) LedgerEntry.unpack(p as List)];
    } catch (e, s) {
      AppLogger.warning('Saved ledger not readable', e, s);
      return const [];
    }
  }

  /// All entries, oldest first. [full] downloads everything again. Throws if
  /// the server can't be reached.
  Future<List<LedgerEntry>> load({bool full = false}) async {
    final uid = _uid;
    if (uid == null) return const [];
    final client = await _core.getAuthenticatedClient();
    final mine = 'receiver_id.eq.$uid,sender_id.eq.$uid';
    final entries = await sync(
      full ? const [] : cached(),
      (afterId) async => [
        for (final row in await client
            .from('ledger')
            .select('ledger_id,created_at,type,amount,receiver_id')
            .or(mine)
            .gt('ledger_id', afterId)
            .order('ledger_id', ascending: true)
            .limit(pageSize))
          LedgerEntry.fromRow(row, uid),
      ],
      () => client.from('ledger').count(CountOption.exact).or(mine),
    );
    try {
      await Hive.box(
        CacheService.boxUserData,
      ).put(_key(uid), [for (final e in entries) e.pack()]);
    } catch (e, s) {
      AppLogger.warning('Ledger not saved on the phone', e, s);
    }
    return entries;
  }

  /// Adds what is new to [saved]. If the number of entries then doesn't match
  /// the server's, some were removed or arrived late: starts over.
  static Future<List<LedgerEntry>> sync(
    List<LedgerEntry> saved,
    Future<List<LedgerEntry>> Function(int afterId) page,
    Future<int> Function() count,
  ) async {
    final all = [...saved];
    while (true) {
      final rows = await page(all.isEmpty ? 0 : all.last.id);
      all.addAll(rows);
      if (rows.length < pageSize) break;
    }
    if (saved.isEmpty || all.length == await count()) return all;
    return sync(const [], page, count);
  }

  /// How one kind of Ellar added up from [from] (a day in IST; null means the
  /// first entry) to [today], one point a day, starting at 0.
  static ({DateTime from, List<double> totals, int entries}) trend(
    List<LedgerEntry> all, {
    required bool frozen,
    required DateTime today,
    DateTime? from,
  }) {
    // Dates as UTC midnights, so every day is exactly 24 hours.
    DateTime day(DateTime d) => DateTime.utc(d.year, d.month, d.day);
    final end = day(today);
    final some = [
      for (final e in all)
        if (e.frozen == frozen) (day: day(e.at.toIst()), amount: e.amount),
    ];
    var start = from == null ? end : day(from);
    if (from == null) {
      for (final e in some) {
        if (e.day.isBefore(start)) start = e.day;
      }
    }
    final days = end.difference(start).inDays + 1;
    final perDay = List<double>.filled(days, 0);
    var entries = 0;
    for (final e in some) {
      final i = e.day.difference(start).inDays;
      if (i < 0) continue;
      perDay[i >= days ? days - 1 : i] += e.amount;
      entries++;
    }
    var sum = 0.0;
    return (
      from: start,
      totals: [0, for (final d in perDay) sum += d],
      entries: entries,
    );
  }

  /// Ellars of both kinds earned since [from] (IST). Thawing moves Ellars from
  /// frozen to liquid, and cancels out here.
  static double earnedSince(List<LedgerEntry> all, DateTime from) =>
      all.fold(0, (sum, e) {
        if (!e.received || e.at.toIst().isBefore(from)) return sum;
        return sum + e.amount;
      });
}
