import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

import '../../lint_rule_base.dart';
import 'name_words.dart';

/// Warns when a `static` method or a top-level function converts one of the
/// package's own classes into another: `static BookEntity _toEntity(BookDto
/// dto)` inside a repository implementation.
///
/// A conversion belongs to the type it converts. Written as a static helper
/// in whichever class happens to need it, the same mapping is rewritten in
/// the next class that needs it too, and nothing on `BookDto` says it can
/// become a `BookEntity`. As an instance member it is found, and reused,
/// from the value: `dto.toEntity()`.
///
/// **Reported** when all of these hold:
///
/// - it is a `static` method, or a top-level function — moving the static
///   out of its class is not a fix;
/// - one of its name's words is `to`, `from`, `map` or `convert`
///   (`_toEntity`, `dtoToEntity`, `mapBook`);
/// - it takes exactly one required positional parameter;
/// - that parameter and the return type are two different classes declared
///   in the analyzed code. `List`, `Iterable`, `Set`, `Future`, `FutureOr`
///   and `Stream` are looked through, so `_toEntities(List<BookDto>)` is a
///   mapping too.
///
/// **Not reported:** an instance method (`dto.toEntity()`, on the class or
/// in an extension), a constructor (`BookDto.fromEntity(…)`, `fromJson`),
/// and any conversion to or from a type the code does not declare — `int`,
/// `Map<String, Object?>`, a framework's `Color` — so `toJson`,
/// `_toSeconds(Duration)` and `fromEnvironment()` are left alone. Generated
/// files are left to the configuration's `exclude`.
///
/// **The fix** is an instance member on the source type: a method on the
/// class, or, when the class should not know the target (a DTO and a domain
/// entity), an extension beside the mapping's caller. A mapping that needs
/// more than the value takes it as a parameter: `dto.toEntity(clock: clock)`.
///
/// **Bad:**
/// ```dart
/// class CatalogStore {
///   static BookEntity _toEntity(BookDto dto) => BookEntity(id: dto.id);
/// }
/// ```
///
/// **Good:**
/// ```dart
/// extension BookDtoMapping on BookDto {
///   BookEntity toEntity() => BookEntity(id: id);
/// }
/// ```
class AvoidStaticMapping extends ResolvedLintRule {
  @override
  String get name => 'avoid_static_mapping';

  @override
  String get description =>
      'Avoid a static method or top-level function that converts one of the '
      "package's classes into another. Make it an instance member of the "
      'source type — a method on it, or an extension.';

  @override
  ResolvedLintVisitor createResolvedVisitor(
    String filePath,
    ResolvedUnitResult resolvedUnit,
  ) => _Visitor(filePath, resolvedUnit);
}

class _Visitor extends ResolvedLintVisitor {
  _Visitor(super.filePath, super.resolvedUnit);

  static const Set<String> _mappingWords = <String>{
    'to',
    'from',
    'map',
    'convert',
  };

  /// Containers looked through to the type they hold, by `dart:core` and
  /// `dart:async` name.
  static const Set<String> _containers = <String>{
    'List',
    'Iterable',
    'Set',
    'Future',
    'FutureOr',
    'Stream',
  };

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    if (node.isStatic && !node.isGetter && !node.isSetter && !node.isOperator) {
      _check(node.name, node.parameters, node.returnType);
    }
    super.visitMethodDeclaration(node);
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    if (node.parent is CompilationUnit && !node.isGetter && !node.isSetter) {
      final FunctionExpression function = node.functionExpression;
      _check(node.name, function.parameters, node.returnType);
    }
    super.visitFunctionDeclaration(node);
  }

  void _check(
    Token name,
    FormalParameterList? parameters,
    TypeAnnotation? returnType,
  ) {
    if (!NameWords(name.lexeme).words.any(_isMappingWord)) {
      return;
    }
    final FormalParameter? source = _findSoleRequiredPositional(parameters);
    final ClassElement? from = _findDeclaredClass(
      source?.declaredFragment?.element.type,
    );
    final ClassElement? to = _findDeclaredClass(returnType?.type);
    if (from == null || to == null || from == to) {
      return;
    }
    report(
      ruleName: 'avoid_static_mapping',
      message:
          "'${name.lexeme}' maps ${from.name} to ${to.name} from outside "
          '${from.name}. Make it an instance member of ${from.name}: a '
          'method on it, or an extension on it.',
      offset: name.offset,
      severity: LintSeverity.warning,
    );
  }

  bool _isMappingWord(String word) =>
      _mappingWords.contains(word.toLowerCase());

  FormalParameter? _findSoleRequiredPositional(
    FormalParameterList? parameters,
  ) {
    if (parameters == null) {
      return null;
    }
    final List<FormalParameter> required = parameters.parameters
        .where((FormalParameter p) => p.isRequiredPositional)
        .toList(growable: false);
    return required.length == 1 ? required.single : null;
  }

  /// The class [type] names, looking through [_containers], when that class
  /// is declared in a file this analysis covers rather than in the SDK or a
  /// dependency. Enums, mixins and extension types are not mapped values.
  ClassElement? _findDeclaredClass(DartType? type) {
    if (type is! InterfaceType) {
      return null;
    }
    final InterfaceElement element = type.element;
    if (_containers.contains(element.name) &&
        element.library.isInSdk &&
        type.typeArguments.length == 1) {
      return _findDeclaredClass(type.typeArguments.single);
    }
    if (element is! ClassElement || element.library.isInSdk) {
      return null;
    }
    final String path = element.library.firstFragment.source.fullName;
    return resolvedUnit.session.analysisContext.contextRoot.isAnalyzed(path)
        ? element
        : null;
  }
}
