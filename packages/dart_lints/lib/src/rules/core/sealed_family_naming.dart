import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

import '../../lint_rule_base.dart';
import 'name_words.dart';

/// Requires every direct subtype of a `sealed` class to carry its family's
/// name: the base's category words in front, the base's kind word at the end.
///
/// A sealed family is closed, and a reader meeting one member anywhere — a
/// `switch` arm, a log line, a stack frame — should be able to tell which
/// family it belongs to from its name alone. The base `ConnectionFailure`
/// reads as category `Connection`, kind `Failure` (see [NameWords]); so a
/// member reads `Connection<case>Failure`.
///
/// A base with a single word (`Failure`) has no category, and only the kind
/// is required. The member must add at least one word: a subtype named
/// exactly like its base is not a case of it.
///
/// A kind of more than one word is listed in [kinds]. With `ViewData` there,
/// the base `LoanRowViewData` is the `ViewData` kind of the category `LoanRow`,
/// and a member is a `LoanRowHeaderViewData`. Without it the kind is `Data`,
/// and the member would have to be a `LoanRowViewHeaderData`.
///
/// **Bad:**
/// ```dart
/// sealed class ConnectionFailure {}
/// class TimeoutFailure extends ConnectionFailure {}
/// class ConnectionTimeout extends ConnectionFailure {}
/// ```
///
/// **Good:**
/// ```dart
/// sealed class ConnectionFailure {}
/// class ConnectionTimeoutFailure extends ConnectionFailure {}
/// ```
class SealedFamilyNaming extends ResolvedLintRule {
  SealedFamilyNaming({List<String>? kinds}) : kinds = kinds ?? const <String>[];

  /// The project's kinds of more than one word, such as `ViewData`. The
  /// longest one a base's name ends in is its kind.
  final List<String> kinds;

  @override
  String get name => 'sealed_family_naming';

  @override
  String get description =>
      'A direct subtype of a sealed class starts with its category words and '
      'ends with its kind word.';

  @override
  ResolvedLintVisitor createResolvedVisitor(
    String filePath,
    ResolvedUnitResult resolvedUnit,
  ) => _Visitor(filePath, resolvedUnit, <NameWords>[
    for (final String kind in kinds) NameWords(kind),
  ]);
}

class _Visitor extends ResolvedLintVisitor {
  _Visitor(super.filePath, super.resolvedUnit, this.kinds);

  final List<NameWords> kinds;

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    final ClassElement? element = node.declaredFragment?.element;
    if (element != null) {
      _check(node, element);
    }
    super.visitClassDeclaration(node);
  }

  void _check(ClassDeclaration node, ClassElement element) {
    final NameWords member = NameWords(node.namePart.typeName.lexeme);
    for (final InterfaceType parent in _listDirectSupertypes(element)) {
      final InterfaceElement base = parent.element;
      if (base is! ClassElement || !base.isSealed) {
        continue;
      }
      final NameWords family = NameWords(base.name ?? '');
      final int kindLength = _countKindWords(family);
      if (_belongs(member, family, kindLength)) {
        continue;
      }
      final int split = family.words.length - kindLength;
      final String category = family.words.sublist(0, split).join();
      final String kind = family.words.sublist(split).join();
      report(
        ruleName: 'sealed_family_naming',
        message:
            '${member.name} is a direct subtype of sealed ${family.name}, so '
            "its name starts with '$category' and ends with "
            "'$kind', with the case in between: "
            '$category<Case>$kind. A member named '
            'otherwise cannot be traced to its family at a switch arm, a log '
            'line or a stack frame.',
        offset: node.namePart.typeName.offset,
      );
      // One report per class: a class under two sealed bases that fits
      // neither has one naming problem to solve, not two.
      return;
    }
  }

  /// Word by word, not character by character: `ConnectionsTimeoutFailure`
  /// does not start with the category `Connection`.
  static bool _belongs(NameWords member, NameWords family, int kindLength) {
    if (member.words.length <= family.words.length) {
      return false;
    }
    final int categoryLength = family.words.length - kindLength;
    return _matchesAt(member, 0, family.words.sublist(0, categoryLength)) &&
        _endsIn(member, family.words.sublist(categoryLength));
  }

  /// How many of [family]'s last words are its kind: those of the longest of
  /// [kinds] it ends in, or one.
  int _countKindWords(NameWords family) {
    int longest = 1;
    for (final NameWords kind in kinds) {
      if (kind.words.length > longest && _endsIn(family, kind.words)) {
        longest = kind.words.length;
      }
    }
    return longest;
  }

  static bool _endsIn(NameWords name, List<String> words) =>
      name.words.length >= words.length &&
      _matchesAt(name, name.words.length - words.length, words);

  static bool _matchesAt(NameWords name, int start, List<String> words) {
    for (int i = 0; i < words.length; i++) {
      if (name.words[start + i] != words[i]) {
        return false;
      }
    }
    return true;
  }

  static Iterable<InterfaceType> _listDirectSupertypes(ClassElement element) =>
      <InterfaceType>[
        ?element.supertype,
        ...element.interfaces,
        ...element.mixins,
      ];
}
