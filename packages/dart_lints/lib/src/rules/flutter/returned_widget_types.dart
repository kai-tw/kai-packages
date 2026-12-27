import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

/// The names of the widget types a widget class's `build` returns.
///
/// Follows what is returned through conditionals, `switch` expressions, local
/// variables, the class's own helper methods, and the `child:` and `builder:`
/// of a wrapper such as `PopScope` or `Padding`. A widget placed anywhere else
/// (`trailing:`, `children:`, `body:`) is a part of what is built, not the
/// thing itself, and is not included.
///
/// A `StatefulWidget`'s `build` is looked for in its `State` class, in the
/// same file.
class ReturnedWidgetTypes {
  ReturnedWidgetTypes(ClassDeclaration node) {
    final ClassElement? element = node.declaredFragment?.element;
    final AstNode? unit = node.parent;
    if (element == null || unit is! CompilationUnit) {
      return;
    }
    for (final ClassDeclaration owner
        in unit.declarations.whereType<ClassDeclaration>()) {
      if (owner == node || _isStateOf(owner, element)) {
        _addMethod(owner, 'build');
      }
    }
  }

  final Set<String> names = <String>{};

  /// Bodies and variables already followed, so a recursive helper ends.
  final Set<Object> _followed = <Object>{};

  static bool _isStateOf(ClassDeclaration node, ClassElement widget) =>
      node.declaredFragment?.element.allSupertypes.any(
        (InterfaceType t) =>
            t.element.name == 'State' &&
            t.typeArguments.any((DartType a) => a.element == widget),
      ) ??
      false;

  void _addMethod(ClassDeclaration owner, String name) {
    for (final MethodDeclaration method
        in owner.body.members.whereType<MethodDeclaration>()) {
      if (method.name.lexeme == name) {
        _addBody(method.body);
      }
    }
  }

  void _addBody(FunctionBody body) {
    if (!_followed.add(body)) {
      return;
    }
    if (body is ExpressionFunctionBody) {
      _add(body.expression);
      return;
    }
    final _ReturnCollector collector = _ReturnCollector();
    body.accept(collector);
    collector.expressions.forEach(_add);
  }

  void _add(Expression? expression) {
    switch (expression) {
      case ParenthesizedExpression():
        _add(expression.expression);
      case ConditionalExpression():
        _add(expression.thenExpression);
        _add(expression.elseExpression);
      case BinaryExpression():
        _add(expression.leftOperand);
        _add(expression.rightOperand);
      case SwitchExpression():
        for (final SwitchExpressionCase branch in expression.cases) {
          _add(branch.expression);
        }
      case FunctionExpression():
        _addBody(expression.body);
      case SimpleIdentifier():
        _addLocalVariable(expression);
      case MethodInvocation(target: null):
        final ClassDeclaration? owner = expression
            .thisOrAncestorOfType<ClassDeclaration>();
        if (owner != null) {
          _addMethod(owner, expression.methodName.name);
        }
      case InstanceCreationExpression():
        _addCreation(expression);
      default:
        break;
    }
  }

  void _addCreation(InstanceCreationExpression creation) {
    final String? name = creation.staticType?.element?.name;
    if (name != null) {
      names.add(name);
    }
    for (final Argument argument in creation.argumentList.arguments) {
      if (argument is NamedArgument &&
          <String>{'child', 'builder'}.contains(argument.name.lexeme)) {
        _add(argument.argumentExpression);
      }
    }
  }

  void _addLocalVariable(SimpleIdentifier identifier) {
    final Element? element = identifier.element;
    if (element is! LocalVariableElement || !_followed.add(element)) {
      return;
    }
    final _VariableFinder finder = _VariableFinder(element);
    identifier.thisOrAncestorOfType<ClassDeclaration>()?.accept(finder);
    finder.values.forEach(_add);
  }
}

/// The expressions a body returns, leaving out those of closures inside it.
class _ReturnCollector extends RecursiveAstVisitor<void> {
  final List<Expression> expressions = <Expression>[];

  @override
  void visitReturnStatement(ReturnStatement node) {
    if (node.expression case final Expression expression) {
      expressions.add(expression);
    }
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {}
}

/// Every value given to one local variable.
class _VariableFinder extends RecursiveAstVisitor<void> {
  _VariableFinder(this.element);

  final LocalVariableElement element;
  final List<Expression> values = <Expression>[];

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    if (node.declaredFragment?.element == element) {
      if (node.initializer case final Expression value) {
        values.add(value);
      }
    }
    super.visitVariableDeclaration(node);
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    if (node.writeElement == element) {
      values.add(node.rightHandSide);
    }
    super.visitAssignmentExpression(node);
  }
}
