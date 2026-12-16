import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:dart_lints/src/lint_rule_base.dart';
import 'package:dart_lints/src/rules/core/avoid_top_level_identifiers.dart';
import 'package:test/test.dart';

List<LintViolation> _runLint(
  String source, {
  String path = 'lib/features/foo/foo_service.dart',
  List<String>? exemptFiles,
  List<String>? exemptAnnotations,
  List<String>? exemptTypeSuffixes,
}) {
  final ParseStringResult result = parseString(
    content: source,
    throwIfDiagnostics: false,
  );
  final AvoidTopLevelIdentifiers rule = AvoidTopLevelIdentifiers(
    exemptFiles: exemptFiles,
    exemptAnnotations: exemptAnnotations,
    exemptTypeSuffixes: exemptTypeSuffixes,
  );
  final LintVisitor visitor = rule.createVisitor(path, result.lineInfo, source);
  result.unit.accept(visitor);
  return visitor.violations;
}

void main() {
  group('mutable global state is reported', () {
    test('a top-level var', () {
      expect(_runLint('var count = 0;'), hasLength(1));
    });

    test('a typed top-level variable', () {
      expect(_runLint('int count = 0;'), hasLength(1));
    });

    test('a late top-level variable', () {
      expect(_runLint('late String name;'), hasLength(1));
    });

    test('each variable of one declaration', () {
      expect(_runLint('int a = 0, b = 1;'), hasLength(2));
    });

    test('a static field of a class, mixin, enum and extension', () {
      expect(_runLint('class A { static int n = 0; }'), hasLength(1));
      expect(_runLint('mixin M { static int n = 0; }'), hasLength(1));
      expect(
        _runLint('enum E { a; static int n = 0; }'),
        hasLength(1),
      );
      expect(
        _runLint('extension X on int { static int n = 0; }'),
        hasLength(1),
      );
    });

    test('a private one is global state all the same', () {
      expect(_runLint('int _count = 0;'), hasLength(1));
      expect(_runLint('class A { static A? _instance; }'), hasLength(1));
    });

    test('the message names the variable', () {
      expect(
        _runLint('class Session { static String? user; }').single.message,
        contains("'user'"),
      );
    });
  });

  group('everything else passes', () {
    test('a top-level function', () {
      expect(_runLint('int add(int a, int b) => a + b;'), isEmpty);
    });

    test('top-level const and final', () {
      expect(_runLint('const int limit = 3;'), isEmpty);
      expect(_runLint('final List<int> primes = <int>[2, 3];'), isEmpty);
      expect(_runLint('late final String name;'), isEmpty);
    });

    test('static const and final fields', () {
      expect(
        _runLint('class A { static const int n = 1; static final a = A(); }'),
        isEmpty,
      );
    });

    test('an instance field', () {
      expect(_runLint('class A { int n = 0; }'), isEmpty);
    });

    test('a local variable', () {
      expect(_runLint('void f() { var n = 0; n++; }'), isEmpty);
    });
  });

  group('exemptions', () {
    test('exemptFiles matches on a path suffix', () {
      expect(
        _runLint(
          'int n = 0;',
          path: 'lib/core/di/service_locator.dart',
          exemptFiles: <String>['core/di/service_locator.dart'],
        ),
        isEmpty,
      );
      expect(
        _runLint('int n = 0;', exemptFiles: <String>['service_locator.dart']),
        hasLength(1),
      );
    });

    test('exemptAnnotations exempts the declaration that carries it', () {
      const String source = '''
class A {
  @visibleForTesting
  static int seam = 0;
  static int other = 0;
}
''';
      final List<LintViolation> violations = _runLint(
        source,
        exemptAnnotations: <String>['visibleForTesting'],
      );
      expect(violations, hasLength(1));
      expect(violations.single.message, contains("'other'"));
    });

    test('exemptTypeSuffixes matches the declared type, not the name', () {
      expect(
        _runLint(
          'StateProvider<int> counter = make();',
          exemptTypeSuffixes: <String>['Provider'],
        ),
        isEmpty,
      );
      expect(
        _runLint(
          'int countProvider = 1;',
          exemptTypeSuffixes: <String>['Provider'],
        ),
        hasLength(1),
      );
    });

    test('generated and part files', () {
      expect(_runLint('int n = 0;', path: 'lib/a.g.dart'), isEmpty);
      expect(_runLint('int n = 0;', path: 'lib/a.freezed.dart'), isEmpty);
      expect(_runLint('part of "a.dart";\nint n = 0;'), isEmpty);
    });

    test('a test path is not exempted by the rule itself', () {
      // Which paths hold tests is the config's call: disable the rule in the
      // test area.
      expect(
        _runLint('late Directory dir;', path: 'test/foo_test.dart'),
        hasLength(1),
      );
    });
  });
}
