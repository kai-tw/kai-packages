import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:test_toolkit/test_toolkit.dart';

import 'support/fixture_process.dart';

void main() {
  late Directory directory;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('slot_pool_');
    addTearDown(() => directory.deleteSync(recursive: true));
  });

  SlotHolder makeHolder(String label) => SlotHolder(
    pid: pid,
    label: label,
    workingDirectory: '/work',
    command: 'flutter test',
    startedAt: DateTime.now(),
  );

  test('hands out slots until none is left', () {
    final SlotPool pool = SlotPool(directory, 2);

    final HeldSlots? first = pool.tryAcquire(1, makeHolder('a'));
    final HeldSlots? second = pool.tryAcquire(1, makeHolder('b'));

    expect(first?.numbers, <int>[0]);
    expect(second?.numbers, <int>[1]);
    expect(pool.tryAcquire(1, makeHolder('c')), isNull);
  });

  test('takes all the slots it asks for, or none', () {
    final SlotPool pool = SlotPool(directory, 2);
    final HeldSlots? one = pool.tryAcquire(1, makeHolder('a'));

    expect(pool.tryAcquire(2, makeHolder('b')), isNull);

    one?.release();
    expect(pool.tryAcquire(2, makeHolder('b'))?.numbers, <int>[0, 1]);
  });

  test('writes the holder next to the slot, and removes it on release', () {
    final SlotPool pool = SlotPool(directory, 1);
    final File holderFile = File(p.join(directory.path, 'slot-0.holder'));

    final HeldSlots? held = pool.tryAcquire(1, makeHolder('app'));
    expect(SlotHolder.decode(holderFile.readAsStringSync()).label, 'app');
    expect(pool.survey().single.holder?.label, 'app');

    held?.release();
    expect(holderFile.existsSync(), isFalse);
    expect(pool.survey().single.holder, isNull);
  });

  test('a second release does nothing', () {
    final SlotPool pool = SlotPool(directory, 1);
    final HeldSlots? held = pool.tryAcquire(1, makeHolder('a'));
    held?.release();
    final HeldSlots? next = pool.tryAcquire(1, makeHolder('b'));

    held?.release();

    expect(next, isNotNull);
    expect(pool.survey().single.holder?.label, 'b');
  });

  test('rejects a count or a request it can never meet', () {
    expect(() => SlotPool(directory, 0), throwsArgumentError);
    expect(
      () => SlotPool(directory, 2).tryAcquire(3, makeHolder('a')),
      throwsArgumentError,
    );
  });

  test('sees a slot another process holds, and who holds it', () async {
    final FixtureProcess other = await FixtureProcess.start(
      'hold_slot',
      <String>[
        directory.path,
        '2',
        'other-run',
      ],
      slots: directory.path,
    );
    await other.writeLine('slot 0');
    final SlotPool pool = SlotPool(directory, 2);

    expect(pool.survey().first.holder?.label, 'other-run');
    expect(pool.tryAcquire(2, makeHolder('a')), isNull);
    expect(pool.tryAcquire(1, makeHolder('a'))?.numbers, <int>[1]);
  });

  test('gets a slot back when its holder is killed outright', () async {
    final FixtureProcess other = await FixtureProcess.start(
      'hold_slot',
      <String>[
        directory.path,
        '1',
        'other-run',
      ],
      slots: directory.path,
    );
    await other.writeLine('slot 0');
    final SlotPool pool = SlotPool(directory, 1);
    expect(pool.tryAcquire(1, makeHolder('a')), isNull);

    other.process.kill(ProcessSignal.sigkill);
    await other.process.exitCode;

    expect(pool.tryAcquire(1, makeHolder('a')), isNotNull);
  });
}
