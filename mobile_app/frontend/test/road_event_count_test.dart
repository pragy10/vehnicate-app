import 'package:flutter_test/flutter_test.dart';
import 'package:vehnway/services/supabase/insights_service.dart';

void main() {
  test(
    'road events are counted per trip across pages and id batches',
    () async {
      final ids = [for (var i = 0; i < 230; i++) 'trip$i'];
      // One trip needs three pages, one has none.
      final events = [
        for (final id in ids)
          for (
            var n = 0;
            n <
                (id == 'trip7'
                    ? 2100
                    : id == 'trip8'
                    ? 0
                    : 3);
            n++
          )
            {'session_id': id},
      ];
      final counts = await InsightsService.countBySession(ids, (
        some,
        from,
        to,
      ) async {
        expect(some.length, lessThanOrEqualTo(100));
        final rows = events.where((e) => some.contains(e['session_id']));
        return rows.skip(from).take(to - from + 1).toList();
      });
      expect(counts['trip7'], 2100);
      expect(counts['trip8'], isNull);
      expect(counts['trip229'], 3);
      expect(counts.values.fold<int>(0, (a, b) => a + b), events.length);
    },
  );
}
