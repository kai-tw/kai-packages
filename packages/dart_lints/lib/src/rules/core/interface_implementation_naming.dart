import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

import '../../config/dart_lints_config_exception.dart';
import '../../lint_rule_base.dart';
import 'name_words.dart';
import 'sealed_family_naming.dart';

/// Requires every implementation of one of the package's own interfaces to be
/// named in the one form the project chose.
///
/// Three [style]s, and a project picks one:
///
/// - `impl` — `<Interface>Impl`: `ReaderRepositoryImpl`. A second
///   implementation adds the word that tells it apart before the interface's
///   last word: `ReaderMemoryRepositoryImpl`, or `CachedReaderRepositoryImpl`.
///   The interface's own words all stay, in order.
/// - `tech_prefix` — `<Technology><Interface>`: `SqliteReaderRepository`. The
///   name must add at least one word, and must not end in `Impl`.
/// - `impl_or_prefix` — either, for a project where an interface with one
///   implementation names it `<Interface>Impl` and one with several gives each
///   a distinguishing word. That reading needs no count of the
///   implementations: two classes cannot share the `<Interface>Impl` name, so
///   the second implementation has to distinguish itself, and the first is
///   never made wrong by the second arriving — which counting them would do,
///   turning a file nobody touched red.
///
/// Mixing forms freely gives a kind two names (S2.9), so there is no default:
/// a project that enables this rule says which.
///
/// An interface here is a class of this package, declared `interface`, or
/// `abstract` with no concrete member. A concrete class is checked against each
/// such interface it implements or extends directly, and passes if its name
/// fits any of them. Abstract classes are sub-interfaces, not implementations,
/// and are not checked. Only files of a package (a `package:` URI) are checked,
/// against interfaces of that same package.
///
/// A direct subtype of a `sealed` class is not checked at all. A sealed base is
/// closed, so it is a family with members rather than an interface with
/// implementations, and [SealedFamilyNaming] already names those members:
/// `<Category><Case><Kind>`, the case in the middle. Both forms here put the
/// distinguishing word at an end instead — in front for `tech_prefix`, last
/// for `impl` — so under a sealed base no name can satisfy both rules. For the
/// base `ConnectionFailure`, the `ConnectionTimeoutFailure` the family rule
/// asks for is exactly the name this one would reject, and the
/// `TimeoutConnectionFailure` this one accepts is the one the family rule
/// rejects. The family rule owns those members; this rule steps back.
class InterfaceImplementationNaming extends ResolvedLintRule {
  InterfaceImplementationNaming({required this.style}) {
    if (!_styles.contains(style)) {
      throw DartLintsConfigException(
        'rule "interface_implementation_naming": style must be one of '
        '${_styles.join(', ')}, not "$style"',
      );
    }
  }

  static const List<String> _styles = <String>[
    'impl',
    'tech_prefix',
    'impl_or_prefix',
  ];

  /// `impl`, `tech_prefix` or `impl_or_prefix`.
  final String style;

  @override
  String get name => 'interface_implementation_naming';

  @override
  String get description => switch (style) {
    'impl' =>
      'An implementation of a package interface is named <Interface>Impl, with '
          "any distinguishing word before the interface's last word.",
    'tech_prefix' =>
      'An implementation of a package interface is named '
          '<Technology><Interface>.',
    _ =>
      'An implementation of a package interface is named <Interface>Impl or '
          '<Distinguisher><Interface>.',
  };

  @override
  ResolvedLintVisitor createResolvedVisitor(
    String filePath,
    ResolvedUnitResult resolvedUnit,
  ) => _Visitor(
    filePath,
    resolvedUnit,
    acceptsImpl: style != 'tech_prefix',
    acceptsPrefix: style != 'impl',
  );
}

class _Visitor extends ResolvedLintVisitor {
  _Visitor(
    super.filePath,
    super.resolvedUnit, {
    required this.acceptsImpl,
    required this.acceptsPrefix,
  });

