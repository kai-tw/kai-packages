import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/source/line_info.dart';

import '../../lint_rule_base.dart';
import '../core/declared_type_name.dart';

/// Requires a public type in a feature to start with the feature's name.
///
/// The name is the feature folder's, in upper camel case: a type under
/// `lib/features/gift_card/` starts with `GiftCard`. There is no option for a
/// shorter name. A project that wants one renames the folder, so the folder
/// and the types can't disagree.
///
/// **Bad:** `class CardBalance` in `lib/features/gift_card/`
///
/// **Good:** `class GiftCardBalance`
class RequireFeaturePrefix extends LintRule {
  RequireFeaturePrefix({List<String>? featureRoots})
    : featureRoots = featureRoots ?? const <String>['lib/features'];

  /// The folders whose sub-folders are features.
  final List<String> featureRoots;

  @override
  String get name => 'require_feature_prefix';

  @override
  String get description =>
      "A public type in a feature starts with the feature folder's name.";

  @override
  LintVisitor createVisitor(
    String filePath,
    LineInfo lineInfo,
    String source,
  ) => _Visitor(filePath, lineInfo, source, _findPrefix(filePath));

  /// The feature [path] is in, as a type-name prefix, or null when it is in
  /// none.
  String? _findPrefix(String path) {
    for (final String root in featureRoots) {
      if (!path.startsWith('$root/')) {
        continue;
      }
      final List<String> segments = path.substring(root.length + 1).split('/');
      if (segments.length > 1) {
        return segments.first.split('_').map(_capitalize).join();
      }
    }
    return null;
  }

  String _capitalize(String word) =>
      word.isEmpty ? word : word[0].toUpperCase() + word.substring(1);
}

class _Visitor extends LintVisitor {
  _Visitor(super.filePath, super.lineInfo, super.source, this.prefix);

  final String? prefix;

  @override
  void visitCompilationUnit(CompilationUnit node) {
    final String? expected = prefix;
    if (expected == null) {
      return;
    }
    // `Task` starts `TaskCard`, not `Taskbar`: the next word has to begin.
    final RegExp pattern = RegExp('^${RegExp.escape(expected)}(?![a-z])');
    for (final CompilationUnitMember member in node.declarations) {
      final Token? token = const DeclaredTypeName().read(member);
      if (token == null ||
          token.lexeme.startsWith('_') ||
          pattern.hasMatch(token.lexeme)) {
        continue;
      }
      report(
        ruleName: 'require_feature_prefix',
        message:
            "${token.lexeme} must start with $expected, its feature folder's "
            'name.',
        offset: token.offset,
      );
    }
  }
}
