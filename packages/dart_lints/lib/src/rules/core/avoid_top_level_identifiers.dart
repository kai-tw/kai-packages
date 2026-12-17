import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/source/line_info.dart';

import '../../lint_rule_base.dart';

/// Reports mutable global state: a top-level variable, or a `static` field,
/// that is neither `final` nor `const`.
///
/// Any file can read and reassign such a variable without declaring that it
/// depends on it, so who changed it, and when, cannot be learned from the code
/// that reads it. A `static` field that can be reassigned is the same global
/// under a class's name, so it is reported too.
///
/// Not reported: top-level functions, `const` and `final` declarations
/// (`late final` included), instance fields, and local variables. A `final`
/// that holds a mutable object, such as a list, is not detected.
///
/// Exempt:
/// - Anything named in the `exemptFiles` option.
/// - A declaration carrying an annotation named in `exemptAnnotations`, or a
///   top-level variable whose type ends in one of `exemptTypeSuffixes`.
/// - Generated code (`*.freezed.dart`, `*.g.dart`, `generated/`) and
///   `part of` files.
///
/// Test files are **not** exempted here: a test's `late` set-up variable is a
/// top-level mutable variable. Which paths hold tests is something the config
/// already declares as an area, so a project disables this rule in its test
/// area instead.
///
/// **Bad:**
/// ```dart
/// int retryCount = 0;
///
/// class Session {
///   static User? current;
/// }
/// ```
///
/// **Good — the state has an owner that is passed to whoever needs it:**
/// ```dart
/// class RetryPolicy {
///   int retryCount = 0;
/// }
/// ```
class AvoidTopLevelIdentifiers extends LintRule {
  AvoidTopLevelIdentifiers({
    List<String>? exemptFiles,
    List<String>? exemptAnnotations,
    List<String>? exemptTypeSuffixes,
  }) : exemptFiles = exemptFiles ?? const <String>[],
       exemptAnnotations = exemptAnnotations ?? const <String>[],
       exemptTypeSuffixes = exemptTypeSuffixes ?? const <String>[];

  /// Files whose global state is by design — a wiring container, a
  /// service-locator home. Named per project because the file names are.
  final List<String> exemptFiles;

  /// Annotations marking a declaration that has to stay reassignable, such as
  /// a test seam (`visibleForTesting`).
  final List<String> exemptAnnotations;

  /// Type-name suffixes marking a top-level variable a framework requires.
  final List<String> exemptTypeSuffixes;

  @override
  String get name => 'avoid_top_level_identifiers';

  @override
  String get description =>
      'Avoid mutable global state: a top-level variable or a static field '
      'that is neither final nor const. Give the state an owner instead.';

  @override
  LintVisitor createVisitor(
    String filePath,
    LineInfo lineInfo,
    String source,
  ) => _Visitor(
    filePath,
    lineInfo,
    source,
    exemptFiles,
    exemptAnnotations,
    exemptTypeSuffixes,
  );
}

class _Visitor extends LintVisitor {
  _Visitor(
    super.filePath,
    super.lineInfo,
    super.source,
    this.exemptFiles,
    this.exemptAnnotations,
    this.exemptTypeSuffixes,
  );

  final List<String> exemptFiles;
  final List<String> exemptAnnotations;
  final List<String> exemptTypeSuffixes;

  bool _hasExemptAnnotation(NodeList<Annotation> metadata) => metadata.any(
    (Annotation annotation) => exemptAnnotations.contains(annotation.name.name),
  );

  bool _hasExemptType(VariableDeclarationList variables) {
    final TypeAnnotation? type = variables.type;
    return type is NamedType &&
        exemptTypeSuffixes.any(type.name.lexeme.endsWith);
  }

  bool _isExemptFile(CompilationUnit unit) {
    if (exemptFiles.any(filePath.endsWith)) {
      return true;
    }
    if (filePath.endsWith('.freezed.dart') ||
        filePath.endsWith('.g.dart') ||
        filePath.contains('/generated/')) {
      return true;
    }
    return unit.directives.any((Directive d) => d is PartOfDirective);
  }

  static bool _isMutable(VariableDeclarationList variables) =>
      !variables.isFinal && !variables.isConst;

  @override
  void visitCompilationUnit(CompilationUnit node) {
    if (_isExemptFile(node)) {
      return;
    }
    super.visitCompilationUnit(node);
  }

  @override
  void visitTopLevelVariableDeclaration(TopLevelVariableDeclaration node) {
    final VariableDeclarationList variables = node.variables;
    if (_isMutable(variables) &&
        !_hasExemptAnnotation(node.metadata) &&
        !_hasExemptType(variables)) {
      for (final VariableDeclaration v in variables.variables) {
        report(
          ruleName: 'avoid_top_level_identifiers',
          message:
              "Top-level variable '${v.name.lexeme}' is mutable global "
              'state. Make it final or const, or give the state an owner '
              'that is passed to whoever needs it.',
          offset: v.name.offset,
        );
      }
    }
    super.visitTopLevelVariableDeclaration(node);
  }

  @override
  void visitFieldDeclaration(FieldDeclaration node) {
    if (node.isStatic &&
        _isMutable(node.fields) &&
        !_hasExemptAnnotation(node.metadata)) {
      for (final VariableDeclaration v in node.fields.variables) {
        report(
          ruleName: 'avoid_top_level_identifiers',
          message:
              "Static field '${v.name.lexeme}' is mutable global state. "
              'Make it final or const, or make it an instance field of an '
              'object that is passed to whoever needs it.',
          offset: v.name.offset,
        );
      }
    }
    super.visitFieldDeclaration(node);
  }
}
