import 'dart:io';

import 'package:dart_mutants/src/mutation_operator.dart';
import 'package:dart_mutants/src/operators/statement_deletion.dart';
import 'package:dart_mutants/src/operators/ternary_swap.dart';
import 'package:dart_mutants/src/runner/compile_check.dart';
import 'package:dart_mutants/src/runner/file_mutation_report.dart';
import 'package:dart_mutants/src/runner/mutant_progress.dart';
import 'package:dart_mutants/src/runner/mutant_result.dart';
import 'package:dart_mutants/src/runner/mutant_timing.dart';
import 'package:dart_mutants/src/runner/mutant_verdict.dart';
import 'package:dart_mutants/src/runner/mutation_run_report.dart';
import 'package:dart_mutants/src/runner/mutation_test_runner.dart';
import 'package:dart_mutants/src/runner/process_command.dart';
import 'package:dart_mutants/src/runner/run_budget.dart';
import 'package:dart_mutants/src/runner/run_plan.dart';
import 'package:dart_mutants/src/runner/run_stats.dart';
import 'package:dart_mutants/src/runner/temp_space.dart';
import 'package:dart_mutants/src/version.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/fixture_pubspec.dart';

/// A real temp Dart package — `pubspec.yaml`, `dart pub get`, real `lib/`
/// and `test/` files — because the property under test (a mutant that
/// fails to compile must never read as "detected") only actually exists at
/// the boundary between three real things: the analyzer, a `dart test`
/// subprocess, and this package's own file-mutation logic. A mock of any one
/// of them would test that the mock behaves as scripted, not that the real
/// pipeline gets the classification right.
Future<Directory> _createFixturePackage() async {
  final Directory dir = Directory.systemTemp.createTempSync(
    'mutation_test_runner_test_',
  );
  File(
    p.join(dir.path, 'pubspec.yaml'),
  ).writeAsStringSync('''
name: fixture
environment:
  sdk: ^3.8.0
dev_dependencies:
  test: ^1.25.0
$dartMutantsDevDependency''');
  Directory(p.join(dir.path, 'lib')).createSync();
  Directory(p.join(dir.path, 'test')).createSync();

  // detected.dart: a ternary fully covered both ways — swapping it must
  // make at least one assertion fail.
  File(p.join(dir.path, 'lib', 'detected.dart')).writeAsStringSync(
    "String classify(bool isPositive) => isPositive ? 'positive' : 'negative';\n",
  );
  File(p.join(dir.path, 'test', 'detected_test.dart')).writeAsStringSync('''
import 'package:fixture/detected.dart';
import 'package:test/test.dart';

void main() {
  test('positive', () => expect(classify(true), 'positive'));
  test('negative', () => expect(classify(false), 'negative'));
}
''');

  // undetected.dart: a ternary no test ever calls at all — trivially, no
  // mutant on it can ever be caught.
  File(p.join(dir.path, 'lib', 'undetected.dart')).writeAsStringSync(
    "String classify(bool isPositive) => isPositive ? 'positive' : 'negative';\n",
  );
  File(p.join(dir.path, 'test', 'undetected_test.dart')).writeAsStringSync('''
void main() {}
''');

  // detected_and_undetected.dart: ONE file where detected AND undetected
  // are BOTH nonzero. Every other fixture in this suite has one side or the
  // other at zero, which means `total = detected + undetected` computes the
  // exact same number as `detected - undetected` everywhere else in this
  // file. Measured: that gap let `total`'s own `+` mutate to `-` and come
  // back completely unnoticed the first time this file's own operators were
  // run against it for real, because nothing here could tell addition from
  // subtraction. `covered`'s ternary is exercised both ways (its mutant is
  // detected); `uncovered`'s is never called at all (its mutant is not).
  File(
    p.join(dir.path, 'lib', 'detected_and_undetected.dart'),
  ).writeAsStringSync('''
String covered(bool isPositive) => isPositive ? 'positive' : 'negative';
String uncovered(bool isPositive) => isPositive ? 'positive' : 'negative';
''');
  File(
    p.join(dir.path, 'test', 'detected_and_undetected_test.dart'),
  ).writeAsStringSync('''
import 'package:fixture/detected_and_undetected.dart';
import 'package:test/test.dart';

void main() {
  test('covered', () {
    expect(covered(true), 'positive');
    expect(covered(false), 'negative');
  });
}
''');

  // invalid.dart: a `??` whose "left alone" mutant is a guaranteed compile
  // error (String? returned from an explicitly non-nullable String), and
  // whose "fallback alone" mutant compiles fine and is caught by the test.
  //
  // Deliberately an EXPRESSION body, not a block. Every fixture here is
  // built to isolate exactly one operator's mutants so the counts below
  // stay sharp assertions rather than running totals, and a block body
  // hands `statement_deletion` a mutant per statement — which is correct
  // behaviour on its part, just not what this file is measuring.
  File(p.join(dir.path, 'lib', 'invalid.dart')).writeAsStringSync(
    "String withDefault(String? a) => a ?? 'the default';\n",
  );
  File(p.join(dir.path, 'test', 'invalid_test.dart')).writeAsStringSync('''
import 'package:fixture/invalid.dart';
import 'package:test/test.dart';

void main() {
  test('uses the provided value when present', () {
    expect(withDefault('given'), 'given');
  });
}
''');

  // invalid_arithmetic.dart: a SECOND, independently verified operator that
  // can also produce an invalid mutant — `invalid.dart` above only proves
  // null_coalescing_deletion can. `+` on String is concatenation; swapping it
  // to `-` (arithmetic_operator_replacement's whole job) has no operator to
  // fall back to at all. Checked against the real analyzer via a standalone
  // probe before being written here, not assumed from the operator's own doc
  // comment.
  File(p.join(dir.path, 'lib', 'invalid_arithmetic.dart')).writeAsStringSync(
    "String greet(String name) => 'Hello, ' + name;\n",
  );
  File(
    p.join(dir.path, 'test', 'invalid_arithmetic_test.dart'),
  ).writeAsStringSync('''
import 'package:fixture/invalid_arithmetic.dart';
import 'package:test/test.dart';

void main() {
  test('greets', () => expect(greet('world'), 'Hello, world'));
}
''');

  // invalid_statement_deletion.dart: a THIRD operator that can produce an
  // invalid mutant — deleting the only statement of a value-returning
  // function's block body leaves nothing to return. A block body, not an
  // expression body: statement_deletion only proposes mutants inside a
  // Block, which is also why this needs its own file rather than folding
  // into one already using an expression body.
  File(
    p.join(dir.path, 'lib', 'invalid_statement_deletion.dart'),
  ).writeAsStringSync('''
String shout(String s) {
  return s.toUpperCase();
}
''');
  File(
    p.join(dir.path, 'test', 'invalid_statement_deletion_test.dart'),
  ).writeAsStringSync('''
import 'package:fixture/invalid_statement_deletion.dart';
import 'package:test/test.dart';

void main() {
  test('shouts', () => expect(shout('hi'), 'HI'));
}
''');

  // invalid_mixed.dart: THREE different operators each contribute an
  // invalid mutant to the SAME file — the shape of the real report that
  // motivated invalidMutants existing at all, where a bare `invalid: 27`
  // left a caller unable to tell whether they shared one cause or several.
  // `label`'s declaration is read by the `return` below it, so: `??`'s
  // left-alone mutant is a type error (a nullable value where the local's
  // declared type is not), deleting either statement is a type error (an
  // undefined read, or a missing return), and `+` on the resulting String
  // has no `-` to fall back to. `??`'s fallback-alone mutant is the file's
  // one legitimately scored candidate, and the test below exists to catch
  // it, not just to pad the fixture.
  File(p.join(dir.path, 'lib', 'invalid_mixed.dart')).writeAsStringSync('''
String greet(String? name) {
  final String label = name ?? 'stranger';
  return 'Hello, ' + label;
}
''');
  File(
    p.join(dir.path, 'test', 'invalid_mixed_test.dart'),
  ).writeAsStringSync('''
import 'package:fixture/invalid_mixed.dart';
import 'package:test/test.dart';

void main() {
  test('greets the given name', () => expect(greet('Kai'), 'Hello, Kai'));
}
''');

  // no_mutants.dart: nothing any operator here touches at all — a file
  // that is fully covered but produces zero candidates.
  File(
    p.join(dir.path, 'lib', 'no_mutants.dart'),
  ).writeAsStringSync('String shout(String s) => s.toUpperCase();\n');
  File(p.join(dir.path, 'test', 'no_mutants_test.dart')).writeAsStringSync('''
import 'package:fixture/no_mutants.dart';
import 'package:test/test.dart';

void main() {
  test('shouts', () => expect(shout('hi'), 'HI'));
}
''');

  // hangs.dart: the original always takes the safe path (a real assertion
  // covers exactly that), but swapping the ternary's branches routes into a
  // genuine, synchronous, non-yielding infinite loop — the shape no
  // event-loop-based test timeout can preempt.
  //
  // The non-terminating loop lives in its own file, which is NEVER passed
  // to the runner and so is never mutated. It has to: an infinite loop needs
  // a block body, a block body gets one `statement_deletion` mutant per
  // statement, and `while (true)` gets a `condition_negation` one — all
  // landing on this file and burying the single timing-out mutant this test
  // is about. Keeping the hang out of the mutated file leaves `hangs.dart`
  // with exactly one candidate: the ternary swap that routes into it.
  File(p.join(dir.path, 'lib', 'hangs.dart')).writeAsStringSync(
    "import 'hang_helper.dart';\n\n"
    "String process(bool takeSafePath) => takeSafePath ? 'ok' : hang();\n",
  );
  File(p.join(dir.path, 'lib', 'hang_helper.dart')).writeAsStringSync('''
String hang() {
  // ignore: literal_only_boolean_expressions
  while (true) {}
}
''');
  File(p.join(dir.path, 'test', 'hangs_test.dart')).writeAsStringSync('''
import 'package:fixture/hangs.dart';
import 'package:test/test.dart';

void main() {
  test('takes the safe path', () => expect(process(true), 'ok'));
}
''');

  // custom_operators.dart: a ternary AND a relational comparison in the same
  // expression, never exercised by its test at all — so defaultOperators()
  // would report undetected mutants from BOTH TernarySwap and
  // RelationalOperatorReplacement, while a caller-supplied list holding only
  // TernarySwap must report just the one.
  File(p.join(dir.path, 'lib', 'custom_operators.dart')).writeAsStringSync(
    "String classify(int a, int b) => a < b ? 'less' : 'not-less';\n",
  );
  File(
    p.join(dir.path, 'test', 'custom_operators_test.dart'),
  ).writeAsStringSync('void main() {}\n');

  final ProcessResult pubGet = await Process.run('dart', <String>[
    'pub',
    'get',
  ], workingDirectory: dir.path);
  if (pubGet.exitCode != 0) {
    throw StateError(
      'dart pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}',
    );
  }
  return dir;
}

/// Uses the DEFAULT check on purpose. This fixture is where "a mutant that
/// fails to compile must never read as detected" is actually proven end to
/// end, so it has to be proven against the check a caller gets when they pass
/// nothing. The runner does not own the check it is handed, so the test closes
/// it.
MutationTestRunner _buildRunner(Directory dir) {
  final InProcessAnalyzerCheck check = InProcessAnalyzerCheck(<String>[
    dir.path,
  ]);
  addTearDown(check.close);
  return _buildRunnerWithCheck(dir, check);
}

