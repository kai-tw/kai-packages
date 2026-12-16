import 'dart:io';

import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:path/path.dart' as p;

import '../../lint_rule_base.dart';

/// Requires every Flutter test file under `test/` to be covered by a
/// `flutter_test_config.dart` that calls `prepareTestProcess()` from
/// `package:test_toolkit`.
///
/// `prepareTestProcess()` kills a test process that goes over its memory
/// limit, and makes it wait for one of the machine's shared test slots, so
/// test runs together never need more memory than the machine has. It only
/// does that for the test files it's wired into, and `flutter test` wires
/// in only the `flutter_test_config.dart` nearest to each test file: one in
/// the file's own directory, or the closest one above it up to the package
/// root. A nearer config that doesn't call `prepareTestProcess()` hides one
/// further up that does.
///
/// **Good:**
/// ```dart
/// // test/flutter_test_config.dart
/// import 'dart:async';
///
/// import 'package:test_toolkit/test_toolkit.dart';
///
/// Future<void> testExecutable(FutureOr<void> Function() testMain) async {
///   await prepareTestProcess();
///   await testMain();
/// }
/// ```
///
/// Only `*_test.dart` files that import `package:flutter_test` and sit under
/// the package's `test/` directory are checked. `integration_test/` runs on a
/// device, where killing the app's process isn't the fix, and `dart test`
/// doesn't read `flutter_test_config.dart` at all.
///
/// It reads the config files from disk, so a test file is checked against
/// the config as it is now, even on a run over that one file.
class RequireTestProcessSetup extends ResolvedLintRule {
  @override
  String get name => 'require_test_process_setup';

  @override
  String get description =>
      'Every Flutter test file under test/ is covered by a '
      'flutter_test_config.dart that calls prepareTestProcess().';

  /// The nearest config for each directory looked at, or `null` for none.
  final Map<String, String?> _configFor = <String, String?>{};

  /// Whether each config read calls `prepareTestProcess()`.
  final Map<String, bool> _prepared = <String, bool>{};

  @override
  ResolvedLintVisitor createResolvedVisitor(
    String filePath,
    ResolvedUnitResult resolvedUnit,
  ) => _Visitor(filePath, resolvedUnit, this);

  /// The `flutter_test_config.dart` that `flutter test` would use for a test
  /// in [directory]: the nearest one at or above it, up to and including
  /// [packageRoot].
  String? findNearestConfig(String directory, String packageRoot) =>
      _configFor.putIfAbsent(directory, () {
        final String candidate = p.join(directory, _configName);
        if (File(candidate).existsSync()) {
          return candidate;
        }
        if (p.equals(directory, packageRoot)) {
          return null;
        }
        return findNearestConfig(p.dirname(directory), packageRoot);
      });

  /// Whether the config at [path] imports `package:test_toolkit` and
  /// calls `prepareTestProcess()` in its `testExecutable`.
  bool isPrepared(String path) => _prepared.putIfAbsent(path, () {
    final ParseStringResult parsed = parseString(
      content: File(path).readAsStringSync(),
      path: path,
      throwIfDiagnostics: false,
    );
    final CompilationUnit unit = parsed.unit;
    final bool imported = unit.directives.whereType<ImportDirective>().any(
      (ImportDirective d) =>
          d.uri.stringValue?.startsWith('package:test_toolkit/') ?? false,
    );
    if (!imported) {
      return false;
    }
    for (final FunctionDeclaration function
        in unit.declarations.whereType<FunctionDeclaration>()) {
      if (function.name.lexeme != 'testExecutable') {
        continue;
      }
      final _PrepareCall finder = _PrepareCall();
      function.accept(finder);
      return finder.found;
    }
    return false;
  });

  static const String _configName = 'flutter_test_config.dart';
}

class _Visitor extends ResolvedLintVisitor {
  _Visitor(super.filePath, super.resolvedUnit, this.rule);

  final RequireTestProcessSetup rule;

  @override
  void visitCompilationUnit(CompilationUnit node) {
    final String path = resolvedUnit.path;
    if (!path.endsWith('_test.dart')) {
      return;
    }
    final ImportDirective? flutterTest = node.directives
        .whereType<ImportDirective>()
        .where(
          (ImportDirective d) =>
              d.uri.stringValue?.startsWith('package:flutter_test/') ?? false,
        )
        .firstOrNull;
    if (flutterTest == null) {
      return;
    }
    final String? packageRoot = _findPackageRoot(p.dirname(path));
    if (packageRoot == null || !p.isWithin(p.join(packageRoot, 'test'), path)) {
      return;
    }
    final String? config = rule.findNearestConfig(p.dirname(path), packageRoot);
    if (config == null) {
      report(
        ruleName: rule.name,
        message:
            'No flutter_test_config.dart covers this test file, so nothing '
            'limits its memory or makes it wait its turn. Add '
            'test/flutter_test_config.dart with a testExecutable that calls '
            "prepareTestProcess() from 'package:test_toolkit' before "
            'testMain().',
        offset: flutterTest.offset,
      );
    } else if (!rule.isPrepared(config)) {
      report(
        ruleName: rule.name,
        message:
            '${p.relative(config, from: packageRoot)} is the config '
            "flutter test uses for this file, and it doesn't call "
            "prepareTestProcess() from 'package:test_toolkit' in its "
            "testExecutable, so nothing limits this test's memory or makes "
            'it wait its turn.',
        offset: flutterTest.offset,
      );
    }
  }

  /// The nearest directory at or above [directory] with a `pubspec.yaml`.
  static String? _findPackageRoot(String directory) {
    String current = directory;
    while (!File(p.join(current, 'pubspec.yaml')).existsSync()) {
      final String parent = p.dirname(current);
      if (parent == current) {
        return null;
      }
      current = parent;
    }
    return current;
  }
}

/// Finds a `prepareTestProcess(...)` call, with or without an import prefix.
class _PrepareCall extends RecursiveAstVisitor<void> {
  bool found = false;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name == 'prepareTestProcess') {
      found = true;
    }
    super.visitMethodInvocation(node);
  }
}
