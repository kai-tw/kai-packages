import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:dart_lints/src/lint_rule_base.dart';
import 'package:dart_lints/src/rules/core/avoid_record_types.dart';
import 'package:test/test.dart';

List<LintViolation> _runLint(String source) {
  final ParseStringResult result = parseString(
    content: source,
    throwIfDiagnostics: false,
  );
  final LintVisitor visitor = AvoidRecordTypes().createVisitor(
    'lib/a.dart',
    result.lineInfo,
    source,
  );
  result.unit.accept(visitor);
  return visitor.violations;
}

void main() {
  group('a record in a public signature is reported, named or not', () {
    test('return type of a public top-level function', () {
      expect(
        _runLint('({int a, int b}) count() => (a: 1, b: 2);'),
        hasLength(1),
      );
    });

    test('parameter of a public method on a public class', () {
      expect(
        _runLint('class A { void take(({int a}) r) {} }'),
        hasLength(1),
      );
    });

    test('a public constructor parameter', () {
      expect(_runLint('class A { A(({int a}) r); }'), hasLength(1));
    });

    test('a public field and a public top-level variable', () {
      expect(_runLint('class A { ({int a})? r; }'), hasLength(1));
      expect(_runLint('({int a})? r;'), hasLength(1));
    });

    test('a public typedef', () {
      expect(_runLint('typedef Pair = ({int a, int b});'), hasLength(1));
    });

    test('nested in a generic type', () {
      expect(_runLint('List<({int a})> all() => [];'), hasLength(1));
    });

    test('one report for a record nested in a record', () {
      expect(_runLint('({(int, int) p}) f() => throw 0;'), hasLength(1));
    });

    test('the message asks for a class', () {
      expect(
        _runLint('({int a}) f() => (a: 1);').single.message,
        contains('Declare a class'),
      );
    });
  });

  group('outside a public signature, named fields pass', () {
    test('a private function, method or field', () {
      expect(_runLint('({int a, int b}) _f() => (a: 1, b: 2);'), isEmpty);
      expect(_runLint('class A { ({int a}) _g() => (a: 1); }'), isEmpty);
      expect(_runLint('class A { ({int a})? _r; }'), isEmpty);
    });

    test('a public method on a private class', () {
      expect(_runLint('class _A { ({int a}) g() => (a: 1); }'), isEmpty);
    });

    test('a local variable and a closure in a public function', () {
      expect(
        _runLint('''
int f() {
  final ({int a, int b}) r = (a: 1, b: 2);
  final g = (({int a}) x) => x.a;
  return r.a + g((a: 1));
}
'''),
        isEmpty,
      );
    });

    test('a local function in a public function', () {
      expect(
        _runLint('int f() { ({int a}) g() => (a: 1); return g().a; }'),
        isEmpty,
      );
    });

    test('a single positional field', () {
      expect(_runLint('(int,) _f() => (1,);'), isEmpty);
    });

    test('record literals and patterns are not type annotations', () {
      expect(
        _runLint('''
int _f(int a, int b) {
  final (x, y) = (a, b);
  return switch ((x, y)) { (0, _) => 0, _ => 1 };
}
'''),
        isEmpty,
      );
    });
  });

  group('two or more positional fields are reported anywhere', () {
    test('in a private function', () {
      expect(
        _runLint('(int, int) _f() => (1, 2);').single.message,
        contains('Name the fields'),
      );
    });

    test('in a local variable', () {
      expect(
        _runLint('int f() { final (int, String) r = (1, ""); return r.\$1; }'),
        hasLength(1),
      );
    });

    test('nested inside a named record', () {
      expect(_runLint('({(int, int) p}) _f() => throw 0;'), hasLength(1));
    });
  });
}
