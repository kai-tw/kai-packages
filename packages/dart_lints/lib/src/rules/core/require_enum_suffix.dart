import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/source/line_info.dart';

import '../../lint_rule_base.dart';

/// Requires a public enum's name to end in one word, `Enum` by default.
///
/// Opt-in: it is a house style, and most Dart code names an enum for what its
/// values are.
///
/// **Bad:** `enum LoanStatus { open, closed }`
///
/// **Good:** `enum LoanStatusEnum { open, closed }`
class RequireEnumSuffix extends LintRule {
  RequireEnumSuffix({String? suffix}) : suffix = suffix ?? 'Enum';

  final String suffix;

  @override
  String get name => 'require_enum_suffix';

  @override
  String get description => 'A public enum ends in $suffix.';

  @override
  LintVisitor createVisitor(
    String filePath,
    LineInfo lineInfo,
    String source,
  ) => _Visitor(filePath, lineInfo, source, suffix);
}

class _Visitor extends LintVisitor {
  _Visitor(super.filePath, super.lineInfo, super.source, this.suffix);

  final String suffix;

  @override
  void visitEnumDeclaration(EnumDeclaration node) {
    final String name = node.namePart.typeName.lexeme;
    if (!name.startsWith('_') && !name.endsWith(suffix)) {
      report(
        ruleName: 'require_enum_suffix',
        message: '$name is an enum, so its name ends in $suffix.',
        offset: node.namePart.typeName.offset,
      );
    }
    super.visitEnumDeclaration(node);
  }
}
