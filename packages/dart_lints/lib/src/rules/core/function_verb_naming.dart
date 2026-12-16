import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/source/line_info.dart';

import '../../lint_rule_base.dart';
import 'verb_words.dart';

/// Requires a function or method name to start with a verb: `loadBooks`,
/// not `books`; `buildHeader`, not `header`.
///
/// A call site is all most readers see of a function, and a verb is what
/// tells them the call *does* something rather than reads a value. A noun
/// name reads like a getter or a field, and hides the cost of the call.
///
/// The first word is the run of lowercase letters after any leading `_` or
/// `$`: `_loadBooks` → `load`, `setUp` → `set`, `parse` → `parse`. It passes
/// when it is
///
/// - a verb in [verbs]: the built-in [defaultVerbs] plus the project's
///   `extraVerbs`;
/// - such a verb with a third-person `s`, `es` or `ies`, on a function
///   returning `bool`, `Future<bool>` or `Matcher`: `contains`, `matchesAll`,
///   `throwsA`. On anything else it reads as a plural noun: `scores()`;
/// - one of [allowedPrefixes]: the question words `is`, `has`, `can`… of a
///   predicate, `on` of a listener, `to`, `from`, `as` and `of` of a
///   conversion or lookup. `prefixes` replaces the list;
/// - `maybe`, followed by a name that passes on its own: `maybePop`,
///   `maybeOf`.
///
/// Checked: top-level, static, instance, extension and local functions.
///
/// Left alone:
///
/// - getters and setters, which are properties and named as nouns, and
///   operators. A boolean getter is `bool_getter_naming`'s;
/// - an `@override`, whose name was chosen where it is declared;
/// - a top-level `main`, whose name the language chooses;
/// - a declaration carrying one of [exemptAnnotations], for code generators
///   that turn a function's name into something else's: Riverpod's
///   `@riverpod` names a provider after its function, so the function is a
///   noun (`exemptAnnotations: [riverpod, Riverpod]`);
/// - a name that starts with a capital, which `non_constant_identifier_names`
///   already reports.
///
/// Some words are nouns that a verb phrase was squeezed into, or
/// abbreviations: `setup`, `teardown`, `lookup`, `init`. The message names
/// the spelling that passes: `setUp`, `tearDown`, `lookUp`, `initialize`.
///
/// What the rule can't see is how a listed word is used: `list`, `set`,
/// `map` and `count` are verbs and nouns both, so `listPacks()` and a method
/// `list()` returning a list both pass.
class FunctionVerbNaming extends LintRule {
  FunctionVerbNaming({
    List<String>? extraVerbs,
    List<String>? prefixes,
    List<String>? exemptAnnotations,
  }) : verbs = <String>{...defaultVerbs, ...?extraVerbs},
       allowedPrefixes = (prefixes ?? defaultPrefixes).toSet(),
       exemptAnnotations = (exemptAnnotations ?? const <String>[]).toSet();

  static const List<String> defaultPrefixes = <String>[
    'is',
    'are',
    'was',
    'has',
    'can',
    'should',
    'on',
    'to',
    'from',
    'as',
    'of',
  ];

  /// Words that aren't verbs but stand for one, each with the spelling the
  /// message suggests.
  static const Map<String, String> verbSpellings = <String, String>{
    'setup': 'setUp',
    'teardown': 'tearDown',
    'cleanup': 'cleanUp',
    'shutdown': 'shutDown',
    'startup': 'startUp',
    'bootup': 'bootUp',
    'lookup': 'lookUp',
    'backoff': 'backOff',
    'checkout': 'checkOut',
    'login': 'logIn',
    'logout': 'logOut',
    'signin': 'signIn',
    'signup': 'signUp',
    'goto': 'goTo',
    'init': 'initialize',
    'concat': 'concatenate',
    'dedup': 'deduplicate',
    'ack': 'acknowledge',
    'calc': 'calculate',
    'cp': 'copy',
  };

  /// The words a name may start with to be read as a verb.
  final Set<String> verbs;

  /// The non-verb words a name may start with.
  final Set<String> allowedPrefixes;

  /// Annotation names, without `@`, that exempt what they annotate.
  final Set<String> exemptAnnotations;

  static final RegExp _leading = RegExp(r'^[_$]*');
  static final RegExp _firstWord = RegExp('^[a-z]+');

  @override
  String get name => 'function_verb_naming';

  @override
  String get description =>
      'Start a function or method name with a verb (loadBooks, not books). '
      'Getters, setters, operators, overrides and main are left alone.';

