import 'dart:io';

import 'package:dart_lints/dart_lints.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Drives the architecture rules through a real `dart_lints.yaml`: their
/// options hold lists inside maps, which reach a rule as YAML nodes rather
/// than the Dart lists a unit test passes.
void main() {
  test('nested options load from YAML, and the package name comes from '
      'pubspec.yaml', () async {
    final Directory root = Directory.systemTemp.createTempSync(
      'dart_lints_architecture_',
    );
    addTearDown(() => root.deleteSync(recursive: true));

    void write(String path, String content) => File(p.join(root.path, path))
      ..createSync(recursive: true)
      ..writeAsStringSync(content);

    write('pubspec.yaml', 'name: myapp\n');
    write(
      'lib/features/loans/domain/entities/loan.dart',
      "import 'package:myapp/features/members/domain/member.dart';\n"
          'class LoanService {}\n',
    );
    write('dart_lints.yaml', '''
analyzer:
  command: none

enable:
  - require_folder_suffix
  - restrict_file_location
  - restrict_import_targets

areas:
  production:
    paths: ["lib/**"]

options:
  restrict_file_location:
    allowed: ["lib/features/*/domain/*.dart"]
  restrict_import_targets:
    boundaries:
      - from: ["lib/features/*/domain/**"]
        to: ["<capsule>/domain/**"]
  require_folder_suffix:
    folders:
      - paths: "lib/features/*/domain/entities/*.dart"
        suffixes: [Entity]
''');

    final RuleRegistry registry = RuleRegistry();
    final DartLintsConfig config = DartLintsConfigLoader(
      registry,
      const SystemFileSystemProbe(),
    ).load(p.join(root.path, 'dart_lints.yaml'));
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

    expect(
      result.violations.map((LintViolation v) => v.ruleName),
      unorderedEquals(<String>[
        'require_folder_suffix',
        'restrict_file_location',
        'restrict_import_targets',
      ]),
    );
  });
}
