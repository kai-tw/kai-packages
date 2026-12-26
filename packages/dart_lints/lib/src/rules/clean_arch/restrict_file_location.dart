import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/source/line_info.dart';

import '../../lint_rule_base.dart';
import 'path_patterns.dart';

/// Reports a file that sits anywhere the project has not listed.
///
/// An allowlist: a file must match one of [allowed]. A folder nobody listed is
/// reported the first time a file lands in it, which a list of forbidden
/// folders cannot do. [denied] takes places back out of a wide [allowed]
/// pattern.
///
/// ```yaml
/// restrict_file_location:
///   allowed:
///     - lib/main.dart
///     - lib/features/*/domain/{entities,use_cases}/*.dart
/// ```
///
/// `lib/features/loans/domain/entities/loan_entity.dart` passes;
/// `lib/features/loans/domain/helpers/loan_math.dart` is reported.
class RestrictFileLocation extends LintRule {
  RestrictFileLocation({required List<String> allowed, List<String>? denied})
    : allowed = PathPatterns(allowed, owner: 'restrict_file_location.allowed'),
      denied = PathPatterns(
        denied ?? const <String>[],
        owner: 'restrict_file_location.denied',
      );

  final PathPatterns allowed;
  final PathPatterns denied;

  @override
  String get name => 'restrict_file_location';

  @override
  String get description => 'A file sits in one of the listed locations.';

  @override
  LintVisitor createVisitor(
    String filePath,
    LineInfo lineInfo,
    String source,
  ) => _Visitor(filePath, lineInfo, source, this);
}

class _Visitor extends LintVisitor {
  _Visitor(super.filePath, super.lineInfo, super.source, this.rule);

  final RestrictFileLocation rule;

  @override
  void visitCompilationUnit(CompilationUnit node) {
    if (rule.allowed.matches(filePath) && !rule.denied.matches(filePath)) {
      return;
    }
    report(
      ruleName: 'restrict_file_location',
      message:
          'This project keeps no files here. Move it to one of the locations '
          'restrict_file_location allows.',
      offset: 0,
    );
  }
}