MutationTestRunner _buildRunnerWithCheck(
  Directory dir,
  CompileCheck check,
) => MutationTestRunner(
  testCommand: ProcessCommand('dart', <String>[
    'test',
  ], workingDirectory: dir.path),
  compileCheck: check,
  // Short, but not as short as it wants to be. Every mutant in this fixture
  // except hangs.dart's finishes near-instantly, and that one is designed
  // never to finish at all, so the timeout only has to outlast a `dart test`
  // cold start.
  //
  // It was 5s, and that made this file FLAKY: run alone it passed, run inside
  // the full suite it failed with "the test command did not finish against
  // unmodified code within the timeout" — the BASELINE run, not a mutant. The
  // baseline is the cold one (nothing is warm yet) and it competes with every
  // other test file the runner is executing in parallel, so 5s of headroom is
  // a bet on machine load rather than a property of the fixture.
  //
  // Doubling costs ~5s on the one mutant that genuinely hangs. A suite that
  // measures whether OTHER suites are trustworthy cannot be the flaky one.
  mutantTimeout: const Duration(seconds: 10),
  // Off: a flat 10s, not four cold full-fixture baselines, on that one
  // hanging mutant. The factor has its own tests below.
  baselineFactor: 0,
);

FileMutationReport _reportFor(MutationRunReport report, String name) =>
    report.files.singleWhere(
      (FileMutationReport f) => p.basename(f.filePath) == name,
    );

