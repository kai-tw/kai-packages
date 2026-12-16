import 'lint_rule_base.dart';

/// Writes violations and the run summary to an injected sink.
///
/// The sink is a constructor parameter rather than `stdout` so a test can
/// assert the exact output. That matters more here than it looks: the output
/// format is the migration's acceptance surface, and a format drift that no
/// test can see is a drift nobody notices.
class ViolationReporter {
  ViolationReporter(this.out, {StringSink? err, this.annotationPathPrefix})
    : err = err ?? out;

  final StringSink out;
  final StringSink err;

  /// Set when running under GitHub Actions: each violation is then also
  /// written as a workflow command (`::warning file=…::…`), which GitHub shows
  /// on the pull request's diff — the only place a warning that does not fail
  /// the run is likely to be read. The prefix is the config root's path
  /// relative to the checkout, since GitHub resolves `file=` against that;
  /// empty when they are the same directory.
  final String? annotationPathPrefix;

  void report(List<LintViolation> violations) {
    final List<LintViolation> sorted = List<LintViolation>.of(violations)
      ..sort((LintViolation a, LintViolation b) {
        final int byPath = a.filePath.compareTo(b.filePath);
        if (byPath != 0) {
          return byPath;
        }
        return a.line.compareTo(b.line);
      });

    sorted.forEach(out.writeln);
    final String? prefix = annotationPathPrefix;
    if (prefix != null) {
      for (final LintViolation v in sorted) {
        out.writeln(_formatAnnotation(v, prefix));
      }
    }
  }

  static String _formatAnnotation(LintViolation v, String prefix) {
    final String command = switch (v.severity) {
      LintSeverity.error => 'error',
      LintSeverity.warning => 'warning',
      LintSeverity.info => 'notice',
    };
    final String file = prefix.isEmpty ? v.filePath : '$prefix/${v.filePath}';
    return '::$command file=${_escapeProperty(file)},line=${v.line},'
        'col=${v.column},title=${_escapeProperty(v.ruleName)}::'
        '${_escapeData(v.message)}';
  }

  // GitHub's workflow-command escaping: data escapes %, CR and LF; a property
  // value also escapes the `:` and `,` that would end it.
  static String _escapeData(String s) =>
      s.replaceAll('%', '%25').replaceAll('\r', '%0D').replaceAll('\n', '%0A');

  static String _escapeProperty(String s) =>
      _escapeData(s).replaceAll(':', '%3A').replaceAll(',', '%2C');

  void reportFixes(int fixedCount) {
    if (fixedCount == 0) {
      return;
    }
    out.writeln(
      '  Applied $fixedCount fix${fixedCount == 1 ? '' : 'es'}. '
      'Run dart format to clean up.',
    );
  }

  /// Names every file the analyzer could not resolve.
  ///
  /// Unresolvable files are listed rather than merely skipped because a skip is
  /// indistinguishable from a clean pass: the file simply reports no
  /// violations. On a pinned older analyzer, newer language syntax lands here —
  /// so silence would mean the rules never ran on exactly the files most likely
  /// to be new.
  void reportUnresolved(List<String> unresolvedPaths) {
    if (unresolvedPaths.isEmpty) {
      return;
    }
    err.writeln('');
    err.writeln(
      '${unresolvedPaths.length} file(s) could not be resolved and were NOT '
      'linted:',
    );
    for (final String path in unresolvedPaths) {
      err.writeln('  $path');
    }
  }

  void summarise({
    required int analyzerIssues,
    required int customErrors,
    required int customWarnings,
    required int customInfos,
    required bool analyzerRan,
  }) {
    out.writeln('');
    final int customIssues = customErrors + customWarnings + customInfos;
    final int total = analyzerIssues + customIssues;
    if (total == 0) {
      out.writeln('No issues found!');
      return;
    }
    final String custom =
        '${_count(customErrors, 'error')}, '
        '${_count(customWarnings, 'warning')}, '
        '${_count(customInfos, 'info')}';
    if (analyzerRan) {
      out.writeln(
        '${_count(total, 'total issue')} '
        '($analyzerIssues analyzer; custom: $custom).',
      );
    } else {
      out.writeln('Custom: $custom.');
    }
    if (analyzerIssues == 0 && customErrors == 0) {
      out.writeln('No errors: warnings and infos do not fail the run.');
    }
  }

  static String _count(int n, String noun) => '$n $noun${n == 1 ? '' : 's'}';
}
