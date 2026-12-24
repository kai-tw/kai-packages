import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

import '../../lint_rule_base.dart';
import 'material_component.dart';
import 'returned_widget_types.dart';

/// Reserves each Material 3 component's name for classes that are one.
///
/// Both directions, over [MaterialComponent.values]:
///
/// - a class that extends a component, directly or not, ends in its suffix;
/// - a widget whose `build` returns a component, bare or in wrappers, may end
///   in its suffix (see [ReturnedWidgetTypes]);
/// - any other class, widget or not, does not end in a reserved suffix.
///
/// A class with a supertype already named with the suffix is left alone: the
/// name comes from that supertype, which is reported itself when it is the
/// project's own.
///
/// **Bad:**
/// ```dart
/// class SaveAction extends FilledButton {}
/// class WelcomeBanner extends StatelessWidget {
///   Widget build(BuildContext context) => const Column();
/// }
/// class QueryBuilder {}
/// ```
///
/// **Good:**
/// ```dart
/// class SaveButton extends FilledButton {}
/// class WelcomeView extends StatelessWidget {
///   Widget build(BuildContext context) => const Column();
/// }
/// class DiscardDialog extends StatelessWidget {
///   Widget build(BuildContext context) => const AlertDialog();
/// }
/// class QueryComposer {}
/// ```
class MaterialComponentSuffix extends ResolvedLintRule {
  @override
  String get name => 'material_component_suffix';

  @override
  String get description =>
      'A class extending a Material component ends in its suffix, and only '
      'such a class or a widget building the component does.';

  @override
  ResolvedLintVisitor createResolvedVisitor(
    String filePath,
    ResolvedUnitResult resolvedUnit,
  ) => _Visitor(filePath, resolvedUnit);
}

class _Visitor extends ResolvedLintVisitor {
  _Visitor(super.filePath, super.resolvedUnit);

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    final ClassElement? element = node.declaredFragment?.element;
    if (element != null) {
      _check(node, element);
    }
    super.visitClassDeclaration(node);
  }

  void _check(ClassDeclaration node, ClassElement element) {
    final String name = node.namePart.typeName.lexeme;
    final (:MaterialComponent? component, :String? type) = _findExtended(
      element,
    );
    if (component != null) {
      if (!component.matches(name)) {
        _reportName(
          node,
          "$name extends $type, so its name ends in '${component.suffix}'.",
        );
      }
      return;
    }
    for (final MaterialComponent reserved in MaterialComponent.values) {
      if (reserved.isExclusive &&
          reserved.matches(name) &&
          !_inheritsSuffix(element, reserved) &&
          !_isBuiltFrom(node, element, reserved)) {
        _reportName(
          node,
          "$name ends in '${reserved.suffix}', which is reserved for a "
          'class that extends that Material component or a widget whose build '
          'returns it. Name what this class is instead.',
        );
        return;
      }
    }
  }

  void _reportName(ClassDeclaration node, String message) => report(
    ruleName: 'material_component_suffix',
    message: message,
    offset: node.namePart.typeName.offset,
  );

  /// The nearest component [element] extends, and the widget that is it.
  ///
  /// Only a widget extends a component: a project's own plain `Card` class is
  /// not Material's.
  static ({MaterialComponent? component, String? type}) _findExtended(
    ClassElement element,
  ) {
    if (element.allSupertypes.any(
      (InterfaceType t) => t.element.name == 'Widget',
    )) {
      for (
        InterfaceType? parent = element.supertype;
        parent != null;
        parent = parent.element.supertype
      ) {
        final String? type = parent.element.name;
        for (final MaterialComponent component in MaterialComponent.values) {
          if (component.types.contains(type)) {
            return (component: component, type: type);
          }
        }
      }
    }
    return (component: null, type: null);
  }

  /// A returned widget counts by its own name too: a `CommonErrorDialog` is a
  /// dialog, and is reported itself if it is not.
  static bool _isBuiltFrom(
    ClassDeclaration node,
    ClassElement element,
    MaterialComponent component,
  ) =>
      element.allSupertypes.any(
        (InterfaceType t) => t.element.name == 'Widget',
      ) &&
      ReturnedWidgetTypes(node).names.any(
        (String name) =>
            name != element.name &&
            (component.types.contains(name) || component.matches(name)),
      );

  static bool _inheritsSuffix(
    ClassElement element,
    MaterialComponent component,
  ) => element.allSupertypes.any(
    (InterfaceType t) => component.matches(t.element.name ?? ''),
  );
}
