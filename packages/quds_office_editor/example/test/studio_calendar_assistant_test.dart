import 'package:flutter_test/flutter_test.dart';
import 'package:quds_office_studio/studio_calendar_assistant.dart';

void main() {
  test(
    'calendar tools use a fixed saved account and confirm stable batches',
    () async {
      final calls = <List<String>>[];
      final tools = studioCalendarAssistantTools(
        account: 'local-account-id',
        localRoot: null,
        now: DateTime.utc(2026, 12, 16),
        isCurrent: () => true,
        reviewBatch: (preview) async {
          expect(calls, hasLength(1));
          expect(preview, {'wouldAdd': 1});
          return true;
        },
        invoke: (args, _) async {
          calls.add(args);
          return (code: 0, result: {'wouldAdd': 1}, error: '');
        },
      );
      expect(tools.contains('calendar_import'), isFalse);
      final unsafe = await tools.call('calendar_list', {'account': 'override'});
      expect(unsafe['isError'], isTrue);
      expect(calls, isEmpty);
      final result = await tools.call('calendar_holidays', {
        'calendar': 'Work',
        'set': 'school',
      });
      expect(result['isError'], isFalse);
      expect(calls, [
        [
          'calendar',
          'holidays',
          '--account=local-account-id',
          '--calendar=Work',
          '--set=school',
          '--dry-run',
        ],
        [
          'calendar',
          'holidays',
          '--account=local-account-id',
          '--calendar=Work',
          '--set=school',
          '--dry-run',
        ],
        [
          'calendar',
          'holidays',
          '--account=local-account-id',
          '--calendar=Work',
          '--set=school',
        ],
      ]);
    },
  );

  test(
    'calendar batch refuses to write when the dry run has changed',
    () async {
      var calls = 0;
      final tools = studioCalendarAssistantTools(
        account: 'saved',
        localRoot: null,
        now: DateTime.utc(2026, 12, 16),
        isCurrent: () => true,
        reviewBatch: (_) async => true,
        invoke: (args, _) async {
          expect(args, isNot(contains('--yes')));
          return (
            code: 0,
            result: {'wouldDelete': ++calls, 'revision': 'generation-$calls'},
            error: '',
          );
        },
      );
      final result = await tools.call('calendar_delete', {'tag': 'Test'});
      expect(calls, 2);
      expect(result, containsPair('isError', true));
    },
  );
}