  final bool acceptsImpl;
  final bool acceptsPrefix;

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    final ClassElement? element = node.declaredFragment?.element;
    if (element != null && !element.isAbstract) {
      _check(node, element);
    }
    super.visitClassDeclaration(node);
  }

  void _check(ClassDeclaration node, ClassElement element) {
    final String? package = _readPackage(element.library);
    if (package == null || _isSealedFamilyMember(element)) {
      return;
    }
    final List<String> interfaces = <String>[
      for (final InterfaceType t in <InterfaceType>[
        ?element.supertype,
        ...element.interfaces,
      ])
        if (_isOwnInterface(t.element, package)) ?t.element.name,
    ];
    final String name = node.namePart.typeName.lexeme;
    if (interfaces.isEmpty || interfaces.any((String i) => _fits(name, i))) {
      return;
    }
    final String interface = interfaces.first;
    report(
      ruleName: 'interface_implementation_naming',
      message:
          '$name implements $interface, so it is named ${_describeForm(interface)} — '
          "this project's form for an implementation.",
      offset: node.namePart.typeName.offset,
    );
  }

  /// What the name should look like, as the style allows.
  String _describeForm(String interface) {
    final NameWords words = NameWords(interface);
    final String impl =
        '${interface}Impl, or ${words.category}<Distinguisher>${words.kind}Impl '
        'when another implementation has that name';
    if (!acceptsPrefix) {
      return impl;
    }
    final String prefixed =
        '<Distinguisher>$interface — the word that tells this implementation '
        'from another of the same interface, then the interface';
    return acceptsImpl ? '$impl, or $prefixed' : prefixed;
  }

  bool _fits(String name, String interface) =>
      (acceptsImpl && _isImplOf(name, interface)) ||
      (acceptsPrefix &&
          name.endsWith(interface) &&
          name.length > interface.length &&
          !name.endsWith('Impl'));

  /// Whether [name] is [interface]'s words in order, then `Impl`, with other
  /// words only before the interface's last one.
  static bool _isImplOf(String name, String interface) {
    if (name == '${interface}Impl') {
      return true;
    }
    final List<String> words = NameWords(name).words;
    final NameWords wanted = NameWords(interface);
    if (words.length < 2 ||
        words.last != 'Impl' ||
        words[words.length - 2] != wanted.kind) {
      return false;
    }
    final Iterator<String> rest = words.iterator;
    return wanted.words.every((String word) {
      while (rest.moveNext()) {
        if (rest.current == word) {
          return true;
        }
      }
      return false;
    });
  }

  /// Whether [element] is a member of a sealed family, whom
  /// [SealedFamilyNaming] names instead of this rule.
  ///
  /// Only a *direct* subtype, which is what that rule checks: a class further
  /// down implements an ordinary interface of the family and is named here as
  /// any other implementation is.
  static bool _isSealedFamilyMember(ClassElement element) =>
      <InterfaceType>[
        ?element.supertype,
        ...element.interfaces,
        ...element.mixins,
      ].any((InterfaceType t) {
        final InterfaceElement base = t.element;
        return base is ClassElement && base.isSealed;
      });

  static bool _isOwnInterface(InterfaceElement element, String package) =>
      element is ClassElement &&
      _readPackage(element.library) == package &&
      (element.isInterface || _isPurelyAbstract(element));

  static bool _isPurelyAbstract(ClassElement element) =>
      element.isAbstract &&
      element.methods.every((MethodElement m) => m.isStatic || m.isAbstract) &&
      element.getters.every((GetterElement g) => g.isStatic || g.isAbstract) &&
      element.setters.every((SetterElement s) => s.isStatic || s.isAbstract) &&
      element.fields.every(
        (FieldElement f) => !f.isOriginDeclaration || f.isStatic,
      );

  /// The package [library] belongs to, or `null` when it is not in one.
  static String? _readPackage(LibraryElement library) {
    final Uri uri = library.uri;
    return uri.isScheme('package') ? uri.pathSegments.first : null;
  }
}
