import 'dart:io';

import 'package:dart_lints/dart_lints.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Severity through the real loader and runner: a rule's own default, a
/// project's `severity:` entry, and what each does to whether the run passes.
void main() {
  // `avoid_while_true` defaults to warning; `avoid_throwing_generic_exception`
  // to error.
  const String fixture = '''
void spin() {
  while (true) {
    break;
  }
}

void boom() {
  throw Exception('nope');
}
''';

  Future<(LintRunResult, String)> runWith(String severityBlock) async {
    final Directory root = Directory.systemTemp.createTempSync(
      'dart_lints_severity_',
    );
    addTearDown(() => root.deleteSync(recursive: true));
    File(p.join(root.path, 'pubspec.yaml')).writeAsStringSync('name: myapp\n');
    Directory(p.join(root.path, 'lib')).createSync();
    File(p.join(root.path, 'lib', 'a.dart')).writeAsStringSync(fixture);
    final String configPath = p.join(root.path, 'dart_lints.yaml');
    File(configPath).writeAsStringSync('''
analyzer:
  command: none

enable: [avoid_while_true, avoid_throwing_generic_exception]
$severityBlock
areas:
  production:
    paths: ["lib/**"]
''');

    final RuleRegistry registry = RuleRegistry();
    final DartLintsConfig config = DartLintsConfigLoader(
      registry,
      const SystemFileSystemProbe(),
    ).load(configPath);
    final StringBuffer sink = StringBuffer();
    final LintRunResult result = await LintRunner(
      config: config,
      registry: registry,
      resolver: AreaResolver(
        config.areas,
        rootDirectory: config.rootDirectory,
      ),
      analyzer: StockAnalyzerRunner(
        const SystemProcessRunner(),
        out: sink,
        err: sink,
      ),
      reporter: ViolationReporter(sink),
    ).run(skipAnalyze: true);
    return (result, sink.toString());
  }

  LintSeverity findSeverity(LintRunResult result, String rule) => result
      .violations
      .singleWhere((LintViolation v) => v.ruleName == rule)
      .severity;

  test('[partition] each rule reports at its own default', () async {
    final (LintRunResult result, String output) = await runWith('');
    expect(findSeverity(result, 'avoid_while_true'), LintSeverity.warning);
    expect(
      findSeverity(result, 'avoid_throwing_generic_exception'),
      LintSeverity.error,
    );
    expect(output, contains('  warning • '));
    expect(output, contains('  error • '));
    expect(result.isClean, isFalse);
  });

  test('[decision] only an error fails the run', () async {
    final (LintRunResult result, _) = await runWith('''
severity:
  avoid_throwing_generic_exception: warning
''');
    expect(result.countAt(LintSeverity.warning), 2);
    expect(result.isClean, isTrue);
  });

  test('[partition] severity: raises a rule as well as lowering it', () async {
    final (LintRunResult result, _) = await runWith('''
severity:
  avoid_while_true: error
  avoid_throwing_generic_exception: info
''');
    expect(findSeverity(result, 'avoid_while_true'), LintSeverity.error);
    expect(
      findSeverity(result, 'avoid_throwing_generic_exception'),
      LintSeverity.info,
    );
    expect(result.isClean, isFalse);
  });

  test('[error] an unknown level is rejected while loading', () async {
    await expectLater(
      runWith('''
severity:
  avoid_while_true: fatal
'''),
      throwsA(
        isA<DartLintsConfigException>().having(
          (DartLintsConfigException e) => e.toString(),
          'message',
          contains('must be info, warning or error'),
        ),
      ),
    );
  });

  test('[error] an unknown rule is rejected while loading', () async {
    await expectLater(
      runWith('''
severity:
  avoid_whiel_true: warning
'''),
      throwsA(isA<DartLintsConfigException>()),
    );
  });

  group('GitHub annotations', () {
    const LintViolation warning = LintViolation(
      ruleName: 'avoid_while_true',
      message: 'Bounded: 50%, really',
      filePath: 'lib/a.dart',
      line: 2,
      column: 3,
      severity: LintSeverity.warning,
    );

    test('[partition] off unless a path prefix is given', () {
      final StringBuffer out = StringBuffer();
      ViolationReporter(out).report(<LintViolation>[warning]);
      expect(out.toString(), isNot(contains('::')));
    });

    test('[partition] one workflow command per violation, escaped', () {
      final StringBuffer out = StringBuffer();
      ViolationReporter(
        out,
        annotationPathPrefix: 'tools/app',
      ).report(<LintViolation>[warning]);
      expect(
        out.toString(),
        contains(
          '::warning file=tools/app/lib/a.dart,line=2,col=3,'
          'title=avoid_while_true::Bounded: 50%25, really',
        ),
      );
    });

    test('[boundary] an info is a notice', () {
      final StringBuffer out = StringBuffer();
      ViolationReporter(
        out,
        annotationPathPrefix: '',
      ).report(<LintViolation>[warning.copyWithSeverity(LintSeverity.info)]);
      expect(out.toString(), contains('::notice file=lib/a.dart,'));
    });
  });
}
