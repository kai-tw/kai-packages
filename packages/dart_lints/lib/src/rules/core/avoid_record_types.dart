import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/source/line_info.dart';

import '../../lint_rule_base.dart';

/// Reports a record type in a public signature, and a record type with two or
/// more positional fields anywhere.
///
/// A record is a good fit for a short-lived result that one file builds and
/// takes apart again. It is a poor fit for a public API: it has no class to
/// hang a doc comment, an invariant or a method on, and once callers depend on
/// it, turning it into a class is a breaking change. And `(int, int)` does not
/// say which `int` is which, so the two are easy to swap: named fields say it.
///
/// **A public signature** is the parameter and return types of a public
/// top-level function, a public method or constructor of a public type, the
/// type of a public field or top-level variable, and a public typedef,
/// including a record nested in one, such as `List<(int, int)>`.
///
/// Not reported: a record with named fields, or with one positional field,
/// anywhere else (a private function, a local variable, a closure); and record
/// literals and patterns, which are not type annotations.
///
/// **Bad:**
/// ```dart
/// (int, int) countBooks() => (read, total);
/// ```
///
/// **Good — a class at the public boundary, named fields inside a file:**
/// ```dart
/// BookCount countBooks() => BookCount(read: read, total: total);
///
/// ({int read, int total}) _tally() => (read: read, total: total);
/// ```
class AvoidRecordTypes extends LintRule {
  @override
  String get name => 'avoid_record_types';

  @override
  String get description =>
      'Avoid a record type in a public signature, and a record with two or '
      'more positional fields anywhere. Use a class at a public boundary and '
      'named fields inside a file.';

  @override
  LintVisitor createVisitor(
    String filePath,
    LineInfo lineInfo,
    String source,
  ) => _Visitor(filePath, lineInfo, source);
}

class _Visitor extends LintVisitor {
  _Visitor(super.filePath, super.lineInfo, super.source);

  @override
  void visitRecordTypeAnnotation(RecordTypeAnnotation node) {
    // An outer record already reported covers any record nested in it.
    if (node.parent?.thisOrAncestorOfType<RecordTypeAnnotation>() == null) {
      _check(node);
    }
    super.visitRecordTypeAnnotation(node);
  }

  void _check(RecordTypeAnnotation node) {
    if (_isInPublicSignature(node)) {
      report(
        ruleName: 'avoid_record_types',
        message:
            'Record type in a public signature. Declare a class: a record '
            'has no place for a doc comment or an invariant, and changing it '
            'to a class later breaks every caller.',
        offset: node.offset,
      );
      return;
    }
    if (_hasPositionalFields(node)) {
      report(
        ruleName: 'avoid_record_types',
        message:
            'Record with two or more positional fields. Name the fields — '
            '({int read, int total}), not (int, int) — so they cannot be '
            'swapped.',
        offset: node.offset,
      );
    }
  }

  /// Whether [node], or a record nested in it, has two or more positional
  /// fields.
  static bool _hasPositionalFields(RecordTypeAnnotation node) {
    bool found = false;
    node.accept(
      _NestedRecordFinder((RecordTypeAnnotation record) {
        found = found || record.positionalFields.length >= 2;
      }),
    );
    return found;
  }

  /// Whether [node] is part of the signature of a public declaration. A
  /// function body, a closure and a local variable are never part of one.
  static bool _isInPublicSignature(AstNode node) {
    for (AstNode? current = node.parent; current != null;) {
      switch (current) {
        case FunctionBody() || FunctionExpression()
            when current.parent is! FunctionDeclaration:
          return false;
        case FunctionDeclaration(:final Token name):
          return current.parent is CompilationUnit && _isPublic(name);
        case MethodDeclaration(:final Token name):
          return _isPublic(name) && _isOwnerPublic(current);
        case ConstructorDeclaration():
          final Token? ctorName = current.name;
          return (ctorName == null || _isPublic(ctorName)) &&
              _isOwnerPublic(current);
        case FieldDeclaration(:final VariableDeclarationList fields):
          return fields.variables.any(
                (VariableDeclaration v) => _isPublic(v.name),
              ) &&
              _isOwnerPublic(current);
        case TopLevelVariableDeclaration(
          :final VariableDeclarationList variables,
        ):
          return variables.variables.any(
            (VariableDeclaration v) => _isPublic(v.name),
          );
        case GenericTypeAlias(:final Token name):
          return _isPublic(name);
        default:
          current = current.parent;
      }
    }
    return false;
  }

  static bool _isPublic(Token name) => !name.lexeme.startsWith('_');

  /// Whether the type declaring [member] is public. An unnamed extension is
  /// not: nothing outside its library can name it.
  static bool _isOwnerPublic(AstNode member) => switch (member
      .thisOrAncestorOfType<CompilationUnitMember>()) {
    ClassDeclaration(:final ClassNamePart namePart) ||
    EnumDeclaration(:final ClassNamePart namePart) ||
    ExtensionTypeDeclaration(
      :final ClassNamePart namePart,
    ) => _isPublic(namePart.typeName),
    MixinDeclaration(:final Token name) => _isPublic(name),
    ExtensionDeclaration(:final Token? name) => name != null && _isPublic(name),
    _ => true,
  };
}

/// Calls [onRecord] for the visited record type and every one nested in it.
class _NestedRecordFinder extends RecursiveAstVisitor<void> {
  _NestedRecordFinder(this.onRecord);

  final void Function(RecordTypeAnnotation record) onRecord;

  @override
  void visitRecordTypeAnnotation(RecordTypeAnnotation node) {
    onRecord(node);
    super.visitRecordTypeAnnotation(node);
  }
}
