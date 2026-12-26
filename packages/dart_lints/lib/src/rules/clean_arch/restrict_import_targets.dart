import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/source/line_info.dart';

import '../../lint_rule_base.dart';
import 'import_boundary.dart';
import 'import_path_resolver.dart';
import 'path_patterns.dart';

/// Reports an import, or an export, of a project file the importing file's
/// boundary does not list.
///
/// The first of [boundaries] whose `from` matches the file decides; its `to`
/// lists everything in this project the file may use. A file no boundary
/// matches is not checked, and neither is an import of another package.
///
/// `<capsule>` in a `to` pattern is the importing file's own capsule: the
/// folder on its path that matches one of `capsules`. That is what tells a
/// feature's own domain layer from another feature's.
///
/// ```yaml
/// restrict_import_targets:
///   capsules: [lib/features/*]
///   boundaries:
///     - from: lib/features/*/domain/**
///       to: ["<capsule>/domain/**", "lib/core/*/domain/**"]
/// ```
///
/// Under that, `lib/features/loans/domain/` may import
/// `lib/features/loans/domain/` and not `lib/features/members/domain/`.
class RestrictImportTargets extends LintRule {
  RestrictImportTargets({
    required this.boundaries,
    List<String>? capsules,
    String? packageName,
  }) : capsules = PathPatterns(
         capsules ?? const <String>['lib/features/*'],
         owner: 'restrict_import_targets.capsules',
       ),
       resolver = ImportPathResolver(packageName: packageName);

  final List<ImportBoundary> boundaries;
  final PathPatterns capsules;
  final ImportPathResolver resolver;

  @override
  String get name => 'restrict_import_targets';

  @override
  String get description =>
      'A file imports only the parts of the project its boundary lists.';

  @override
  LintVisitor createVisitor(
    String filePath,
    LineInfo lineInfo,
    String source,
  ) => _Visitor(filePath, lineInfo, source, this);

  /// The folder on [path] that is a capsule, or null when none is.
  String? findCapsule(String path) {
    final List<String> segments = path.split('/');
    for (int length = 1; length < segments.length; length++) {
      final String folder = segments.sublist(0, length).join('/');
      if (capsules.matches(folder)) {
        return folder;
      }
    }
    return null;
  }
}

class _Visitor extends LintVisitor {
  _Visitor(super.filePath, super.lineInfo, super.source, this.rule)
    : _targets = rule.boundaries
          .where((ImportBoundary b) => b.from.matches(filePath))
          .firstOrNull
          ?.resolveTargets(rule.findCapsule(filePath));

  final RestrictImportTargets rule;

  /// What this file may import, or null when no boundary covers it.
  final PathPatterns? _targets;

  @override
  void visitImportDirective(ImportDirective node) {
    _checkDirective(node, verb: 'import');
    super.visitImportDirective(node);
  }

  @override
  void visitExportDirective(ExportDirective node) {
    _checkDirective(node, verb: 'export');
    super.visitExportDirective(node);
  }

  void _checkDirective(NamespaceDirective node, {required String verb}) {
    _checkUri(node.uri, verb: verb);
    // `if (dart.library.io) 'other.dart'` is an import of that file too.
    for (final Configuration configuration in node.configurations) {
      _checkUri(configuration.uri, verb: verb);
    }
  }

  void _checkUri(StringLiteral literal, {required String verb}) {
    final PathPatterns? targets = _targets;
    final String? uri = literal.stringValue;
    if (targets == null || uri == null) {
      return;
    }
    final String? target = rule.resolver.resolve(uri, filePath: filePath);
    if (target == null || targets.matches(target)) {
      return;
    }
    report(
      ruleName: 'restrict_import_targets',
      message: 'A file here must not $verb $target.',
      offset: literal.offset,
    );
  }
}
