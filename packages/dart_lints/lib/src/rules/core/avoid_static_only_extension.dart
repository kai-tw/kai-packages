import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/source/line_info.dart';

import '../../lint_rule_base.dart';

/// Warns when every member of an `extension` is `static`.
///
/// This is `avoid_static_only_class` for the declaration that rule leaves
/// open. An extension cannot be instantiated and takes no constructor, so
/// once a static-only class is reported, `extension LocaleUtils on String {
/// static String normalize(String tag) => … }` is the shape it tends to be
/// rewritten into: the same filing cabinet, now with nothing left to flag.
/// The `on` type does nothing there. A static member of an extension is
/// reached as `LocaleUtils.normalize(tag)` and never through a `String`, so
/// the extension adds nothing to the type it names; it is only a namespace.
///
/// An extension with at least one instance member is left alone, statics
/// and all: a `static const` beside the getters that read it belongs where
/// it is. So is one with no members at all.
///
/// **The fix** is usually to turn the static into the instance member the
/// extension was for. A static whose first parameter is the `on` type wants
/// to be a getter or method on it, `tag.normalizedLocale` rather than
/// `LocaleUtils.normalize(tag)`. A static that takes no such value describes
/// some other type: move it there, or into an `enum` for a closed set.
///
/// An extension type (`extension type Id(int value)`) is not checked. It
/// wraps a representation value, so it is a type of its own rather than a
/// namespace.
///
/// **Bad — the `on` type is never used:**
/// ```dart
/// extension LocaleUtils on String {
///   static String normalize(String tag) => tag.toLowerCase();
/// }
/// ```
///
/// **Good — the static becomes the instance member:**
/// ```dart
/// extension LocaleNormalization on String {
///   String get normalizedLocale => toLowerCase();
/// }
/// ```
///
/// **Fine — a static beside the instance members that use it:**
/// ```dart
/// extension Truncation on String {
///   static const ellipsis = '…';
///   String truncate(int max) =>
///       length <= max ? this : '${substring(0, max)}$ellipsis';
/// }
/// ```
class AvoidStaticOnlyExtension extends LintRule {
  @override
  String get name => 'avoid_static_only_extension';

  @override
  String get description =>
      'Avoid an extension whose members are all static. Make each one an '
      'instance member on the type the extension is on, or move it onto the '
      'type it describes — a static-only extension is a namespace, not an '
      'extension.';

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
  void visitExtensionDeclaration(ExtensionDeclaration node) {
    final List<ClassMember> members = node.body.members;
    if (members.isNotEmpty && members.every(_isStatic)) {
      final String? name = node.name?.lexeme;
      report(
        ruleName: 'avoid_static_only_extension',
        message:
            "${name == null ? 'This unnamed extension' : "'$name'"} has no "
            'member that is not static, so it adds nothing to the type it '
            'is on. Make each member an instance member on that type, or '
            'move it onto the type it describes.',
        offset: (node.name ?? node.extensionKeyword).offset,
      );
    }
    super.visitExtensionDeclaration(node);
  }

  /// An extension can hold only methods (getters, setters and operators
  /// included) and static fields; anything else is a compile error, which
  /// is counted as static so it cannot hide the antipattern.
  bool _isStatic(ClassMember member) => switch (member) {
    FieldDeclaration(:final bool isStatic) => isStatic,
    MethodDeclaration(:final bool isStatic) => isStatic,
    _ => true,
  };
}
