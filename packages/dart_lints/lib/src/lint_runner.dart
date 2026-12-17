import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context.dart';
import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;

import 'area_resolver.dart';
import 'built_rules.dart';
import 'config/area.dart';
import 'config/dart_lints_config.dart';
import 'lint_rule_base.dart';
import 'lint_run_result.dart';
import 'rule_registry.dart';
import 'stock_analyzer_runner.dart';
import 'violation_reporter.dart';

/// Runs the stock analyzer and this package's rules over a set of paths.
class LintRunner {
  LintRunner({
    required this.config,
    required this.registry,
    required this.resolver,
    required this.analyzer,
    required this.reporter,
  });

  final DartLintsConfig config;
  final RuleRegistry registry;
  final AreaResolver resolver;
  final StockAnalyzerRunner analyzer;
  final ViolationReporter reporter;

  /// Rules are built once per area, not once per file.
  final Map<String, BuiltRules> _rulesByArea = <String, BuiltRules>{};

  Future<LintRunResult> run({
    List<String> paths = const <String>[],
    String? areaName,
    bool fix = false,
    bool skipAnalyze = false,
  }) async {
    final List<Area> areas = areaName == null
        ? config.areas
        : config.areas.where((Area a) => a.name == areaName).toList();

    final List<String> scanRoots = paths.isNotEmpty
        ? paths.map((String path) => p.normalize(p.absolute(path))).toList()
        : <String>[config.rootDirectory];

    final int analyzerIssues = _runStockAnalyzer(
      skipAnalyze: skipAnalyze,
      paths: paths,
      scanRoots: scanRoots,
      areas: areas,
    );

    final List<LintViolation> violations = <LintViolation>[];
    final List<String> unresolved = <String>[];
    final Map<ProjectLintRule, List<ProjectUnit>> projectUnits =
        <ProjectLintRule, List<ProjectUnit>>{};
    int fixedCount = 0;

    final AnalysisContextCollection collection = AnalysisContextCollection(
      includedPaths: scanRoots,
    );

    for (final AnalysisContext context in collection.contexts) {
      for (final String absolutePath in context.contextRoot.analyzedFiles()) {
        final _FileTarget? target = _resolveTarget(absolutePath, areas);
        if (target == null) {
          continue;
        }

        fixedCount += await _processFile(
          context: context,
          absolutePath: absolutePath,
          target: target,
          fix: fix,
          violations: violations,
          unresolved: unresolved,
          projectUnits: projectUnits,
        );
      }
    }

    // Per-file findings are reported before the project pass runs, so a rule
    // that throws below cannot take them down with it.
    reporter.report(violations);

    // Project rules see the whole collected set, after the per-file pass.
    // A throw here is deliberately NOT caught: a rule that throws is defective,
    // and a run that swallowed it would report a clean tree while one rule
    // silently contributed nothing — the failure this tool exists to prevent.
    // The findings above are already on stdout, so the crash costs the user
    // diagnosis, not the whole pass.
    for (final MapEntry<ProjectLintRule, List<ProjectUnit>> entry
        in projectUnits.entries) {
      final List<LintViolation> found = _limitSeverities(
        entry.key.run(entry.value),
      );
      violations.addAll(found);
      reporter.report(found);
    }

    return LintRunResult(
      violations: violations,
      unresolvedPaths: unresolved,
      fixedCount: fixedCount,
      analyzerIssues: analyzerIssues,
    );
  }

  /// The stock analyzer gets the areas' own roots, not the repository root.
  /// Handing it the root would walk everything the areas deliberately leave
  /// out — a Flutter project's `build/` alone is hundreds of generated files,
  /// and reporting them says nothing about the code anyone wrote. An explicit
  /// path on the command line still wins, and `analyzer.paths` overrides both.
  int _runStockAnalyzer({
    required bool skipAnalyze,
    required List<String> paths,
    required List<String> scanRoots,
    required List<Area> areas,
  }) => skipAnalyze
      ? 0
      : analyzer.run(
          config.analyzer,
          paths.isNotEmpty ? scanRoots : _collectAreaRoots(areas),
        );

  /// The area [absolutePath] belongs to, and its path relative to that area —
  /// or `null` if the file is out of scope for this run: not Dart, excluded,
  /// or outside every area in [areas].
  _FileTarget? _resolveTarget(String absolutePath, List<Area> areas) {
    if (!absolutePath.endsWith('.dart')) {
      return null;
    }

    final String relativePath = resolver.relativize(absolutePath);
    if (_isExcluded(relativePath)) {
      return null;
    }

    final Area? area = resolver.resolve(absolutePath);
    if (area == null || !areas.contains(area)) {
      return null;
    }

    return _FileTarget(relativePath: relativePath, area: area);
  }

  /// Runs [target] through its area's rules, folding the outcome into
  /// [violations] and [unresolved] and applying fixes when [fix] is set.
  /// Returns the number of violations fixed.
  Future<int> _processFile({
    required AnalysisContext context,
    required String absolutePath,
    required _FileTarget target,
    required bool fix,
    required List<LintViolation> violations,
    required List<String> unresolved,
    required Map<ProjectLintRule, List<ProjectUnit>> projectUnits,
  }) async {
    final _FileOutcome outcome = await _analyzeFile(
      context: context,
      absolutePath: absolutePath,
      relativePath: target.relativePath,
      area: target.area,
      projectUnits: projectUnits,
    );

    if (outcome.unresolved) {
      unresolved.add(target.relativePath);
      return 0;
    }

    violations.addAll(outcome.violations);

    if (fix && outcome.source != null) {
      return _applyFixes(absolutePath, outcome.source!, outcome.violations);
    }

    return 0;
  }