  @override
  LintVisitor createVisitor(
    String filePath,
    LineInfo lineInfo,
    String source,
  ) => _Visitor(filePath, lineInfo, source, this);

  /// The first word of [name], or `null` when the name, past its `_` or `$`,
  /// doesn't start with a lowercase letter.
  static String? readFirstWord(String name) =>
      _firstWord.firstMatch(name.replaceFirst(_leading, ''))?[0];

  /// Whether [name] starts with a word this rule reads as a verb.
  ///
  /// A third-person verb counts only when [isPredicate]: `contains` and
  /// `holdsLock` read as verbs on a function answering yes or no, but
  /// `scores()` returning a list is a plural noun spelled the same.
  bool startsWithVerb(String name, {bool isPredicate = false}) {
    final String bare = name.replaceFirst(_leading, '');
    final String? word = readFirstWord(bare);
    if (word == null) {
      return true;
    }
    if (word == 'maybe' && bare.length > word.length) {
      final String rest = bare.substring(word.length);
      return startsWithVerb(
        rest[0].toLowerCase() + rest.substring(1),
        isPredicate: isPredicate,
      );
    }
    return verbs.contains(word) ||
        allowedPrefixes.contains(word) ||
        (isPredicate && _isThirdPerson(word));
  }

  /// Whether [word] is a listed verb with a third-person ending: `holds`,
  /// `matches`, `carries`.
  bool _isThirdPerson(String word) {
    if (word.endsWith('ies') && word.length > 3) {
      return verbs.contains('${word.substring(0, word.length - 3)}y');
    }
    if (!word.endsWith('s') || word.length < 3) {
      return false;
    }
    final String withoutS = word.substring(0, word.length - 1);
    return verbs.contains(withoutS) ||
        (word.endsWith('es') &&
            verbs.contains(withoutS.substring(0, withoutS.length - 1)));
  }
}

class _Visitor extends LintVisitor {
  _Visitor(super.filePath, super.lineInfo, super.source, this.rule);

  final FunctionVerbNaming rule;

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    if (!node.isGetter && !node.isSetter && !node.isOperator) {
      _check(node.name, node.metadata, node.returnType);
    }
    super.visitMethodDeclaration(node);
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    final bool isMain =
        node.parent is CompilationUnit && node.name.lexeme == 'main';
    if (!node.isGetter && !node.isSetter && !isMain) {
      _check(node.name, node.metadata, node.returnType);
    }
    super.visitFunctionDeclaration(node);
  }

  void _check(
    Token nameToken,
    NodeList<Annotation> metadata,
    TypeAnnotation? returnType,
  ) {
    if (_isExempt(metadata)) {
      return;
    }
    final String name = nameToken.lexeme;
    if (rule.startsWithVerb(name, isPredicate: _isPredicate(returnType))) {
      return;
    }
    report(
      ruleName: rule.name,
      message: _composeMessage(name),
      offset: nameToken.offset,
    );
  }

  String _composeMessage(String name) {
    final String word = FunctionVerbNaming.readFirstWord(name) ?? name;
    final String? spelling = FunctionVerbNaming.verbSpellings[word];
    if (spelling != null) {
      final int at = name.indexOf(word);
      final String suggested =
          name.substring(0, at) + spelling + name.substring(at + word.length);
      return '`$name` starts with `$word`, which is not a verb: '
          'name it `$suggested`.';
    }
    return '`$name` should start with a verb that says what it does '
        '(load, build, find…), but `$word` is not one. If `$word` is a verb '
        'here, add it to `extraVerbs`; if `$name` reads a value without '
        'computing it, make it a getter.';
  }

  /// Whether [type] is what a predicate or a test matcher returns: `bool`,
  /// `Future<bool>` or `Matcher`, nullable or not.
  bool _isPredicate(TypeAnnotation? type) {
    if (type is! NamedType || type.importPrefix != null) {
      return false;
    }
    final List<TypeAnnotation> arguments =
        type.typeArguments?.arguments ?? <TypeAnnotation>[];
    return switch (type.name.lexeme) {
      'bool' || 'Matcher' => arguments.isEmpty,
      'Future' => arguments.length == 1 && _isPredicate(arguments.single),
      _ => false,
    };
  }

  bool _isExempt(NodeList<Annotation> metadata) => metadata.any((
    Annotation a,
  ) {
    final String annotation = a.name.name;
    return annotation == 'override' ||
        rule.exemptAnnotations.contains(annotation);
  });
}