void main() {
  group('a full run against a real package', () {
    late Directory dir;
    late MutationRunReport report;

    tearDownAll(() => dir.deleteSync(recursive: true));

    setUpAll(() async {
      dir = await _createFixturePackage();
      report = await _buildRunner(dir).run(<String>[
        p.join(dir.path, 'lib', 'detected.dart'),
        p.join(dir.path, 'lib', 'undetected.dart'),
        p.join(dir.path, 'lib', 'detected_and_undetected.dart'),
        p.join(dir.path, 'lib', 'invalid.dart'),
        p.join(dir.path, 'lib', 'invalid_arithmetic.dart'),
        p.join(dir.path, 'lib', 'invalid_statement_deletion.dart'),
        p.join(dir.path, 'lib', 'invalid_mixed.dart'),
        p.join(dir.path, 'lib', 'no_mutants.dart'),
        p.join(dir.path, 'lib', 'hangs.dart'),
      ]);
    });

    test('[partition] does not abort — the baseline suite was green', () {
      expect(report.isAborted, isFalse);
    });

    test(
      '[partition] a fully-covered ternary swap is detected',
      () {
        final FileMutationReport f = _reportFor(report, 'detected.dart');
        expect(f.detected, 1);
        expect(f.undetected, 0);
        expect(f.invalid, 0);
      },
    );

    test(
      '[partition] a never-called ternary swap is undetected, not invalid '
      '— it compiles fine, nothing just happens to run it',
      () {
        final FileMutationReport f = _reportFor(report, 'undetected.dart');
        expect(f.detected, 0);
        expect(f.undetected, 1);
        expect(f.invalid, 0);
      },
    );

    test(
      '[boundary] total is detected PLUS undetected, not detected MINUS '
      'undetected — every other fixture in this suite has one side or the '
      'other at zero, so only a file with BOTH nonzero can tell `+` apart '
      'from `-`. Measured: this file is what caught `total`\'s own `+` '
      'mutating to `-` and coming back unnoticed the first time.',
      () {
        final FileMutationReport f = _reportFor(
          report,
          'detected_and_undetected.dart',
        );

        expect(f.detected, 1);
        expect(f.undetected, 1);
        expect(f.total, 2, reason: '1 + 1, not 1 - 1');
        expect(f.detectionRate, 0.5);
      },
    );

    test(
      '[partition] a mutant that fails to compile is invalid, and does '
      'NOT inflate detected — this is the one failure mode the whole check '
      'exists to prevent',
      () {
        final FileMutationReport f = _reportFor(report, 'invalid.dart');
        expect(f.invalid, 1, reason: 'the String?-into-String mutant');
        expect(
          f.detected,
          1,
          reason: 'the other mutant on this file compiles and is caught',
        );
        expect(f.undetected, 0);
      },
    );

    test(
      '[boundary] a file with zero candidate mutants still appears in the '
      'report, at total 0 — "no mutants" and "not scanned" must stay '
      'distinguishable to a caller',
      () {
        final FileMutationReport f = _reportFor(report, 'no_mutants.dart');
        expect(f.total, 0);
        expect(f.detectionRate, isNull);
        expect(f.detected, 0);
        expect(f.undetected, 0);
        expect(f.invalid, 0);
        expect(f.timedOut, 0);
      },
    );

    test(
      '[boundary] a mutant that hangs the test command is timedOut, not '
      'detected — a hang is not the same evidence as an assertion actually '
      'catching the wrong output, even though both make the process exit '
      'non-zero-shaped',
      () {
        final FileMutationReport f = _reportFor(report, 'hangs.dart');
        expect(f.timedOut, 1);
        expect(f.detected, 0);
        expect(f.undetected, 0);
        expect(f.invalid, 0);
        expect(f.total, 0, reason: 'timedOut is excluded from the score');
      },
    );

    test(
      '[boundary] a timed-out mutant is reported with its IDENTITY, not just '
      'counted — a count says something went unmeasured without saying what, '
      'so nobody can go and look at it',
      () {
        final FileMutationReport f = _reportFor(report, 'hangs.dart');

        expect(f.timedOutMutants, hasLength(f.timedOut));
        final MutantResult r = f.timedOutMutants.single;
        expect(r.verdict, MutantVerdict.timeout);
        expect(r.mutant.line, greaterThan(0));
        expect(r.mutant.operatorName, 'ternary_swap');
        expect(
          r.mutant.description,
          isNotEmpty,
          reason:
              'a caller has to be able to map this back to a source line; '
              'measured, a mutant that timed out on EVERY round was therefore '
              'never scored once and stayed invisible behind the count',
        );
      },
    );

    test(
      '[boundary] an invalid mutant is reported with its IDENTITY, not just '
      'counted — a count says the check rejected something without saying '
      'what, so nobody can tell a handful of one-off rejections from one '
      'operator consistently misfiring against this file',
      () {
        final FileMutationReport f = _reportFor(report, 'invalid.dart');

        expect(f.invalidMutants, hasLength(f.invalid));
        final MutantResult r = f.invalidMutants.single;
        expect(r.verdict, MutantVerdict.invalid);
        expect(r.mutant.line, greaterThan(0));
        expect(
          r.mutant.description,
          isNotEmpty,
          reason: 'a caller has to be able to map this back to a source line',
        );
        // Still no identity list for the good outcome — nobody needs to know
        // which mutants a test suite successfully caught, only which ones it
        // didn't or couldn't.
        expect(f.timedOutMutants, isEmpty);
      },
    );

    test(
      '[partition] arithmetic_operator_replacement on a String produces an '
      'invalid mutant too, not just null_coalescing_deletion — `+` is '
      'concatenation, and swapping to `-` has no operator to fall back to '
      'at all',
      () {
        final FileMutationReport f = _reportFor(
          report,
          'invalid_arithmetic.dart',
        );

        expect(f.invalid, 1);
        expect(f.total, 0, reason: "this file's only candidate is invalid");
        final MutantResult r = f.invalidMutants.single;
        expect(r.mutant.operatorName, 'arithmetic_operator_replacement');
        expect(r.mutant.line, 1);
      },
    );

    test(
      '[partition] statement_deletion produces an invalid mutant when the '
      'deleted statement was the only `return` in a value-returning '
      'function',
      () {
        final FileMutationReport f = _reportFor(
          report,
          'invalid_statement_deletion.dart',
        );

        expect(f.invalid, 1);
        expect(f.total, 0, reason: "this file's only candidate is invalid");
        final MutantResult r = f.invalidMutants.single;
        expect(r.mutant.operatorName, 'statement_deletion');
        expect(r.mutant.line, 2);
        expect(r.mutant.description, contains('return'));
      },
    );

    test(
      '[boundary] invalid mutants from THREE DIFFERENT operators in the '
      'same file are all captured, each with its own correct identity — '
      'not merged, dropped, or misattributed to the wrong operator or line',
      () {
        final FileMutationReport f = _reportFor(report, 'invalid_mixed.dart');

        expect(f.invalid, 4);
        expect(f.invalidMutants, hasLength(4));
        expect(
          f.invalidMutants
              .map((MutantResult r) => r.mutant.operatorName)
              .toSet(),
          <String>{
            'null_coalescing_deletion',
            'statement_deletion',
            'arithmetic_operator_replacement',
          },
          reason: 'three different operators each rejected on this one file',
        );
        expect(
          f.invalidMutants
              .map((MutantResult r) => (r.mutant.line, r.mutant.column))
              .toSet(),
          hasLength(4),
          reason:
              'four distinct mutants must map back to four distinct spots, '
              'not collapse to fewer',
        );
        // The file's one legitimately scored mutant survives being buried
        // among four invalid ones — invalid and detected are counted (and
        // listed) independently.
        expect(f.detected, 1);
        expect(f.undetected, 0);
      },
    );

    test(
      '[partition] the package is never written to, a hung mutant\'s file '
      'included — every mutant runs in a copy',
      () {
        expect(
          File(p.join(dir.path, 'lib', 'hangs.dart')).readAsStringSync(),
          contains("takeSafePath ? 'ok' : hang()"),
        );
        expect(
          File(p.join(dir.path, 'dart_mutants_test_entry.dart')).existsSync(),
          isFalse,
        );
        expect(
          File(p.join(dir.path, 'lib', 'detected.dart')).readAsStringSync(),
          "String classify(bool isPositive) => isPositive ? 'positive' : 'negative';\n",
        );
        expect(
          File(p.join(dir.path, 'lib', 'invalid.dart')).readAsStringSync(),
          contains("a ?? 'the default'"),
        );
      },
    );

    test(
      '[partition] every mutant ran as a switched file — no mutant here '
      'needs compiling alone',
      () {
        expect(report.stats!.switched!.switched, greaterThan(0));
        expect(report.stats!.switched!.alone, 0);
      },
    );
  }, timeout: const Timeout(Duration(minutes: 3)));

  group('a mutant that cannot be switched', () {
    test(
      '[partition] is compiled alone and scored the same way, beside the '
      'switched ones',
      () async {
        final Directory dir = await _createFixturePackage();
        addTearDown(() => dir.deleteSync(recursive: true));
        // The ternary sits in a constant context, which cannot read the
        // environment; the comparison beside it can be switched.
        File(p.join(dir.path, 'lib', 'constant.dart')).writeAsStringSync('''
const bool wide = true;

int width(int x) {
  const List<int> pad = <int>[wide ? 2 : 0];
  return x > 0 ? x + pad.first : 0;
}
''');
        File(p.join(dir.path, 'test', 'constant_test.dart')).writeAsStringSync(
          '''
import 'package:fixture/constant.dart';
import 'package:test/test.dart';

void main() {
  test('pads', () => expect(width(1), 3));
  test('zero', () => expect(width(0), 0));
}
''',
        );
        final MutationRunReport report = await _buildRunner(dir).run(<String>[
          p.join(dir.path, 'lib', 'constant.dart'),
        ]);

        expect(report.isAborted, isFalse, reason: report.abortReason);
        expect(report.stats!.switched!.alone, greaterThan(0));
        expect(
          report.stats!.switched!.aloneReasons.keys,
          contains('constant context'),
        );
        expect(report.stats!.switched!.switched, greaterThan(0));
        final FileMutationReport f = _reportFor(report, 'constant.dart');
        // The constant ternary's swap pads by 0: caught. Every other
        // mutant here is caught too, by one test or the other.
        expect(f.undetected, 0);
        expect(f.detected, greaterThan(1));
        expect(
          File(p.join(dir.path, 'lib', 'constant.dart')).readAsStringSync(),
          contains('<int>[wide ? 2 : 0]'),
        );
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });

  group('a switch that changes an inferred type', () {
    test(
      '[decision] breaks a test file\'s compile while its own file compiles: '
      'its mutants are compiled alone and scored, rather than the run '
      'stopping',
      () async {
        final Directory dir = await _createFixturePackage();
        addTearDown(() => dir.deleteSync(recursive: true));
        // Switched, `given ?? 'none'` reads as `String?`, so `label` is
        // inferred nullable — fine here, and an error in the test, which
        // calls `.length` on it.
        File(p.join(dir.path, 'lib', 'inferred.dart')).writeAsStringSync('''
String? given = 'set';
final label = given ?? 'none';
''');
        File(p.join(dir.path, 'test', 'inferred_test.dart')).writeAsStringSync(
          '''
import 'package:fixture/inferred.dart';
import 'package:test/test.dart';

void main() {
  test('label', () => expect(label.length, 3));
}
''',
        );

        final MutationRunReport report = await _buildRunner(dir).run(<String>[
          p.join(dir.path, 'lib', 'inferred.dart'),
        ]);

        expect(report.isAborted, isFalse, reason: report.abortReason);
        expect(
          report.stats!.switched!.aloneReasons.keys,
          contains('breaks a test file switched'),
        );
        final FileMutationReport f = _reportFor(report, 'inferred.dart');
        expect(f.undetected, 0, reason: f.toJson().toString());
        expect(f.detected + f.invalid, greaterThan(0));
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });

  group('the subprocess check, end to end', () {
    test(
      '[partition] classifies every invalid-mutant fixture exactly as the '
      'default in-process check does — the opt-in path still ships, so it '
      'still has to be proven through a real run and not only in isolation',
      () async {
        final Directory dir = await _createFixturePackage();
        addTearDown(() => dir.deleteSync(recursive: true));
        final List<String> files = <String>[
          p.join(dir.path, 'lib', 'invalid.dart'),
          p.join(dir.path, 'lib', 'invalid_arithmetic.dart'),
          p.join(dir.path, 'lib', 'invalid_statement_deletion.dart'),
          p.join(dir.path, 'lib', 'invalid_mixed.dart'),
        ];

        final MutationRunReport viaSubprocess = await _buildRunnerWithCheck(
          dir,
          const AnalyzerProcessCheck(
            ProcessCommand('dart', <String>['analyze']),
          ),
        ).run(files);
        final MutationRunReport viaInProcess = await _buildRunner(
          dir,
        ).run(files);

        expect(viaSubprocess.isAborted, isFalse);
        for (final String file in files) {
          final String name = p.basename(file);
          final FileMutationReport a = _reportFor(viaSubprocess, name);
          final FileMutationReport b = _reportFor(viaInProcess, name);
          expect(
            <int>[a.invalid, a.detected, a.undetected, a.timedOut],
            <int>[b.invalid, b.detected, b.undetected, b.timedOut],
            reason: '$name: [invalid, detected, undetected, timedOut]',
          );
          expect(
            a.invalid,
            greaterThan(0),
            reason: '$name is an invalid fixture',
          );
        }
      },
    );
  });

  group('a check that rejects a file before it is mutated', () {
    // Stub checks, deliberately — unlike the real checks everywhere else in
    // this file. What is under test is the runner's reaction to "the check rejects
    // a target's unmodified code", which is the runner's own policy.
    // Producing that with a real analyzer means a real version skew between an
    // analyzer package and the SDK, which would make these tests pass or fail
    // by which SDK happens to run them. Each stub wraps a real check for every
    // file it does not reject, and records what was on disk each time it was
    // asked — which is what lets these tests see ORDER, not just outcome.

    test(
      '[decision] a file the primary rejects is judged by the fallback, and '
      'ONLY that file — the others keep the primary, every file is scored as '
      'a working check would score it, and the fallback is announced',
      () async {
        final Directory dir = await _createFixturePackage();
        addTearDown(() => dir.deleteSync(recursive: true));
        final String kept = p.join(dir.path, 'lib', 'detected.dart');
        final String rejected = p.join(
          dir.path,
          'lib',
          'detected_and_undetected.dart',
        );
        final _RecordingCheck primary = _RecordingCheck(
          _buildRealCheck(dir),
          rejected: <String>{rejected},
        );
        final _RecordingCheck fallback = _RecordingCheck(_buildRealCheck(dir));
        final List<String> fellBack = <String>[];

        final MutationRunReport report = await MutationTestRunner(
          testCommand: ProcessCommand('dart', <String>[
            'test',
          ], workingDirectory: dir.path),
          compileCheck: primary,
          fallbackCompileCheck: fallback,
          onCompileCheckFallback: fellBack.add,
          mutantTimeout: const Duration(seconds: 10),
        ).run(<String>[kept, rejected]);

        expect(report.isAborted, isFalse);
        // Scored exactly as the full-run fixture above scores them. A single
        // check for the whole run would have sent `kept` through the fallback
        // too, or scored `rejected`'s mutants with a primary that rejects it.
        final FileMutationReport k = _reportFor(report, 'detected.dart');
        final FileMutationReport r = _reportFor(
          report,
          'detected_and_undetected.dart',
        );
        expect(<int>[k.detected, k.undetected, k.invalid], <int>[1, 0, 0]);
        expect(<int>[r.detected, r.undetected, r.invalid], <int>[1, 1, 0]);
        expect(fellBack, <String>[rejected]);
        expect(
          fallback.asked.map(((String, String) a) => a.$1).toSet(),
          <String>{rejected},
          reason: 'the fallback judges the file it was brought in for, only',
        );
        expect(
          primary.asked.where(((String, String) a) => a.$1 == rejected),
          hasLength(1),
          reason:
              'the primary is asked about the rejected file once — the '
              'unmodified check — and never about its mutants',
        );
      },
    );

    test(
      '[state] every target is checked while STILL UNMODIFIED, before any '
      'file is mutated — so a rejection late in the target list aborts '
      'with nothing earlier already mutated and scored',
      () async {
        final Directory dir = await _createFixturePackage();
        addTearDown(() => dir.deleteSync(recursive: true));
        final String first = p.join(dir.path, 'lib', 'detected.dart');
        final String second = p.join(
          dir.path,
          'lib',
          'detected_and_undetected.dart',
        );
        final Map<String, String> original = <String, String>{
          first: File(first).readAsStringSync(),
          second: File(second).readAsStringSync(),
        };
        final _RecordingCheck primary = _RecordingCheck(
          _buildRealCheck(dir),
          rejected: <String>{second},
        );

        final MutationRunReport report = await MutationTestRunner(
          testCommand: ProcessCommand('dart', <String>[
            'test',
          ], workingDirectory: dir.path),
          compileCheck: primary,
          mutantTimeout: const Duration(seconds: 10),
        ).run(<String>[first, second]);

        expect(report.isAborted, isTrue);
        expect(report.abortKind, AbortKind.compileCheckRejectsUnmodified);
        expect(report.abortReason, contains(second));
        // The baseline passed and the budget was set before the compile check.
        expect(report.baselineDuration, isNotNull);
        expect(report.mutantTimeout, isNotNull);
        // The whole point: had the check been done lazily, file by file,
        // `first`'s mutant would have been written and checked before
        // `second` was ever looked at. Every content the check saw would then
        // not all be the originals.
        for (final (String path, String content) in primary.asked) {
          expect(
            content,
            original[path],
            reason: 'the check was shown a mutated $path before the abort',
          );
        }
        expect(File(first).readAsStringSync(), original[first]);
        expect(File(second).readAsStringSync(), original[second]);
      },
    );

    test(
      '[decision] with a fallback that rejects the file too, the run aborts '
      'the same way',
      () async {
        final Directory dir = await _createFixturePackage();
        addTearDown(() => dir.deleteSync(recursive: true));
        final String target = p.join(dir.path, 'lib', 'detected.dart');

        final MutationRunReport report = await MutationTestRunner(
          testCommand: ProcessCommand('dart', <String>[
            'test',
          ], workingDirectory: dir.path),
          compileCheck: _RecordingCheck(
            _buildRealCheck(dir),
            rejected: <String>{target},
          ),
          fallbackCompileCheck: _RecordingCheck(
            _buildRealCheck(dir),
            rejected: <String>{target},
          ),
          mutantTimeout: const Duration(seconds: 10),
        ).run(<String>[target]);

        expect(report.isAborted, isTrue);
        expect(report.abortKind, AbortKind.compileCheckRejectsUnmodified);
      },
    );

    test(
      '[boundary] a target with no mutants is never checked, so a check '
      'that would reject it cannot abort the run over a file with '
      'nothing to judge',
      () async {
        final Directory dir = await _createFixturePackage();
        addTearDown(() => dir.deleteSync(recursive: true));
        final String empty = p.join(dir.path, 'lib', 'no_mutants.dart');
        final _RecordingCheck primary = _RecordingCheck(
          _buildRealCheck(dir),
          rejected: <String>{empty},
        );

        final MutationRunReport report = await MutationTestRunner(
          testCommand: ProcessCommand('dart', <String>[
            'test',
          ], workingDirectory: dir.path),
          compileCheck: primary,
          mutantTimeout: const Duration(seconds: 10),
        ).run(<String>[empty]);

        expect(report.isAborted, isFalse);
        expect(_reportFor(report, 'no_mutants.dart').total, 0);
        expect(primary.asked, isEmpty);
      },
    );

    test(
      '[partition] a primary that accepts every file is used, and the '
      'fallback is never even asked',
      () async {
        final Directory dir = await _createFixturePackage();
        addTearDown(() => dir.deleteSync(recursive: true));
        final String target = p.join(dir.path, 'lib', 'detected.dart');
        final _RecordingCheck fallback = _RecordingCheck(_buildRealCheck(dir));

        final MutationRunReport report = await MutationTestRunner(
          testCommand: ProcessCommand('dart', <String>[
            'test',
          ], workingDirectory: dir.path),
          compileCheck: _buildRealCheck(dir),
          fallbackCompileCheck: fallback,
          mutantTimeout: const Duration(seconds: 10),
        ).run(<String>[target]);

        expect(report.isAborted, isFalse);
        expect(fallback.asked, isEmpty);
      },
    );
  });

  group('a red baseline', () {
    test(
      '[boundary] aborts before touching any file, rather than scoring '
      'against a suite that was already failing',
      () async {
        final Directory dir = await _createFixturePackage();
        addTearDown(() => dir.deleteSync(recursive: true));
        File(p.join(dir.path, 'test', 'broken_test.dart')).writeAsStringSync(
          "import 'package:test/test.dart';\n\nvoid main() { test('x', () => throw Exception('always red')); }\n",
        );
        final String detectedBefore = File(
          p.join(dir.path, 'lib', 'detected.dart'),
        ).readAsStringSync();

        final MutationRunReport report = await _buildRunner(dir).run(<String>[
          p.join(dir.path, 'lib', 'detected.dart'),
        ]);

        expect(report.isAborted, isTrue);
        expect(report.abortKind, AbortKind.baselineFailed);
        expect(report.abortReason, contains('red'));
        expect(report.files, isEmpty);
        expect(report.baselineDuration, isNotNull);
        expect(
          report.mutantTimeout,
          isNull,
          reason: 'no mutant ever ran, so no budget was ever set',
        );
        expect(
          File(p.join(dir.path, 'lib', 'detected.dart')).readAsStringSync(),
          detectedBefore,
        );
        // Kept for an abort too: a red run is still a run worth comparing.
        final RunStats stats = report.stats!;
        expect(stats.finishedAt, isNotNull);
        expect(stats.baseline, report.baselineDuration);
        expect(stats.compileCheck, isNull);
        expect(stats.mutants, isEmpty);
      },
    );
  });

  group('selecting tests by coverage', () {
    late Directory dir;
    late MutationRunReport report;

    tearDownAll(() => dir.deleteSync(recursive: true));

    setUpAll(() async {
      dir = await _createFixturePackage();
      final InProcessAnalyzerCheck check = InProcessAnalyzerCheck(<String>[
        dir.path,
      ]);
      report =
          await MutationTestRunner(
            testCommand: ProcessCommand('dart', <String>[
              'test',
            ], workingDirectory: dir.path),
            compileCheck: check,
            mutantTimeout: const Duration(seconds: 10),
            baselineFactor: 0,
            selectByCoverage: true,
          ).run(<String>[
            p.join(dir.path, 'lib', 'detected.dart'),
            p.join(dir.path, 'lib', 'undetected.dart'),
            p.join(dir.path, 'lib', 'detected_and_undetected.dart'),
            p.join(dir.path, 'lib', 'invalid.dart'),
          ]);
      await check.close();
    });

    test('[partition] is applied, and says so in the report', () {
      expect(report.abortKind, isNull);
      expect(report.selectedByCoverage, isTrue);
    });

    test(
      '[partition] a covered mutant is still detected — running only the '
      'tests that reach it is enough to catch it',
      () {
        final FileMutationReport f = _reportFor(report, 'detected.dart');
        expect(<int>[f.detected, f.undetected], <int>[1, 0]);
      },
    );

    test(
      '[decision] a mutant in a loaded file that no test executes is '
      'undetected and marked uncovered; its covered neighbour is unaffected',
      () {
        final FileMutationReport f = _reportFor(
          report,
          'detected_and_undetected.dart',
        );
        expect(<int>[f.detected, f.undetected, f.uncovered], <int>[1, 1, 1]);
        expect(f.undetectedMutants.single.uncovered, isTrue);
        expect(f.undetectedMutants.single.mutant.line, 2);
      },
    );

    test(
      '[decision] a file no test file imports is marked uncovered: coverage '
      'has no data on it, but the imports show no test can load it',
      () {
        final FileMutationReport f = _reportFor(report, 'undetected.dart');
        expect(<int>[f.undetected, f.uncovered], <int>[1, 1]);
      },
    );

    test(
      '[partition] only the test files that import a target can run, and the '
      'stats say how many of how many',
      () {
        final RunStats stats = report.stats!;
        expect(stats.testFiles, 10);
        expect(
          stats.testFilesLoadingTargets,
          3,
          reason:
              'undetected_test.dart imports nothing, and the other six import '
              'files that are not targets',
        );
      },
    );

    test(
      '[decision] a mutant that does not compile is invalid, whatever '
      'the selection says — the check comes first',
      () {
        final FileMutationReport f = _reportFor(report, 'invalid.dart');
        expect(<int>[f.invalid, f.detected, f.undetected], <int>[1, 1, 0]);
      },
    );
  });

  group('selecting tests, where line coverage would mislead', () {
    late Directory dir;
    late MutationRunReport report;

    tearDownAll(() => dir.deleteSync(recursive: true));

    setUpAll(() async {
      dir = Directory.systemTemp.createTempSync('selection_edges_');
      File(p.join(dir.path, 'pubspec.yaml')).writeAsStringSync('''
name: fixture
environment:
  sdk: ^3.8.0
dev_dependencies:
  test: ^1.25.0
$dartMutantsDevDependency''');
      // Line 2 runs, and the VM reports it at ZERO hits when `b` is true:
      // its only instrumented point is the call to `g`, skipped. Its
      // ternary swap is caught by the test all the same.
      File(p.join(dir.path, 'lib', 'partial.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync('''
String f(bool b) {
  final String s = b ? 'x' : g();
  return s;
}

String g() => 'y';
''');
      File(p.join(dir.path, 'test', 'partial_test.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync('''
import 'package:fixture/partial.dart';
import 'package:test/test.dart';

void main() {
  test('f', () => expect(f(true), 'x'));
}
''');
      // Entered while tests are being declared, by a file that declares
      // none: coverage credits it with `label`, and running it alone runs
      // no test at all — exit 79, not a failed assertion.
      File(
        p.join(dir.path, 'lib', 'declared.dart'),
      ).writeAsStringSync("String label(bool b) => b ? 'on' : 'off';\n");
      File(p.join(dir.path, 'test', 'declared_test.dart')).writeAsStringSync('''
import 'package:fixture/declared.dart';

void main() {
  label(true);
}
''');
      // Imported by path from one test, which calls it, and as `package:`
      // from another, which does not. The path copy is a `file:` library
      // that a `--coverage-package` filter drops; the package copy reports
      // zero. Read that way the function looks unentered, and a test that
      // catches its mutant is never asked.
      File(
        p.join(dir.path, 'lib', 'relative.dart'),
      ).writeAsStringSync("String rel(bool b) => b ? 'r' : 's';\n");
      File(p.join(dir.path, 'test', 'relative_test.dart')).writeAsStringSync('''
import 'package:test/test.dart';

import '../lib/relative.dart';

void main() {
  test('rel', () => expect(rel(true), 'r'));
}
''');
      File(p.join(dir.path, 'test', 'loader_test.dart')).writeAsStringSync('''
import 'package:fixture/relative.dart';
import 'package:test/test.dart';

void main() {
  test('loads', () => expect(rel, isNotNull));
}
''');
      // A ternary in a top-level initializer sits in no function, which the
      // function-level selection before 0.11.0 could not speak for. Its
      // switch is reached when the variable is first read, by the one test
      // file that imports it — and not the canary below.
      File(p.join(dir.path, 'lib', 'initialized.dart')).writeAsStringSync(
        "final String greeting = DateTime.now().year > 0 ? 'hi' : 'bye';\n",
      );
      File(
        p.join(dir.path, 'test', 'initialized_test.dart'),
      ).writeAsStringSync('''
import 'package:fixture/initialized.dart';
import 'package:test/test.dart';

void main() {
  test('greeting', () => expect(greeting, 'hi'));
}
''');
      // Reaches nothing under test, and counts how often it is run.
      File(p.join(dir.path, 'test', 'canary_test.dart')).writeAsStringSync('''
import 'dart:io';

import 'package:test/test.dart';

void main() {
  File('${p.join(dir.path, 'canary.log')}')
      .writeAsStringSync('x', mode: FileMode.append);
  test('canary', () {});
}
''');
      final ProcessResult pubGet = await Process.run('dart', <String>[
        'pub',
        'get',
      ], workingDirectory: dir.path);
      if (pubGet.exitCode != 0) {
        throw StateError('dart pub get failed:\n${pubGet.stderr}');
      }
      final InProcessAnalyzerCheck check = InProcessAnalyzerCheck(<String>[
        dir.path,
      ]);
      report =
          await MutationTestRunner(
            testCommand: ProcessCommand('dart', <String>[
              'test',
            ], workingDirectory: dir.path),
            compileCheck: check,
            mutantTimeout: const Duration(seconds: 10),
            baselineFactor: 0,
            selectByCoverage: true,
          ).run(<String>[
            p.join(dir.path, 'lib', 'partial.dart'),
            p.join(dir.path, 'lib', 'declared.dart'),
            p.join(dir.path, 'lib', 'relative.dart'),
            p.join(dir.path, 'lib', 'initialized.dart'),
          ]);
      await check.close();
    });

    test(
      '[decision] a mutant in a top-level initializer, in no function, is '
      'reached when it is read, detected, and counts as selected',
      () {
        final FileMutationReport f = _reportFor(report, 'initialized.dart');
        // The ternary swap and the negated condition are caught; `>` turned
        // `>=` keeps the year test true, so nothing can catch it. None of
        // the three is uncovered: each ran against initialized_test.dart.
        expect(<int>[f.detected, f.undetected, f.uncovered], <int>[2, 1, 0]);
        expect(
          report.stats!.mutants
              .where(
                (MutantTiming m) =>
                    m.result.mutant.filePath.endsWith('initialized.dart'),
              )
              .map((MutantTiming m) => m.selected),
          <bool>[true, true, true],
        );
      },
    );

    test(
      '[decision] a mutant on a line the VM reports at zero hits, in a '
      'function a test entered, is run and detected — not called uncovered',
      () {
        expect(report.selectedByCoverage, isTrue);
        final FileMutationReport f = _reportFor(report, 'partial.dart');
        expect(<int>[f.detected, f.undetected, f.uncovered], <int>[1, 0, 0]);
      },
    );

    test(
      '[decision] a selected test file that declares no test passes with the '
      'mutant on, as it does under the test command — the mutant survives '
      'rather than being read as a detection',
      () {
        final FileMutationReport f = _reportFor(report, 'declared.dart');
        expect(<int>[f.detected, f.undetected, f.uncovered], <int>[0, 1, 0]);
      },
    );

    test(
      '[decision] a function a test reaches through a relative import is '
      'entered, not unentered — its mutant is run and detected',
      () {
        final FileMutationReport f = _reportFor(report, 'relative.dart');
        expect(<int>[f.detected, f.undetected, f.uncovered], <int>[1, 0, 0]);
      },
    );

    test(
      '[state] a test file that imports no target is never run: there is no '
      'baseline under the selection, and no mutant compiles it',
      () {
        expect(File(p.join(dir.path, 'canary.log')).existsSync(), isFalse);
      },
    );
  });

  group('selecting tests by the switches they reach', () {
    late Directory dir;
    late MutationRunReport report;

    tearDownAll(() => dir.deleteSync(recursive: true));

    setUpAll(() async {
      dir = Directory.systemTemp.createTempSync('selection_reach_');
      File(p.join(dir.path, 'pubspec.yaml')).writeAsStringSync('''
name: fixture
environment:
  sdk: ^3.8.0
dev_dependencies:
  test: ^1.25.0
$dartMutantsDevDependency''');
      // The test enters `branchy` but never takes the second return, so
      // the ternary there is never reached: it cannot be detected, and is
      // uncovered rather than a survivor.
      File(p.join(dir.path, 'lib', 'branchy.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync('''
String branchy(bool a, bool b) {
  if (a) {
    return 'x';
  }
  return b ? 'y' : 'z';
}
''');
      File(p.join(dir.path, 'test', 'branchy_test.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync('''
import 'package:fixture/branchy.dart';
import 'package:test/test.dart';

void main() {
  test('a', () => expect(branchy(true, true), 'x'));
}
''');
      // Both test files reach `pick` and catch its one mutant. The first,
      // in name order, settles it, so the second has nothing left to do and
      // is never run. Each counts how often it is loaded.
      File(
        p.join(dir.path, 'lib', 'pick.dart'),
      ).writeAsStringSync("String pick(bool a) => a ? 'yes' : 'no';\n");
      for (final String name in <String>['a_pick', 'b_pick']) {
        File(p.join(dir.path, 'test', '${name}_test.dart')).writeAsStringSync(
          '''
import 'dart:io';

import 'package:fixture/pick.dart';
import 'package:test/test.dart';

void main() {
  File('${p.join(dir.path, '$name.log')}')
      .writeAsStringSync('x', mode: FileMode.append);
  test('pick', () => expect(pick(true), 'yes'));
}
''',
        );
      }
      // Reached only inside a zone whose file system throws: the switch
      // still records the reach, and the mutant is run and detected.
      File(
        p.join(dir.path, 'lib', 'guarded.dart'),
      ).writeAsStringSync("String guarded(bool a) => a ? 'on' : 'off';\n");
      File(p.join(dir.path, 'test', 'guarded_test.dart')).writeAsStringSync('''
import 'dart:io';

import 'package:fixture/guarded.dart';
import 'package:test/test.dart';

final class _NoFiles extends IOOverrides {
  @override
  File createFile(String path) => throw UnsupportedError('no files here');
}

void main() {
  test('guarded', () {
    IOOverrides.runWithIOOverrides(
      () => expect(guarded(true), 'on'),
      _NoFiles(),
    );
  });
}
''');
      final ProcessResult pubGet = await Process.run('dart', <String>[
        'pub',
        'get',
      ], workingDirectory: dir.path);
      if (pubGet.exitCode != 0) {
        throw StateError('dart pub get failed:\n${pubGet.stderr}');
      }
      final InProcessAnalyzerCheck check = InProcessAnalyzerCheck(<String>[
        dir.path,
      ]);
      report =
          await MutationTestRunner(
            testCommand: ProcessCommand('dart', <String>[
              'test',
            ], workingDirectory: dir.path),
            compileCheck: check,
            operators: <MutationOperator>[TernarySwap()],
            mutantTimeout: const Duration(seconds: 10),
            baselineFactor: 0,
            selectByCoverage: true,
          ).run(<String>[
            p.join(dir.path, 'lib', 'branchy.dart'),
            p.join(dir.path, 'lib', 'pick.dart'),
            p.join(dir.path, 'lib', 'guarded.dart'),
          ]);
      await check.close();
    });

    test('[partition] runs to completion, selected', () {
      expect(report.isAborted, isFalse, reason: report.abortReason);
      expect(report.selectedByCoverage, isTrue);
    });

    test(
      '[decision] a mutant in a function a test enters, on a branch it never '
      'takes, is uncovered — the test file ran, and never reached it',
      () {
        final FileMutationReport f = _reportFor(report, 'branchy.dart');
        expect(<int>[f.detected, f.undetected, f.uncovered], <int>[0, 1, 1]);
        expect(report.stats!.switched!.unreachedRuns, 1);
      },
    );

    test(
      '[state] a test file every one of whose mutants is already settled is '
      'not run at all, not even unmutated',
      () {
        expect(_reportFor(report, 'pick.dart').detected, 1);
        expect(
          File(p.join(dir.path, 'a_pick.log')).readAsStringSync(),
          'xx',
          reason: 'unmutated, then the mutant',
        );
        expect(File(p.join(dir.path, 'b_pick.log')).existsSync(), isFalse);
        expect(report.stats!.switched!.skippedTestFiles, 1);
      },
    );

    test(
      '[decision] a switch reached while a test overrides the file system '
      'is still recorded, and its mutant run and detected',
      () {
        final FileMutationReport f = _reportFor(report, 'guarded.dart');
        expect(<int>[f.detected, f.undetected, f.uncovered], <int>[1, 0, 0]);
      },
    );
  }, timeout: const Timeout(Duration(seconds: 180)));

  group('the per-test limit, and stopping at the first failure', () {
    late Directory dir;

    Future<MutationRunReport> run(List<String> targets) async {
      final InProcessAnalyzerCheck check = InProcessAnalyzerCheck(<String>[
        dir.path,
      ]);
      addTearDown(check.close);
      return MutationTestRunner(
        testCommand: ProcessCommand('dart', <String>[
          'test',
          ...targets.map((String t) => 'test/${t}_test.dart'),
        ], workingDirectory: dir.path),
        compileCheck: check,
        operators: <MutationOperator>[TernarySwap()],
        mutantTimeout: const Duration(seconds: 10),
        testTimeout: const Duration(seconds: 2),
        baselineFactor: 0,
        selectByCoverage: true,
      ).run(<String>[
        for (final String t in targets) p.join(dir.path, 'lib', '$t.dart'),
      ]);
    }

    setUpAll(() async {
      dir = Directory.systemTemp.createTempSync('test_limit_');
      File(p.join(dir.path, 'pubspec.yaml')).writeAsStringSync('''
name: fixture
environment:
  sdk: ^3.8.0
dev_dependencies:
  test: ^1.25.0
$dartMutantsDevDependency''');
      // Swapped, the wait never ends: the test's own timeout is none, so
      // only the limit can fail it.
      File(p.join(dir.path, 'lib', 'wait.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync('''
import 'dart:async';

Future<void> settle(bool now) => now ? Future<void>.value() : Completer<void>().future;
''');
      File(p.join(dir.path, 'test', 'wait_test.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync('''
import 'package:fixture/wait.dart';
import 'package:test/test.dart';

void main() {
  test('settles', () => settle(true), timeout: Timeout.none);
}
''');
      // The first test catches the swap; the second counts how often it
      // runs, which a run that stops at the first failure never reaches.
      File(
        p.join(dir.path, 'lib', 'order.dart'),
      ).writeAsStringSync("String first(bool a) => a ? 'x' : 'y';\n");
      File(p.join(dir.path, 'test', 'order_test.dart')).writeAsStringSync('''
import 'dart:io';

import 'package:fixture/order.dart';
import 'package:test/test.dart';

void main() {
  test('first', () => expect(first(true), 'x'));
  test('second', () {
    File('${p.join(dir.path, 'second.log')}')
        .writeAsStringSync('x', mode: FileMode.append);
  });
}
''');
      // Slower than the limit with no mutant on at all.
      File(
        p.join(dir.path, 'lib', 'sluggish.dart'),
      ).writeAsStringSync("String pace(bool a) => a ? 'on' : 'off';\n");
      File(p.join(dir.path, 'test', 'sluggish_test.dart')).writeAsStringSync('''
import 'package:fixture/sluggish.dart';
import 'package:test/test.dart';

void main() {
  test('sluggish', () async {
    await Future<void>.delayed(const Duration(seconds: 4));
    expect(pace(true), 'on');
  });
}
''');
      final ProcessResult pubGet = await Process.run('dart', <String>[
        'pub',
        'get',
      ], workingDirectory: dir.path);
      if (pubGet.exitCode != 0) {
        throw StateError('dart pub get failed:\n${pubGet.stderr}');
      }
    });

    tearDownAll(() => dir.deleteSync(recursive: true));

    test(
      '[decision] a mutant that makes a test outlast the limit is detected, '
      'well inside its budget, rather than timed out',
      () async {
        final MutationRunReport report = await run(<String>['wait']);

        expect(report.isAborted, isFalse, reason: report.abortReason);
        final FileMutationReport f = _reportFor(report, 'wait.dart');
        expect(<int>[f.detected, f.timedOut], <int>[1, 0]);
        expect(
          report.stats!.environment['testTimeoutSeconds'],
          2,
        );
      },
      timeout: const Timeout(Duration(seconds: 120)),
    );

    test(
      '[state] a test file stops at its first failing test: the test after '
      'it runs unmutated, and never with the mutant on',
      () async {
        final MutationRunReport report = await run(<String>['order']);

        expect(_reportFor(report, 'order.dart').detected, 1);
        expect(File(p.join(dir.path, 'second.log')).readAsStringSync(), 'x');
      },
      timeout: const Timeout(Duration(seconds: 120)),
    );

    test(
      '[error] a test slower than the limit unmutated stops the run, '
      'naming its file',
      () async {
        final MutationRunReport report = await run(<String>['sluggish']);

        expect(report.abortKind, AbortKind.switchedRunFailed);
        expect(
          report.abortReason,
          contains('test/sluggish_test.dart failed (exit 1) unmutated'),
        );
      },
      timeout: const Timeout(Duration(seconds: 120)),
    );
  });

  test(
    '[error] under the selection, which runs no baseline, a test file that '
    'does not compile stops the switched run, naming it',
    () async {
      final Directory dir = Directory.systemTemp.createTempSync(
        'selection_broken_',
      );
      addTearDown(() => dir.deleteSync(recursive: true));
      File(p.join(dir.path, 'pubspec.yaml')).writeAsStringSync('''
name: fixture
environment:
  sdk: ^3.8.0
dev_dependencies:
  test: ^1.25.0
$dartMutantsDevDependency''');
      File(p.join(dir.path, 'lib', 'pick.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync("String pick(bool a) => a ? 'yes' : 'no';\n");
      File(p.join(dir.path, 'test', 'broken_test.dart'))
        ..createSync(recursive: true)
        ..writeAsStringSync('''
import 'package:fixture/pick.dart';
import 'package:test/test.dart';

void main() {
  test('broken', () => expect(pick(1), 'yes'));
}
''');
      final ProcessResult pubGet = await Process.run('dart', <String>[
        'pub',
        'get',
      ], workingDirectory: dir.path);
      if (pubGet.exitCode != 0) {
        throw StateError('dart pub get failed:\n${pubGet.stderr}');
      }
      final InProcessAnalyzerCheck check = InProcessAnalyzerCheck(<String>[
        dir.path,
      ]);
      addTearDown(check.close);

      final MutationRunReport report = await MutationTestRunner(
        testCommand: ProcessCommand('dart', <String>[
          'test',
        ], workingDirectory: dir.path),
        compileCheck: check,
        operators: <MutationOperator>[TernarySwap()],
        mutantTimeout: const Duration(seconds: 10),
        baselineFactor: 0,
        selectByCoverage: true,
      ).run(<String>[p.join(dir.path, 'lib', 'pick.dart')]);

      expect(report.abortKind, AbortKind.switchedRunFailed);
      expect(
        report.abortReason,
        contains('test/broken_test.dart does not compile in a switched run'),
      );
    },
    timeout: const Timeout(Duration(seconds: 180)),
  );

  group('each test file\'s own budget', () {
    // A test file that reaches no target sleeps 4s; the others take well
    // under a second. A mutant's budget on a file comes from that file's own
    // unmutated run, never less than it plus the 1s floor plus the 5s a test
    // that awaits forever takes to fail (the default --test-timeout).
    late Directory dir;
    late Directory temps;
    late MutationRunReport report;
    RunPlan? plan;
    final List<MutantProgress> progress = <MutantProgress>[];

    tearDownAll(() {
      dir.deleteSync(recursive: true);
      temps.deleteSync(recursive: true);
    });

    setUpAll(() async {
      dir = await _createFixturePackage();
      temps = Directory.systemTemp.createTempSync('runner_temps_');
      File(p.join(dir.path, 'test', 'slow_test.dart')).writeAsStringSync('''
import 'package:test/test.dart';

void main() {
  test('slow but green', () async {
    await Future<void>.delayed(const Duration(seconds: 4));
  });
}
''');
      // Two mutants in one function, so one selection: both run against the
      // one test file. The test file counts how often it is loaded.
      File(p.join(dir.path, 'lib', 'twice.dart')).writeAsStringSync(
        "String pick(bool a, bool b) => a ? (b ? 'x' : 'y') : 'z';\n",
      );
      File(p.join(dir.path, 'test', 'twice_test.dart')).writeAsStringSync('''
import 'dart:io';

import 'package:fixture/twice.dart';
import 'package:test/test.dart';

void main() {
  File('${p.join(dir.path, 'twice.log')}')
      .writeAsStringSync('x', mode: FileMode.append);
  test('pick', () {
    expect(pick(true, true), 'x');
    expect(pick(true, false), 'y');
    expect(pick(false, true), 'z');
  });
}
''');
      final InProcessAnalyzerCheck check = InProcessAnalyzerCheck(<String>[
        dir.path,
      ]);
      report =
          await MutationTestRunner(
            testCommand: ProcessCommand('dart', <String>[
              'test',
            ], workingDirectory: dir.path),
            compileCheck: check,
            operators: <MutationOperator>[TernarySwap()],
            mutantTimeout: const Duration(seconds: 1),
            baselineFactor: 3,
            baselineTimeout: const Duration(seconds: 120),
            selectByCoverage: true,
            onPlan: (RunPlan planned) => plan = planned,
            onProgress: progress.add,
            tempSpace: TempSpace(root: temps),
          ).run(<String>[
            p.join(dir.path, 'lib', 'hangs.dart'),
            p.join(dir.path, 'lib', 'twice.dart'),
            p.join(dir.path, 'lib', 'undetected.dart'),
          ]);
      await check.close();
    });

    test('[partition] runs to completion, selected', () {
      expect(report.isAborted, isFalse, reason: report.abortReason);
      expect(report.selectedByCoverage, isTrue);
    });

    test(
      '[decision] a mutant that hangs its test file times out at that file\'s '
      'budget: its unmutated run, plus the floor, plus the 5s test timeout — '
      'a synchronous loop no test timeout can stop',
      () {
        final MutantResult hung = _reportFor(
          report,
          'hangs.dart',
        ).timedOutMutants.single;
        expect(hung.timeout, greaterThan(const Duration(seconds: 6)));
        expect(hung.timeout, lessThan(const Duration(seconds: 10)));
      },
    );

    test(
      '[decision] mutants run against the same test file get the same '
      'budget',
      () {
        final FileMutationReport f = _reportFor(report, 'twice.dart');
        expect(<int>[f.detected, f.undetected], <int>[2, 0]);
        final List<Duration?> budgets = progress
            .where(
              (MutantProgress m) => m.result.mutant.filePath.endsWith(
                'twice.dart',
              ),
            )
            .map((MutantProgress m) => m.result.timeout)
            .toList();
        expect(budgets.toSet(), hasLength(1));
      },
    );

    test(
      '[state] a test file is compiled and run unmutated once, however many '
      'mutants it runs, and under the selection nothing else runs it — its '
      'unmutated run, and its two mutants',
      () {
        expect(
          File(p.join(dir.path, 'twice.log')).readAsStringSync(),
          'xxx',
        );
      },
    );

    test(
      '[boundary] a mutant in a file no test file imports runs nothing: it '
      'is uncovered, and has no budget',
      () {
        final MutantResult r = _reportFor(
          report,
          'undetected.dart',
        ).undetectedMutants.single;
        expect(r.uncovered, isTrue);
        expect(r.timeout, isNull);
      },
    );

    test(
      '[state] the switched run wrote into temporary directories, and none '
      'is left once the run returns',
      () {
        expect(temps.listSync(), isEmpty);
      },
    );

    test(
      '[state] the statistics time every phase that ran and every mutant — '
      'under the selection and `dart test`, neither a baseline nor an asset '
      'build',
      () {
        final RunStats stats = report.stats!;
        expect(stats.baseline, isNull);
        expect(report.baselineDuration, isNull);
        expect(stats.assetBuild, isNull);
        expect(stats.compileCheck, isNotNull);
        expect(stats.finishedAt!.isBefore(stats.startedAt), isFalse);
        expect(
          stats.mutants.map((MutantTiming m) => m.bucket),
          <String>['uncovered', 'timeout', 'detected', 'detected'],
        );
        expect(
          stats.mutants.map((MutantTiming m) => m.selected),
          <bool>[true, true, true, true],
        );
        expect(stats.switched!.compiledTestFiles, greaterThan(0));
        expect(
          stats.mutants.map((MutantTiming m) => m.test != null),
          <bool>[false, true, true, true],
          reason: 'the uncovered mutant ran no test',
        );
        final Map<String, Object?> environment = stats.environment;
        expect(environment['dartMutantsVersion'], packageVersion);
        expect(environment['testCommand'], 'dart test');
        expect(environment['operators'], <String>['ternary_swap']);
        expect(environment['selectByCoverage'], isTrue);
      },
    );

    test(
      '[partition] the plan is reported once with every mutant, and progress '
      'counts each one, in the order they ran',
      () {
        expect(plan!.fileCount, 3);
        expect(plan!.mutantCount, 4);
        expect(plan!.baseline, report.baselineDuration);
        expect(plan!.budget, report.mutantTimeout);
        expect(plan!.workers, 1);
        // The projection covers the mutants still to come, so the last one
        // has nothing left to project — a `~0s left` printed beside a
        // finished run reads as one still going.
        expect(progress.first.projectedRemaining, greaterThan(Duration.zero));
        expect(progress.last.projectedRemaining, Duration.zero);
        expect(
          progress.map((MutantProgress m) => (m.completed, m.total)),
          <(int, int)>[(1, 4), (2, 4), (3, 4), (4, 4)],
        );
        expect(
          progress.map(
            (MutantProgress m) => p.basename(m.result.mutant.filePath),
          ),
          <String>['undetected.dart', 'hangs.dart', 'twice.dart', 'twice.dart'],
        );
      },
    );
  }, timeout: const Timeout(Duration(seconds: 180)));

  group('running mutants in parallel', () {
    // The same package, scored one at a time and by two workers, with and
    // without coverage selection. The verdicts must not depend on how many
    // workers there were, and the parallel runs must never write to the
    // package itself.
    late Directory dir;
    late Directory temps;
    late Map<String, (String, DateTime)> before;
    late Map<String, (String, DateTime)> afterParallel;
    final Map<String, MutationRunReport> reports =
        <String, MutationRunReport>{};
    final List<MutantProgress> progress = <MutantProgress>[];

    List<String> listTargets() => <String>[
      for (final String name in <String>[
        'detected.dart',
        'undetected.dart',
        'detected_and_undetected.dart',
        'invalid.dart',
        'invalid_mixed.dart',
        'no_mutants.dart',
        'hangs.dart',
      ])
        p.join(dir.path, 'lib', name),
    ];

    Map<String, (String, DateTime)> snapshot() => <String, (String, DateTime)>{
      for (final String path in listTargets())
        path: (
          File(path).readAsStringSync(),
          File(path).lastModifiedSync(),
        ),
    };

    Future<MutationRunReport> run({
      required int workers,
      required bool selected,
    }) async {
      final InProcessAnalyzerCheck check = InProcessAnalyzerCheck(<String>[
        dir.path,
      ]);
      try {
        return await MutationTestRunner(
          testCommand: ProcessCommand('dart', <String>[
            'test',
          ], workingDirectory: dir.path),
          compileCheck: check,
          mutantTimeout: const Duration(seconds: 10),
          baselineFactor: 0,
          selectByCoverage: selected,
          workers: workers,
          tempSpace: TempSpace(root: temps),
          onProgress: workers > 1 ? progress.add : null,
        ).run(listTargets());
      } finally {
        await check.close();
      }
    }

    tearDownAll(() {
      dir.deleteSync(recursive: true);
      temps.deleteSync(recursive: true);
    });

    setUpAll(() async {
      dir = await _createFixturePackage();
      temps = Directory.systemTemp.createTempSync('parallel_temps_');
      before = snapshot();
      // Parallel first, so the package has not been written to by anything
      // yet when its files are compared afterwards.
      reports['parallel'] = await run(workers: 2, selected: false);
      reports['parallel, selected'] = await run(workers: 2, selected: true);
      afterParallel = snapshot();
      reports['sequential'] = await run(workers: 1, selected: false);
      reports['sequential, selected'] = await run(workers: 1, selected: true);
    });

    // Every result's budget left out: it comes from a test file's measured
    // unmutated run, which differs between runs by milliseconds.
    Object? stripBudgets(Object? json) => switch (json) {
      final Map<String, Object?> map => <String, Object?>{
        for (final MapEntry<String, Object?> e in map.entries)
          if (e.key != 'timeoutSeconds') e.key: stripBudgets(e.value),
      },
      final List<Object?> list => list.map(stripBudgets).toList(),
      _ => json,
    };

    Map<String, Object?> collectVerdicts(MutationRunReport report) =>
        <String, Object?>{
          for (final FileMutationReport f in report.files)
            p.basename(f.filePath): stripBudgets(f.toJson()),
        };

    for (final String mode in <String>['', ', selected']) {
      test(
        '[decision] two workers$mode give the same verdicts, mutant by '
        'mutant, as one',
        () {
          final MutationRunReport parallel = reports['parallel$mode']!;
          expect(parallel.isAborted, isFalse, reason: parallel.abortReason);
          expect(parallel.stats!.workers, 2);
          expect(
            collectVerdicts(parallel),
            collectVerdicts(reports['sequential$mode']!),
          );
          // And they are the verdicts this fixture exists to produce.
          expect(_reportFor(parallel, 'hangs.dart').timedOut, 1);
          expect(_reportFor(parallel, 'invalid_mixed.dart').invalid, 4);
        },
      );
    }

    test(
      '[state] parallel runs leave the package exactly as it was, down to '
      'the modification times',
      () {
        expect(afterParallel, before);
      },
    );

    test(
      '[state] both workers ran mutants, each worker\'s disk use is '
      'recorded, and every sandbox is gone',
      () {
        final RunStats stats = reports['parallel']!.stats!;
        expect(
          stats.mutants.map((MutantTiming m) => m.worker).toSet(),
          <int>{0, 1},
        );
        expect(stats.switched!.workerDiskBytes, hasLength(2));
        expect(temps.listSync(), isEmpty);
      },
    );

    test(
      '[partition] progress counts every mutant once, whichever worker ran '
      'it',
      () {
        final int total = reports['parallel']!.files.fold(
          0,
          (int sum, FileMutationReport f) =>
              sum + f.total + f.invalid + f.timedOut,
        );
        final List<MutantProgress> first = progress.take(total).toList();
        expect(
          first.map((MutantProgress m) => m.completed),
          List<int>.generate(total, (int i) => i + 1),
        );
        expect(first.every((MutantProgress m) => m.total == total), isTrue);
      },
    );

    test(
      '[error] a target outside the package the command runs in stops the '
      'run before the baseline, saying why',
      () async {
        final Directory outside = Directory.systemTemp.createTempSync(
          'parallel_outside_',
        );
        addTearDown(() => outside.deleteSync(recursive: true));
        final File target = File(p.join(outside.path, 'elsewhere.dart'))
          ..writeAsStringSync("String f(bool b) => b ? 'x' : 'y';\n");
        final InProcessAnalyzerCheck check = InProcessAnalyzerCheck(<String>[
          outside.path,
        ]);
        addTearDown(check.close);

        final MutationRunReport report = await MutationTestRunner(
          testCommand: ProcessCommand('dart', <String>[
            'test',
          ], workingDirectory: dir.path),
          compileCheck: check,
          mutantTimeout: const Duration(seconds: 10),
          baselineFactor: 0,
          workers: 2,
          tempSpace: TempSpace(root: temps),
        ).run(<String>[target.path]);

        expect(report.abortKind, AbortKind.switchedRunUnavailable);
        expect(report.abortReason, contains('outside the package'));
        expect(report.baselineDuration, isNull, reason: 'nothing ran');
      },
    );

    test(
      '[error] a test file that fails unmutated in a switched run, though it '
      'passes under the test command, stops the run and scores nothing — '
      'rather than scoring every mutant it runs as caught',
      () async {
        // Passes under `dart test`, which never sets the variable, and fails
        // in a switched run, which always does: a stand-in for a test file
        // the switched run cannot run the way the test command does.
        final Directory own = await _createFixturePackage();
        addTearDown(() => own.deleteSync(recursive: true));
        File(p.join(own.path, 'test', 'env_test.dart')).writeAsStringSync('''
import 'dart:io';

import 'package:fixture/detected.dart';
import 'package:test/test.dart';

void main() {
  test('classifies', () {
    expect(Platform.environment.containsKey('DART_MUTANTS_ID'), isFalse);
    expect(classify(true), 'positive');
  });
}
''');
        final MutationRunReport report = await MutationTestRunner(
          testCommand: ProcessCommand('dart', <String>[
            'test',
          ], workingDirectory: own.path),
          compileCheck: _buildRealCheck(own),
          mutantTimeout: const Duration(seconds: 10),
          baselineFactor: 0,
          workers: 2,
          tempSpace: TempSpace(root: temps),
        ).run(<String>[p.join(own.path, 'lib', 'detected.dart')]);

        expect(report.abortKind, AbortKind.switchedRunFailed);
        expect(report.abortReason, contains('test/env_test.dart'));
        expect(report.abortReason, contains('unmutated'));
        expect(report.files, isEmpty);
        expect(temps.listSync(), isEmpty);
      },
    );

    test('[error] fewer than one worker is refused at construction', () {
      expect(
        () => MutationTestRunner(
          testCommand: const ProcessCommand('true', <String>[]),
          compileCheck: const AnalyzerProcessCheck(
            ProcessCommand('true', <String>[]),
          ),
          workers: 0,
        ),
        throwsArgumentError,
      );
    });
  }, timeout: const Timeout(Duration(minutes: 10)));

  group('a test command a switched run cannot use', () {
    test(
      '[error] one that is not dart test or flutter test aborts the run '
      'before the baseline, saying so',
      () async {
        final Directory dir = await _createFixturePackage();
        addTearDown(() => dir.deleteSync(recursive: true));
        final String target = p.join(
          dir.path,
          'lib',
          'detected_and_undetected.dart',
        );
        final String before = File(target).readAsStringSync();

        final MutationRunReport report = await MutationTestRunner(
          testCommand: ProcessCommand('sh', <String>[
            '-c',
            'dart test',
          ], workingDirectory: dir.path),
          compileCheck: _buildRealCheck(dir),
          mutantTimeout: const Duration(seconds: 10),
          baselineFactor: 0,
          selectByCoverage: true,
        ).run(<String>[target]);

        expect(report.abortKind, AbortKind.switchedRunUnavailable);
        expect(report.abortReason, contains('not `dart test'));
        expect(report.files, isEmpty);
        expect(report.baselineDuration, isNull, reason: 'nothing ran');
        expect(report.stats!.mutants, isEmpty, reason: 'no mutant ran');
        expect(File(target).readAsStringSync(), before);
      },
    );

    test(
      '[error] one passing an option a switched run cannot apply aborts the '
      'run before the baseline, naming it',
      () async {
        final Directory dir = await _createFixturePackage();
        addTearDown(() => dir.deleteSync(recursive: true));

        final MutationRunReport report = await MutationTestRunner(
          testCommand: ProcessCommand('dart', <String>[
            'test',
            '--total-shards=2',
          ], workingDirectory: dir.path),
          compileCheck: _buildRealCheck(dir),
        ).run(<String>[p.join(dir.path, 'lib', 'detected.dart')]);

        expect(report.abortKind, AbortKind.switchedRunUnavailable);
        expect(report.abortReason, contains('--total-shards=2'));
        expect(report.baselineDuration, isNull, reason: 'nothing ran');
      },
    );
  });

  group('the test command\'s own configuration', () {
    test(
      '[decision] dart_test.yaml and the command\'s filters decide which '
      'tests a mutant runs against, as they decide it for the command',
      () async {
        final Directory dir = await _createFixturePackage();
        addTearDown(() => dir.deleteSync(recursive: true));
        // A tag dart_test.yaml skips, a tag the command excludes, and a
        // suite-level @Skip: each test here fails always, so a run that
        // ran any of them would fail unmutated and stop.
        File(p.join(dir.path, 'dart_test.yaml')).writeAsStringSync('''
tags:
  slow:
    skip: "too slow for mutants"
  flaky:
''');
        File(p.join(dir.path, 'test', 'tagged_test.dart')).writeAsStringSync('''
import 'package:fixture/detected.dart';
import 'package:test/test.dart';

void main() {
  test('slow', () => expect(classify(true), 'never'), tags: 'slow');
  test('flaky', () => expect(classify(true), 'never'), tags: 'flaky');
  test('kept', () => expect(classify(true), 'positive'));
}
''');
        File(p.join(dir.path, 'test', 'skipped_test.dart')).writeAsStringSync(
          '''
@Skip('not yet')
library;

import 'package:test/test.dart';

void main() {
  test('fails', () => expect(1, 2));
}
''',
        );

        final MutationRunReport report = await MutationTestRunner(
          testCommand: ProcessCommand('dart', <String>[
            'test',
            '--exclude-tags',
            'flaky',
          ], workingDirectory: dir.path),
          compileCheck: _buildRealCheck(dir),
          mutantTimeout: const Duration(seconds: 10),
          baselineFactor: 0,
        ).run(<String>[p.join(dir.path, 'lib', 'detected.dart')]);

        expect(report.isAborted, isFalse, reason: report.abortReason);
        expect(_reportFor(report, 'detected.dart').detected, 1);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });

  group('deleting a super call the analyzer requires', () {
    /// A fixture whose `lib/lifecycle.dart` overrides two `@mustCallSuper`
    /// methods. `Page.start` calls super, as it has to; `Lazy.start` already
    /// doesn't, so the file starts out with one `must_call_super` warning.
    /// [analysisOptions], when given, is the fixture's
    /// `analysis_options.yaml`.
    Future<Directory> createSuperCallFixture({
      String? analysisOptions,
      String header = '',
    }) async {
      final Directory dir = await _createFixturePackage();
      addTearDown(() => dir.deleteSync(recursive: true));
      File(p.join(dir.path, 'pubspec.yaml')).writeAsStringSync('''
name: fixture
environment:
  sdk: ^3.8.0
dependencies:
  meta: any
dev_dependencies:
  test: ^1.25.0
$dartMutantsDevDependency''');
      if (analysisOptions != null) {
        File(
          p.join(dir.path, 'analysis_options.yaml'),
        ).writeAsStringSync(analysisOptions);
      }
      File(p.join(dir.path, 'lib', 'lifecycle.dart')).writeAsStringSync('''
${header}import 'package:meta/meta.dart';

class Base {
  @mustCallSuper
  void start() {}
}

class Page extends Base {
  int starts = 0;

  @override
  void start() {
    super.start();
    starts++;
  }
}

class Lazy extends Base {
  int starts = 0;

  @override
  void start() {
    starts++;
  }
}
''');
      File(p.join(dir.path, 'test', 'lifecycle_test.dart')).writeAsStringSync(
        '''
import 'package:fixture/lifecycle.dart';
import 'package:test/test.dart';

void main() {
  test('page', () => expect((Page()..start()).starts, 1));
  test('lazy', () => expect((Lazy()..start()).starts, 1));
}
''',
      );
      final ProcessResult got = await Process.run('dart', <String>[
        'pub',
        'get',
        '--offline',
      ], workingDirectory: dir.path);
      expect(got.exitCode, 0, reason: '${got.stdout}${got.stderr}');
      return dir;
    }

    Future<FileMutationReport> run(Directory dir) async {
      final InProcessAnalyzerCheck analyzer = InProcessAnalyzerCheck(<String>[
        dir.path,
      ]);
      addTearDown(analyzer.close);
      final MutationRunReport report = await MutationTestRunner(
        testCommand: ProcessCommand('dart', <String>[
          'test',
        ], workingDirectory: dir.path),
        compileCheck: analyzer,
        operators: <MutationOperator>[StatementDeletion()],
        mutantTimeout: const Duration(seconds: 10),
      ).run(<String>[p.join(dir.path, 'lib', 'lifecycle.dart')]);
      expect(report.isAborted, isFalse, reason: report.abortReason);
      return _reportFor(report, 'lifecycle.dart');
    }

    test(
      '[decision] is invalid, not a survivor: the empty super method makes '
      'it invisible to tests, and the analyzer already blocks it',
      () async {
        final FileMutationReport f = await run(await createSuperCallFixture());

        expect(
          f.invalidMutants.map((MutantResult r) => r.mutant.original),
          <String>['super.start();'],
        );
        // The file's existing warning on Lazy doesn't make every mutant
        // invalid: only one that adds a warning is.
        expect(<int>[f.detected, f.undetected], <int>[2, 0]);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      '[decision] runs as usual when the project turns must_call_super off, '
      'since its analyzer no longer guards the call',
      () async {
        final FileMutationReport f = await run(
          await createSuperCallFixture(
            analysisOptions:
                'analyzer:\n  errors:\n    must_call_super: ignore\n',
          ),
        );

        expect(f.invalid, 0);
        expect(
          f.undetectedMutants.map((MutantResult r) => r.mutant.original),
          <String>['super.start();'],
        );
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      '[decision] runs as usual when the file ignores must_call_super',
      () async {
        final FileMutationReport f = await run(
          await createSuperCallFixture(
            header: '// ignore_for_file: must_call_super\n\n',
          ),
        );

        expect(f.invalid, 0);
        expect(
          f.undetectedMutants.map((MutantResult r) => r.mutant.original),
          <String>['super.start();'],
        );
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });

  group('a caller-supplied operators list', () {
    test(
      '[boundary] only the given operators run — not silently falling back '
      'to the full defaultOperators() set',
      () async {
        final Directory dir = await _createFixturePackage();
        addTearDown(() => dir.deleteSync(recursive: true));

        final MutationTestRunner runner = MutationTestRunner(
          testCommand: ProcessCommand('dart', <String>[
            'test',
          ], workingDirectory: dir.path),
          compileCheck: const AnalyzerProcessCheck(
            ProcessCommand('dart', <String>['analyze']),
          ),
          operators: <MutationOperator>[TernarySwap()],
          mutantTimeout: const Duration(seconds: 10),
        );

        final MutationRunReport report = await runner.run(<String>[
          p.join(dir.path, 'lib', 'custom_operators.dart'),
        ]);

        final FileMutationReport f = report.files.single;
        // defaultOperators() would also propose the two relational `<`
        // mutants on this file. Their absence — one mutant total, and it is
        // the ternary swap — is what proves the caller's list was actually
        // used rather than defaultOperators() silently winning.
        expect(f.undetected, 1);
        expect(f.undetectedMutants.single.mutant.operatorName, 'ternary_swap');
      },
    );
  });

  group('a baseline that never finishes', () {
    test(
      '[boundary] aborts with its own reason, distinct from a baseline '
      'that finishes but fails',
      () async {
        final Directory dir = Directory.systemTemp.createTempSync(
          'mutation_test_runner_hang_test_',
        );
        addTearDown(() => dir.deleteSync(recursive: true));
        File(p.join(dir.path, 'pubspec.yaml')).writeAsStringSync('''
name: hang_fixture
environment:
  sdk: ^3.8.0
dev_dependencies:
  test: ^1.25.0
$dartMutantsDevDependency''');
        Directory(p.join(dir.path, 'lib')).createSync();
        Directory(p.join(dir.path, 'test')).createSync();
        File(p.join(dir.path, 'lib', 'target.dart')).writeAsStringSync(
          "String classify(bool isPositive) => isPositive ? 'positive' : "
          "'negative';\n",
        );
        // Hangs unconditionally, on the very first (unmutated) run — unlike
        // hangs.dart above, which only hangs once mutated. That is the
        // distinction this test exists for: an ALREADY-hanging baseline,
        // not a mutant that induces one.
        File(p.join(dir.path, 'test', 'target_test.dart')).writeAsStringSync('''
import 'package:test/test.dart';

void main() {
  test('hangs forever', () {
    // ignore: literal_only_boolean_expressions
    while (true) {}
  });
}
''');
        final ProcessResult pubGet = await Process.run('dart', <String>[
          'pub',
          'get',
        ], workingDirectory: dir.path);
        if (pubGet.exitCode != 0) {
          throw StateError(
            'dart pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}',
          );
        }

        final MutationTestRunner runner = MutationTestRunner(
          testCommand: ProcessCommand('dart', <String>[
            'test',
          ], workingDirectory: dir.path),
          compileCheck: const AnalyzerProcessCheck(
            ProcessCommand('dart', <String>['analyze']),
          ),
          // Far longer than the baseline's own budget, and longer than this
          // test's own timeout: were the baseline still bounded by the
          // mutant floor, this test would time out rather than pass.
          mutantTimeout: const Duration(seconds: 60),
          baselineTimeout: const Duration(seconds: 5),
        );

        final MutationRunReport report = await runner.run(<String>[
          p.join(dir.path, 'lib', 'target.dart'),
        ]);

        expect(report.isAborted, isTrue);
        expect(report.abortKind, AbortKind.baselineTimeout);
        // Kept alongside the kind: a caller may still tell this abort apart by
        // matching these words, until it reads abortKind instead.
        expect(report.abortReason, contains('did not finish'));
        expect(report.abortReason, contains('within the timeout'));
        expect(report.files, isEmpty);
        expect(report.baselineDuration, isNull);
        expect(report.mutantTimeout, isNull);
      },
      timeout: const Timeout(Duration(seconds: 30)),
    );
  });

  group('a slow test file', () {
    // The only test file reaching `pace` sleeps 2s, so its own unmutated run
    // is what each budget below is derived from.
    Future<MutationRunReport> runWith(double factor) async {
      final Directory dir = await _createFixturePackage();
      addTearDown(() => dir.deleteSync(recursive: true));
      File(
        p.join(dir.path, 'lib', 'slow.dart'),
      ).writeAsStringSync("String pace(bool a) => a ? 'fast' : 'slow';\n");
      File(p.join(dir.path, 'test', 'slow_test.dart')).writeAsStringSync('''
import 'package:fixture/slow.dart';
import 'package:test/test.dart';

void main() {
  test('slow but green', () async {
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(pace(true), 'fast');
  });
}
''');
      return MutationTestRunner(
        testCommand: ProcessCommand('dart', <String>[
          'test',
        ], workingDirectory: dir.path),
        compileCheck: _buildRealCheck(dir),
        operators: <MutationOperator>[TernarySwap()],
        mutantTimeout: const Duration(seconds: 1),
        baselineFactor: factor,
        baselineTimeout: const Duration(seconds: 60),
        selectByCoverage: true,
      ).run(<String>[p.join(dir.path, 'lib', 'slow.dart')]);
    }

    test(
      '[decision] a mutant gets that file\'s unmutated run times the factor, '
      'when that is more than the floor',
      () async {
        final MutationRunReport report = await runWith(20);

        expect(report.isAborted, isFalse, reason: report.abortReason);
        final FileMutationReport f = _reportFor(report, 'slow.dart');
        expect(<int>[f.detected, f.timedOut], <int>[1, 0]);
        expect(
          report.stats!.mutants.single.result.timeout,
          greaterThan(const Duration(seconds: 40)),
        );
      },
      timeout: const Timeout(Duration(seconds: 120)),
    );

    test(
      '[decision] with the factor off, the budget is the file\'s unmutated '
      'run plus the floor plus the 5s test timeout — never less than the '
      'file needs unmutated',
      () async {
        final MutationRunReport report = await runWith(0);

        expect(report.isAborted, isFalse, reason: report.abortReason);
        expect(report.mutantTimeout, const Duration(seconds: 1));
        final Duration budget = report.stats!.mutants.single.result.timeout!;
        expect(budget, greaterThan(const Duration(seconds: 8)));
        expect(budget, lessThan(const Duration(seconds: 15)));
        expect(_reportFor(report, 'slow.dart').detected, 1);
      },
      timeout: const Timeout(Duration(seconds: 120)),
    );
  });

  group('the baseline factor', () {
    test(
      '[error] a negative, NaN or infinite factor is refused at construction',
      () {
        for (final double bad in <double>[
          -1,
          double.nan,
          double.infinity,
        ]) {
          expect(
            () => MutationTestRunner(
              testCommand: const ProcessCommand('true', <String>[]),
              compileCheck: const AnalyzerProcessCheck(
                ProcessCommand('true', <String>[]),
              ),
              baselineFactor: bad,
            ),
            throwsArgumentError,
            reason: '$bad',
          );
        }
      },
    );

    test(
      '[boundary] the baseline gets 5 minutes unless told otherwise, '
      'whatever the mutant floor, and the floor is 5s',
      () {
        final MutationTestRunner runner = MutationTestRunner(
          testCommand: const ProcessCommand('true', <String>[]),
          compileCheck: const AnalyzerProcessCheck(
            ProcessCommand('true', <String>[]),
          ),
          mutantTimeout: const Duration(seconds: 7),
        );
        final MutationTestRunner defaults = MutationTestRunner(
          testCommand: const ProcessCommand('true', <String>[]),
          compileCheck: const AnalyzerProcessCheck(
            ProcessCommand('true', <String>[]),
          ),
        );

        expect(runner.baselineTimeout, const Duration(minutes: 5));
        expect(defaults.mutantTimeout, const Duration(seconds: 5));
        expect(defaults.testTimeout, const Duration(seconds: 5));
      },
    );
  });

  group('maxRunTime', () {
    // Four mutants whose test is cheap unmodified and slow once mutated: only
    // the pace the run actually holds can say it will not fit.
    const int mutants = 4;
    late Directory dir;
    late Directory temps;

    setUpAll(() async {
      dir = await _createFixturePackage();
      temps = Directory.systemTemp.createTempSync('runner_temps_');
      final StringBuffer lib = StringBuffer();
      final StringBuffer checks = StringBuffer();
      for (int i = 0; i < mutants; i++) {
        lib.writeln("String pick$i(bool a) => a ? 'y$i' : 'n$i';");
        // Each mutant's own run sleeps; the unmodified suite does not. `sleep`, not
        // `Future.delayed`: the cost has to land in the test process's wall
        // time whatever the runner does with the isolate.
        checks.writeln(
          "  if (pick$i(true) != 'y$i') sleep(const Duration(seconds: 90));",
        );
      }
      File(p.join(dir.path, 'lib', 'slow.dart')).writeAsStringSync('$lib');
      File(p.join(dir.path, 'test', 'slow_test.dart')).writeAsStringSync('''
import 'dart:io';

import 'package:fixture/slow.dart';
import 'package:test/test.dart';

void main() {
  test('every pick', () {
$checks
    expect(pick0(true), 'y0');
  });
}
''');
    });

    tearDownAll(() {
      dir.deleteSync(recursive: true);
      temps.deleteSync(recursive: true);
    });

    Future<MutationRunReport> runWith(RunBudget budget) => MutationTestRunner(
      testCommand: ProcessCommand('dart', <String>[
        'test',
      ], workingDirectory: dir.path),
      compileCheck: _buildRealCheck(dir),
      operators: <MutationOperator>[TernarySwap()],
      mutantTimeout: const Duration(seconds: 180),
      baselineTimeout: const Duration(seconds: 180),
      runBudget: budget,
      tempSpace: TempSpace(root: temps),
    ).run(<String>[p.join(dir.path, 'lib', 'slow.dart')]);

    test(
      '[decision] a run the measured pace says will not fit stops between '
      'mutants, scores none of them, and leaves the file as it was',
      () async {
        final File target = File(p.join(dir.path, 'lib', 'slow.dart'));
        final String source = target.readAsStringSync();

        // The limit is a minute, and the first mutant alone sleeps past it.
        // Trusting the pace after one mutant keeps the test to that one
        // sleep; `RunBudget`'s own tests cover what the shipped threshold
        // does.
        final MutationRunReport report = await runWith(
          const RunBudget(Duration(minutes: 1), paceAfterPerWorker: 1),
        );

        expect(report.abortKind, AbortKind.overBudget);
        expect(report.abortReason, contains('at the pace of its first'));
        expect(report.files, isEmpty);
        expect(target.readAsStringSync(), source);
        // Stopped short: fewer mutants ran than the plan held, and the ones
        // that did are in the statistics rather than in a score.
        expect(report.stats!.mutants, hasLength(lessThan(mutants)));
        expect(report.stats!.mutants, isNotEmpty);
      },
      timeout: const Timeout(Duration(seconds: 300)),
    );
  }, timeout: const Timeout(Duration(seconds: 600)));
}

/// A real in-process check over [dir], closed when the current test ends.
InProcessAnalyzerCheck _buildRealCheck(Directory dir) {
  final InProcessAnalyzerCheck check = InProcessAnalyzerCheck(<String>[
    dir.path,
  ]);
  addTearDown(check.close);
  return check;
}

/// Rejects every file in [rejected] and defers to [inner] for the rest,
/// recording each question as (path, the content it was asked about).
class _RecordingCheck implements SourceCompileCheck {
  _RecordingCheck(this.inner, {this.rejected = const <String>{}});

  final SourceCompileCheck inner;
  final Set<String> rejected;
  final List<(String, String)> asked = <(String, String)>[];

  @override
  Future<bool> compiles(String filePath) async {
    asked.add((filePath, File(filePath).readAsStringSync()));
    if (rejected.contains(filePath)) {
      return false;
    }
    return inner.compiles(filePath);
  }

  @override
  Future<bool> compilesSource(String filePath, String source) async {
    asked.add((filePath, source));
    if (rejected.contains(filePath)) {
      return false;
    }
    return inner.compilesSource(filePath, source);
  }

  @override
  Future<void> close() async {}
}