  Future<_FileOutcome> _analyzeFile({
    required AnalysisContext context,
    required String absolutePath,
    required String relativePath,
    required Area area,
    required Map<ProjectLintRule, List<ProjectUnit>> projectUnits,
  }) async {
    final SomeResolvedUnitResult result = await context.currentSession
        .getResolvedUnit(absolutePath);
    if (result is! ResolvedUnitResult) {
      return const _FileOutcome.unresolved();
    }

    final BuiltRules rules = _buildRulesFor(area);
    final List<LintViolation> violations = <LintViolation>[];

    for (final LintRule rule in rules.syntax) {
      final LintVisitor visitor = rule.createVisitor(
        relativePath,
        result.lineInfo,
        result.content,
      );
      result.unit.accept(visitor);
      violations.addAll(visitor.violations);
    }

    for (final ResolvedLintRule rule in rules.resolved) {
      final ResolvedLintVisitor visitor = rule.createResolvedVisitor(
        relativePath,
        result,
      );
      result.unit.accept(visitor);
      violations.addAll(visitor.violations);
    }

    for (final ProjectLintRule rule in rules.project) {
      if (rule.shouldCollect(relativePath, result.content)) {
        projectUnits
            .putIfAbsent(rule, () => <ProjectUnit>[])
            .add(ProjectUnit(relativePath, result.unit, result.lineInfo));
      }
    }

    return _FileOutcome(
      violations: _limitSeverities(violations),
      source: result.content,
    );
  }

  /// [violations], each lowered to at most its rule's severity: the
  /// project's `severity:` entry when it has one, else the rule's own default.
  List<LintViolation> _limitSeverities(List<LintViolation> violations) =>
      <LintViolation>[
        for (final LintViolation v in violations)
          v.copyWithSeverity(v.severity.limitTo(_resolveSeverity(v.ruleName))),
      ];

  LintSeverity _resolveSeverity(String ruleName) =>
      config.severities[ruleName] ??
      registry.findByName(ruleName)?.severity ??
      LintSeverity.error;

  /// The directory prefixes the areas' globs start from, for the stock
  /// analyzer — which takes paths, not patterns.
  ///
  /// `lib/**` yields `lib`. A glob whose first segment is itself a pattern
  /// (`packages/*/lib/**`) has no fixed prefix, so the repository root is the
  /// only honest answer for it; the analyzer's own exclusions take over there.
  List<String> _collectAreaRoots(List<Area> areas) {
    final Set<String> roots = <String>{};
    for (final Area area in areas) {
      for (final Glob glob in area.pathGlobs) {
        final String first = glob.pattern.split('/').first;
        roots.add(
          first.isEmpty || first.contains('*') || first.contains('{')
              ? config.rootDirectory
              : p.join(config.rootDirectory, first),
        );
      }
    }
    return roots
        .where(
          (String path) =>
              FileSystemEntity.isDirectorySync(path) ||
              FileSystemEntity.isFileSync(path),
        )
        .toList()
      ..sort();
  }

  BuiltRules _buildRulesFor(Area area) => _rulesByArea.putIfAbsent(
    area.name,
    () => registry.build(
      area.enabledRules,
      (String ruleName) => config.resolveOptionsFor(ruleName, area),
    ),
  );

  /// Applies every fix on [violations] to [source] and writes the result.
  ///
  /// [source] is the buffer the offsets were computed against, not a fresh read
  /// of the file. Re-reading would let an edit made in between shift every
  /// offset, splicing the replacements at the wrong positions — a corrupted
  /// file rather than one of two intact versions.
  int _applyFixes(
    String absolutePath,
    String source,
    List<LintViolation> violations,
  ) {
    final List<SourceEdit> edits = <SourceEdit>[
      for (final LintViolation v in violations)
        if (v.fix != null) ...v.fix!.edits,
    ];
    if (edits.isEmpty) {
      return 0;
    }

    // Descending offset order keeps every earlier offset valid as edits land.
    edits.sort((SourceEdit a, SourceEdit b) => b.offset.compareTo(a.offset));

    String content = source;
    for (final SourceEdit edit in edits) {
      content =
          content.substring(0, edit.offset) +
          edit.replacement +
          content.substring(edit.offset + edit.length);
    }

    try {
      File(absolutePath).writeAsStringSync(content);
    } on FileSystemException catch (e) {
      reporter.err.writeln('Could not write $absolutePath: ${e.message}');
      return 0;
    }

    return violations.where((LintViolation v) => v.fix != null).length;
  }

  bool _isExcluded(String relativePath) =>
      config.excludeGlobs.any((Glob glob) => glob.matches(relativePath));
}

class _FileTarget {
  const _FileTarget({required this.relativePath, required this.area});

  final String relativePath;
  final Area area;
}

class _FileOutcome {
  const _FileOutcome({required this.violations, required this.source})
    : unresolved = false;

  const _FileOutcome.unresolved()
    : violations = const <LintViolation>[],
      source = null,
      unresolved = true;

  final List<LintViolation> violations;
  final String? source;
  final bool unresolved;
}
