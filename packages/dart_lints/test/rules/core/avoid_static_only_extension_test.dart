import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:dart_lints/src/lint_rule_base.dart';
import 'package:dart_lints/src/rules/core/avoid_static_only_extension.dart';
import 'package:test/test.dart';

/// Parses [source] syntactically and runs the rule's visitor over it.
List<LintViolation> _runLint(String source) {
  final ParseStringResult result = parseString(
    content: source,
    throwIfDiagnostics: false,
  );
  final LintVisitor visitor = AvoidStaticOnlyExtension().createVisitor(
    'lib/foo.dart',
    result.lineInfo,
    source,
  );
  result.unit.accept(visitor);
  return visitor.violations;
}

void main() {
  group('static-only extensions are flagged', () {
    test(
      '[boundary] one static method — the static-only class rewritten as an '
      'extension to get past avoid_static_only_class',
      () {
        final List<LintViolation> violations = _runLint('''
extension LocaleUtils on String {
  static String normalize(String tag) => tag.toLowerCase();
}
''');
        expect(violations, hasLength(1));
        expect(violations.single.ruleName, 'avoid_static_only_extension');
        expect(violations.single.message, contains("'LocaleUtils'"));
        expect(violations.single.line, 1);
        expect(violations.single.column, 11);
      },
    );

    test('[partition] only static constants', () {
      expect(
        _runLint("extension Keys on Object { static const a = 'a'; }"),
        hasLength(1),
      );
    });

    test('[partition] a static getter counts as a static member', () {
      expect(
        _runLint('extension X on int { static int get a => 1; }'),
        hasLength(1),
      );
    });

    test('[partition] static fields and methods together', () {
      expect(
        _runLint(
          'extension X on int { static const a = 1; static int b() => a; }',
        ),
        hasLength(1),
      );
    });

    test(
      '[boundary] an unnamed extension is reported at its keyword — its '
      'statics cannot even be called',
      () {
        final List<LintViolation> violations = _runLint(
          'extension on int { static void a() {} }',
        );
        expect(violations, hasLength(1));
        expect(violations.single.message, contains('unnamed extension'));
        expect(violations.single.column, 1);
      },
    );

    test('[partition] a generic extension', () {
      expect(
        _runLint('extension X<T> on List<T> { static void a() {} }'),
        hasLength(1),
      );
    });

    test(
      '[error-guessing] two static-only extensions in one file both report',
      () {
        expect(
          _runLint(
            'extension X on int { static void a() {} }\n'
            'extension Y on int { static void b() {} }',
          ),
          hasLength(2),
        );
      },
    );
  });

  group('extensions that are not this antipattern are left alone', () {
    test(
      '[boundary] a static constant beside the instance member that reads '
      'it',
      () {
        expect(
          _runLint('''
extension Truncation on String {
  static const ellipsis = '…';
  String truncate(int max) =>
      length <= max ? this : '\${substring(0, max)}\$ellipsis';
}
'''),
          isEmpty,
        );
      },
    );

    test('[partition] every member is an instance member', () {
      expect(_runLint('extension X on int { int get a => this; }'), isEmpty);
    });

    test('[partition] an instance operator among statics', () {
      expect(
        _runLint(
          'extension X on int { static void a() {} int operator ~() => 0; }',
        ),
        isEmpty,
      );
    });

    test('[partition] an instance setter among statics', () {
      expect(
        _runLint(
          'extension X on int { static void a() {} set b(int v) {} }',
        ),
        isEmpty,
      );
    });

    test('[partition] an empty extension — nothing to move anywhere', () {
      expect(_runLint('extension X on int {}'), isEmpty);
    });

    test(
      '[boundary] an extension type is a type of its own, not a namespace',
      () {
        expect(
          _runLint(
            'extension type Id(int value) { static Id zero() => '
            'Id(0); }',
          ),
          isEmpty,
        );
      },
    );

    test(
      '[boundary] a static-only class is avoid_static_only_class’s, not '
      'this rule’s',
      () {
        expect(_runLint('class X { X._(); static void a() {} }'), isEmpty);
      },
    );
  });
}
