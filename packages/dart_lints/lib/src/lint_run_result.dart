import 'lint_rule_base.dart';
import 'violation_reporter.dart';

/// The outcome of one run: what to report, and what never got looked at.
class LintRunResult {
  const LintRunResult({
    required this.violations,
    required this.unresolvedPaths,
    required this.fixedCount,
    required this.analyzerIssues,
  });

  final List<LintViolation> violations;

  /// Files the analyzer could not resolve — see [ViolationReporter.reportUnresolved].
  final List<String> unresolvedPaths;

  final int fixedCount;
  final int analyzerIssues;

  /// Violations of [severity].
  int countAt(LintSeverity severity) =>
      violations.where((LintViolation v) => v.severity == severity).length;

  /// Whether the run passes: warnings and infos do not fail it.
  bool get isClean =>
      countAt(LintSeverity.error) == 0 &&
      unresolvedPaths.isEmpty &&
      analyzerIssues == 0;
}
