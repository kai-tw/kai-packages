import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/source/line_info.dart';

import '../../lint_rule_base.dart';
import '../core/declared_type_name.dart';
import 'folder_suffixes.dart';

/// Ties a folder to the words its classes end in, in both directions.
///
/// - A public class in a listed folder ends in one of the folder's suffixes.
/// - A public class ending in a listed suffix sits in a folder that lists it.
///   Without this half a `LoanService` written outside `services/` passes.
///
/// The first of [folders] whose `paths` match the file is the one that counts.
/// Enums are not checked: `require_enum_suffix` names them. Neither are
/// private classes, which no other file sees.
///
/// ```yaml
/// require_folder_suffix:
///   folders:
///     - paths: lib/features/*/domain/services/*.dart
///       suffixes: Service
/// ```
class RequireFolderSuffix extends LintRule {
  RequireFolderSuffix({required this.folders});

  final List<FolderSuffixes> folders;

  @override
  String get name => 'require_folder_suffix';

  @override
  String get description =>
      'A class ends in the suffix of its folder, and sits in the folder of '
      'its suffix.';

  @override
  LintVisitor createVisitor(
    String filePath,
    LineInfo lineInfo,
    String source,
  ) => _Visitor(filePath, lineInfo, source, this);
}

class _Visitor extends LintVisitor {
  _Visitor(super.filePath, super.lineInfo, super.source, this.rule)
    : _folder = rule.folders
          .where((FolderSuffixes f) => f.paths.matches(filePath))
          .firstOrNull;

  final RequireFolderSuffix rule;

  /// The entry covering this file, or null when its folder is not listed.
  final FolderSuffixes? _folder;

  @override
  void visitCompilationUnit(CompilationUnit node) {
    for (final CompilationUnitMember member in node.declarations) {
      final Token? token = member is EnumDeclaration
          ? null
          : const DeclaredTypeName().read(member);
      if (token == null || token.lexeme.startsWith('_')) {
        continue;
      }
      final String? problem = _findProblem(token.lexeme);
      if (problem != null) {
        report(
          ruleName: 'require_folder_suffix',
          message: problem,
          offset: token.offset,
        );
      }
    }
  }

  String? _findProblem(String className) {
    final FolderSuffixes? folder = _folder;
    if (folder != null) {
      return folder.accepts(className)
          ? null
          : '$className must end in ${folder.suffixes.join(' or ')}, like '
                'every class in this folder.';
    }
    final String? suffix = rule.folders
        .expand((FolderSuffixes f) => f.suffixes)
        .where(className.endsWith)
        .firstOrNull;
    return suffix == null
        ? null
        : '$className ends in $suffix, so it belongs in the folder '
              'require_folder_suffix lists for $suffix.';
  }
}
