import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/file_system/file_system.dart';
import 'package:path/path.dart' as p;

import '../../lint_rule_base.dart';

/// Requires the test tree to have the source tree's shape.
///
/// `test/loans/loan_test.dart` tests `lib/loans/loan.dart`. A file with more
/// than one test file adds words after its own name: `loan_renewal_test.dart`
/// passes beside `loan.dart` too.
///
/// A file under [testRoot] that is not a test is reported as well, unless it
/// is in one of [helperFolders], the one place for code tests share.
/// `flutter_test_config.dart` is left alone: `flutter test` looks it up by
/// name in the folder it applies to.
class RequireMirroredTest extends ResolvedLintRule {
  RequireMirroredTest({
    String? sourceRoot,
    String? testRoot,
    List<String>? helperFolders,
  }) : sourceRoot = sourceRoot ?? 'lib',
       testRoot = testRoot ?? 'test',
       helperFolders = helperFolders ?? const <String>['test/helpers'];

  final String sourceRoot;
  final String testRoot;
  final List<String> helperFolders;

  @override
  String get name => 'require_mirrored_test';

  @override
  String get description =>
      'A test file sits at the path of the file it tests.';

  @override
  ResolvedLintVisitor createResolvedVisitor(
    String filePath,
    ResolvedUnitResult resolvedUnit,
  ) => _Visitor(filePath, resolvedUnit, this);
}

class _Visitor extends ResolvedLintVisitor {
  _Visitor(super.filePath, super.resolvedUnit, this.rule);

  static const String _testEnding = '_test.dart';

  final RequireMirroredTest rule;

  @override
  void visitCompilationUnit(CompilationUnit node) {
    final String? problem = _findProblem();
    if (problem != null) {
      report(ruleName: 'require_mirrored_test', message: problem, offset: 0);
    }
  }

  String? _findProblem() {
    final String fileName = p.posix.basename(filePath);
    if (!p.posix.isWithin(rule.testRoot, filePath) ||
        fileName == 'flutter_test_config.dart' ||
        rule.helperFolders.any(
          (String folder) => p.posix.isWithin(folder, filePath),
        )) {
      return null;
    }
    if (!fileName.endsWith(_testEnding)) {
      return 'Not a test. Code that tests share goes in '
          '${rule.helperFolders.join(' or ')}.';
    }
    final String folder = p.posix.join(
      rule.sourceRoot,
      p.posix.relative(p.posix.dirname(filePath), from: rule.testRoot),
    );
    return _hasSource(p.posix.normalize(folder), fileName)
        ? null
        : 'No file in ${p.posix.normalize(folder)} has a name this test '
              'starts with. Put a test at the path of the file it tests.';
  }

  /// Whether [folder] holds a file whose name is [testFileName] without its
  /// ending, or its first words.
  bool _hasSource(String folder, String testFileName) {
    final ResourceProvider provider = resolvedUnit.session.resourceProvider;
    final p.Context context = provider.pathContext;
    final String root = resolvedUnit.path.substring(
      0,
      resolvedUnit.path.length - filePath.length,
    );
    final List<String> words = testFileName
        .substring(0, testFileName.length - _testEnding.length)
        .split('_');
    for (int count = words.length; count > 0; count--) {
      final String source = '${words.sublist(0, count).join('_')}.dart';
      final String path = context.joinAll(<String>[
        root,
        ...folder.split('/'),
        source,
      ]);
      if (provider.getFile(path).exists) {
        return true;
      }
    }
    return false;
  }
}
