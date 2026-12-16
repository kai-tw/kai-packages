import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/source/line_info.dart';

import '../../lint_rule_base.dart';

/// Reports a function, method, or constructor whose cyclomatic complexity
/// exceeds [warnComplexity] (a warning) or [maxComplexity] (an error).
///
/// **Two lines, not one.** A single hard limit low enough to catch the
/// genuinely tangled function also catches the function that is long only
/// because its problem has many cases, and the cheapest way past it is to
/// split code that reads better whole. So the lower line, [warnComplexity],
/// only marks a function for a reviewer to look at, and the higher one,
/// [maxComplexity], fails the run where a function is almost certainly too
/// complex.
///
/// Cyclomatic complexity (McCabe, 1976) counts the independent paths through
/// a unit of code: start at 1 for the unit itself, add 1 for every branch
/// point. It is the structural half of Savoia & Evans's CRAP metric
/// (`CC² × (1 − cov)³ + CC`) — at 100% coverage the coverage term vanishes
/// and CRAP degenerates to plain CC, which is exactly the number this rule
/// computes. The other half, per-function coverage, needs a coverage format
/// this rule does not consume; that stays a separate concern until a
/// coverage strategy is chosen. A high number here does not by itself mean
/// untested code, but it does mean an expensive one to test completely: each
/// added path is one more a test suite has to actually exercise, not just
/// import.
///
/// **Branch points counted**, each worth 1: `if` (statement or collection
/// element), `for` (statement or collection element, C-style or `for-in`),
/// `while`, `do-while`, `catch` (each clause on a `try`), a `switch` `case`
/// with a value or pattern, `&&`, `||`, `??`, the `?:` ternary, and a
/// null-aware access (`?.` / `?[]`). A pattern-match guard (`case ... when
/// ...`) — on an `if`, a `switch` case, or a `switch` expression arm — adds
/// one more on top of the case or `if` it guards, since the guard is a
/// second condition gating the same branch. A `switch` statement's `default`
/// and a `switch` expression's wildcard (`_ =>`) arm are not counted: unlike
/// every case before them, they test nothing new, the same reasoning that
/// excludes an `if` with no `else` from needing a phantom second branch.
///
/// **`??` has one exemption: `field ?? this.field`.** When both sides are a
/// bare name or one level of property access — no call, no further
/// chaining — it does not count. This is `copyWith`'s entire body for a
/// data class: N fields, N copies of the exact same idiom, and unlike N
/// genuinely different conditions, those branches are not independent
/// evidence a test suite has to earn one at a time. One call with every
/// field provided covers every site's "use the new value" side at once;
/// one bare `copyWith()` covers every site's "keep the old value" side at
/// once — the branches are perfectly correlated because they are the same
/// idiom repeated, not N different behaviours, and there is no extract-
/// method split available either (moving `field ?? this.field` into its
/// own one-line helper per field relocates the same total count, it does
/// not reduce it). The moment either side is a call or two levels deep
/// (`title.hashCode`, `this.title.abs()`), this is no longer "keep the
/// field unchanged" — it goes back to counting normally. A `T? Function()?`
/// "thunk" used to distinguish "not provided" from "explicitly cleared"
/// (`field != null ? field() : this.field`) is a ternary, not a `??`, and
/// this exemption never touches it — that third state is real, field-
/// specific behaviour a plain `??` cannot even express, so it keeps its own
/// branch point same as before.
///
/// **Each function, method, constructor, and closure is its own unit.** A
/// closure passed to `.map` or a `builder:` callback is not folded into its
/// enclosing method's count — Dart's heavy use of inline closures (widget
/// builders especially) means doing that would let the actual complexity
/// hide behind a method that reads as simple, and would also let a method
/// duck the rule entirely by moving its branching into an argument. A local
/// function or a closure nested inside another one is, in turn, not folded
/// into *its* enclosing unit — every function-shaped node reports for
/// itself, independently, at its own location.
///
/// **[maxComplexity] has no default — it is a required option.** The
/// threshold is a judgment call: Uncle Bob's own numbers (4 for a human
/// review, 6 relaxed for a generated function) assume the coverage term is
/// actually zero, i.e. 100% coverage, which a Flutter UI layer often cannot
/// reach. A single number for a whole project bakes in one answer to that
/// tension; `dart_lints.yaml`'s per-`areas` `optionOverrides` already lets
/// `domain/` and `presentation/` carry different values without any change
/// to this rule, so the deliberate choice here is to force that decision
/// into config rather than pick a number this rule ships opinions about.
///
/// **[exemptFlatDispatch] (default `true`): a "flat dispatch" unit
/// is never reported, however many arms it has.** A unit qualifies only when
/// its ENTIRE body — after skipping any leading local declarations that are
/// themselves branch-free — is exactly one `switch` (statement or
/// expression) or `try`/`catch`, with a branch-free scrutinee (or
/// branch-free try body and `finally` block), no pattern guard on any arm,
/// and every arm's own code free of branch points. Nothing may precede it
/// except those branch-free locals, and nothing may follow it — not even a
/// single leading `if (cond) return;` guard: split the guard into its own
/// method and let the flat dispatch be the whole of what remains, rather
/// than teaching this rule to tell a harmless guard apart from one that
/// isn't (`error-handling.md §Catching`'s "extract a helper" already
/// prescribes exactly that split for a guarded catch-chain).
///
/// This is a narrower, weaker-grounded claim than the `??` exemption above.
/// That one holds because a data class's `field ?? this.field` branches are
/// the same idiom repeated — perfectly correlated, so one test earns all of
/// them. A flat dispatch's arms are usually NOT that: `icon => switch (this)
/// { A => iconA, B => iconB, ... }` maps 8 enum values to 8 genuinely
/// different icons, and a wrong icon for `B` is a bug independent of a wrong
/// icon for `A`. The exemption holds anyway, on two different grounds: (1)
/// Dart has no multi-type `catch`, so an exhaustive catch-chain's arm count
/// is a language-shape floor — there is no lower-complexity equivalent to
/// reach for; (2) for a pure one-arm-per-value mapping, a single
/// parametrized test iterating every enum value exercises all N arms for
/// the authoring cost of one, unlike a function whose paths interact and
/// each need their own scenario. Because the argument is narrower and has
/// not been validated against every consuming project, a project can still
/// turn it off with `exemptFlatDispatch: false`.
///
/// **Bad — five independent paths hiding behind one method:**
/// ```dart
/// String describe(User? user) {
///   if (user == null) return 'unknown';
///   final String name = user.nickname ?? user.legalName ?? 'anonymous';
///   return user.isVerified && user.age >= 18 ? '$name (adult)' : name;
/// }
/// ```
///
/// **Good — the branching splits along its own seams:**
/// ```dart
/// String describe(User? user) {
///   if (user == null) return 'unknown';
///   return _label(user);
/// }
///
/// String _label(User user) {
///   final String name = user.nickname ?? user.legalName ?? 'anonymous';
///   return user.isVerified && user.age >= 18 ? '$name (adult)' : name;
/// }
/// ```
class AvoidHighCyclomaticComplexity extends LintRule {
  AvoidHighCyclomaticComplexity({
    required this.maxComplexity,
    this.warnComplexity,
    this.exemptFlatDispatch = true,
  }) : assert(
         warnComplexity == null || warnComplexity < maxComplexity,
         'warnComplexity must be below maxComplexity',
       );

  /// The highest complexity a unit may have without an error. Not optional —
  /// see the class doc for why this rule ships no default.
  final int maxComplexity;

  /// The highest complexity a unit may have without a warning. Null reports
  /// nothing below [maxComplexity].
  final int? warnComplexity;

  /// See the class doc's [exemptFlatDispatch] section. On by default.
  final bool exemptFlatDispatch;

  @override
  String get name => 'avoid_high_cyclomatic_complexity';

  @override
  String get description =>
      "Avoid a function whose cyclomatic complexity exceeds the project's "
      'configured max — each independent path through it is one more a '
      'test suite has to actually exercise.';

  @override
  LintVisitor createVisitor(
    String filePath,
    LineInfo lineInfo,
    String source,
  ) => _Visitor(
    filePath,
    lineInfo,
    source,
    maxComplexity,
    warnComplexity,
    exemptFlatDispatch,
  );
}

class _Visitor extends LintVisitor {
  _Visitor(
    super.filePath,
    super.lineInfo,
    super.source,
    this.maxComplexity,
    this.warnComplexity,
    this.exemptFlatDispatch,
  );

  final int maxComplexity;
  final int? warnComplexity;
  final bool exemptFlatDispatch;

  /// The nearest enclosing named unit, for labelling a closure's report —
  /// `null` at the top level, where a closure has no better description.
  String? _enclosingLabel;

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    _measure(
      node.functionExpression.body,
      "'${node.name.lexeme}'",
      node.name.offset,
    );
    final String? outer = _enclosingLabel;
    _enclosingLabel = node.name.lexeme;
    super.visitFunctionDeclaration(node);
    _enclosingLabel = outer;
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    _measure(node.body, "'${node.name.lexeme}'", node.name.offset);
    final String? outer = _enclosingLabel;
    _enclosingLabel = node.name.lexeme;
    super.visitMethodDeclaration(node);
    _enclosingLabel = outer;
  }

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) {
    final String label = _labelConstructor(node);
    _measure(node.body, "'$label'", _locateConstructor(node));
    final String? outer = _enclosingLabel;
    _enclosingLabel = label;
    super.visitConstructorDeclaration(node);
    _enclosingLabel = outer;
  }

  /// `C` for an unnamed constructor, `C.named` for a named one.
  String _labelConstructor(ConstructorDeclaration node) {
    final String? ctorName = node.name?.lexeme;
    final String typeName = _readConstructorTypeName(node);
    return ctorName == null ? typeName : '$typeName.$ctorName';
  }

  /// The class a constructor belongs to. `typeName` is null only for a
  /// constructor written with `new` or `factory` and no class name, so the
  /// enclosing declaration names it instead.
  static String _readConstructorTypeName(ConstructorDeclaration node) =>
      node.typeName?.name ??
      switch (node.thisOrAncestorOfType<CompilationUnitMember>()) {
        ClassDeclaration(:final ClassNamePart namePart) ||
        EnumDeclaration(:final ClassNamePart namePart) ||
        ExtensionTypeDeclaration(
          :final ClassNamePart namePart,
        ) => namePart.typeName.lexeme,
        _ => 'constructor',
      };

  /// The constructor's own name token when present, else its type name, else
  /// the keyword that opens it — an unnamed constructor still has to anchor
  /// its report somewhere.
  int _locateConstructor(ConstructorDeclaration node) =>
      node.name?.offset ?? node.typeName?.offset ?? node.offset;

  @override
  void visitFunctionExpression(FunctionExpression node) {
    // The wrapper FunctionExpression every FunctionDeclaration carries is
    // already measured via visitFunctionDeclaration above — only a genuine
    // closure literal is its own unit here.
    if (node.parent is! FunctionDeclaration) {
      final String label = _enclosingLabel == null
          ? 'this closure'
          : "the closure in '$_enclosingLabel'";
      _measure(node.body, label, node.offset);
    }
    super.visitFunctionExpression(node);
  }

  void _measure(FunctionBody body, String label, int offset) {
    if (body is EmptyFunctionBody) {
      return;
    }
    final _ComplexityCounter counter = _ComplexityCounter();
    body.accept(counter);
    final int complexity = counter.complexity;
    final bool overMax = complexity > maxComplexity;
    final int? warnAt = warnComplexity;
    if (!overMax && (warnAt == null || complexity <= warnAt)) {
      return;
    }
    if (exemptFlatDispatch && _isFlatDispatch(body)) {
      return;
    }
    final int limit = overMax ? maxComplexity : warnAt!;
    report(
      ruleName: 'avoid_high_cyclomatic_complexity',
      message: overMax
          ? '$label has cyclomatic complexity $complexity, over the '
                'configured max of $limit. Each independent path needs its '
                'own test — split it, or extract a piece with its own name '
                'and its own tests.'
          : '$label has cyclomatic complexity $complexity, over the '
                'warning line of $limit. If it is hard to follow, split it; '
                'if its cases are simply many, leave it.',
      offset: offset,
      severity: overMax ? LintSeverity.error : LintSeverity.warning,
    );
  }

  // ── exemptFlatDispatch shape check ──────────────────────────────────────
  //
  // Only ever consulted once `_measure` has already found the unit over the
  // cap, so none of this runs (and none of it needs to be fast) on the
  // common case.

  /// True when [body] is nothing but one exhaustive switch or try/catch —
  /// see the class doc's [AvoidHighCyclomaticComplexity.exemptFlatDispatch]
  /// section for exactly what that requires. Split across three named
  /// pieces below — the shape this rule's own message asks for — rather
  /// than one function walking every case itself.
  bool _isFlatDispatch(FunctionBody body) {
    if (body is ExpressionFunctionBody) {
      final Expression e = body.expression;
      return e is SwitchExpression && _isCleanSwitchExpression(e);
    }
    if (body is! BlockFunctionBody) {
      return false;
    }
    return _isFlatDispatchBlock(body.block.statements);
  }

  /// True when [statements] — after skipping any leading local declarations
  /// that are themselves branch-free — end in exactly one clean dispatch
  /// statement.
  bool _isFlatDispatchBlock(NodeList<Statement> statements) {
    if (statements.isEmpty) {
      return false;
    }
    int i = 0;
    while (i < statements.length - 1 &&
        statements[i] is VariableDeclarationStatement &&
        _hasNoBranches(statements[i])) {
      i++;
    }
    if (i != statements.length - 1) {
      // Either more than one non-local statement precedes the last one, or a
      // leading local itself has a branch — either way, the dispatch is not
      // the whole story.
      return false;
    }
    return _isCleanDispatchStatement(statements[i]);
  }

  /// True when [statement] is itself one clean switch or try/catch — the
  /// three shapes a flat dispatch's final statement may take.
  bool _isCleanDispatchStatement(Statement statement) {
    if (statement is ReturnStatement) {
      final Expression? e = statement.expression;
      return e is SwitchExpression && _isCleanSwitchExpression(e);
    }
    if (statement is SwitchStatement) {
      return _isCleanSwitchStatement(statement);
    }
    if (statement is TryStatement) {
      return _isCleanTry(statement);
    }
    return false;
  }

  bool _isCleanSwitchExpression(SwitchExpression node) {
    if (!_hasNoBranches(node.expression)) {
      return false;
    }
    for (final SwitchExpressionCase c in node.cases) {
      if (c.guardedPattern.whenClause != null) {
        return false;
      }
      if (!_hasNoBranches(c.expression)) {
        return false;
      }
    }
    return true;
  }

  bool _isCleanSwitchStatement(SwitchStatement node) {
    if (!_hasNoBranches(node.expression)) {
      return false;
    }
    for (final SwitchMember member in node.members) {
      if (member is SwitchPatternCase &&
          member.guardedPattern.whenClause != null) {
        return false;
      }
      if (!_hasNoBranchesAmong(member.statements)) {
        return false;
      }
    }
    return true;
  }

  bool _isCleanTry(TryStatement node) {
    if (node.catchClauses.isEmpty) {
      return false;
    }
    if (!_hasNoBranches(node.body)) {
      return false;
    }
    final Block? finallyBlock = node.finallyBlock;
    if (finallyBlock != null && !_hasNoBranches(finallyBlock)) {
      return false;
    }
    for (final CatchClause c in node.catchClauses) {
      if (!_hasNoBranches(c.body)) {
        return false;
      }
    }
    return true;
  }

  /// True when [node] contributes no branch points of its own — reuses
  /// [_ComplexityCounter] rather than a second detector, so "does this
  /// scrutinee / arm / try body hide a branch" is answered by the exact same
  /// logic that answers "how complex is this function", never a hand-rolled
  /// duplicate that could drift from it.
  bool _hasNoBranches(AstNode node) => _hasNoBranchesAmong(<AstNode>[node]);

  bool _hasNoBranchesAmong(Iterable<AstNode> nodes) {
    final _ComplexityCounter counter = _ComplexityCounter();
    for (final AstNode node in nodes) {
      node.accept(counter);
    }
    return counter.complexity == 1;
  }
}

/// Counts branch points in one function body, stopping at any nested
/// function-shaped node — those are separate units, measured on their own by
/// the outer [_Visitor], and must not be double-counted here.
class _ComplexityCounter extends RecursiveAstVisitor<void> {
  int complexity = 1;

  static const Set<String> _branchingOperators = <String>{'&&', '||'};

  void _guard(GuardedPattern guardedPattern) {
    if (guardedPattern.whenClause != null) {
      complexity++;
    }
  }

  @override
  void visitIfStatement(IfStatement node) {
    complexity++;
    final CaseClause? caseClause = node.caseClause;
    if (caseClause != null) {
      _guard(caseClause.guardedPattern);
    }
    super.visitIfStatement(node);
  }

  @override
  void visitIfElement(IfElement node) {
    complexity++;
    final CaseClause? caseClause = node.caseClause;
    if (caseClause != null) {
      _guard(caseClause.guardedPattern);
    }
    super.visitIfElement(node);
  }

  @override
  void visitForStatement(ForStatement node) {
    complexity++;
    super.visitForStatement(node);
  }

  @override
  void visitForElement(ForElement node) {
    complexity++;
    super.visitForElement(node);
  }

  @override
  void visitWhileStatement(WhileStatement node) {
    complexity++;
    super.visitWhileStatement(node);
  }

  @override
  void visitDoStatement(DoStatement node) {
    complexity++;
    super.visitDoStatement(node);
  }

  @override
  void visitCatchClause(CatchClause node) {
    complexity++;
    super.visitCatchClause(node);
  }

  @override
  void visitSwitchCase(SwitchCase node) {
    complexity++;
    super.visitSwitchCase(node);
  }

  @override
  void visitSwitchPatternCase(SwitchPatternCase node) {
    complexity++;
    _guard(node.guardedPattern);
    super.visitSwitchPatternCase(node);
  }

  @override
  void visitSwitchExpressionCase(SwitchExpressionCase node) {
    if (node.guardedPattern.pattern is! WildcardPattern) {
      complexity++;
    }
    _guard(node.guardedPattern);
    super.visitSwitchExpressionCase(node);
  }

  @override
  void visitBinaryExpression(BinaryExpression node) {
    final String operator = node.operator.lexeme;
    if (operator == '??') {
      if (!_isSimpleAccess(node.leftOperand) ||
          !_isSimpleAccess(node.rightOperand)) {
        complexity++;
      }
    } else if (_branchingOperators.contains(operator)) {
      complexity++;
    }
    super.visitBinaryExpression(node);
  }

  /// A bare name (`title`), `this`, or one level of property access off
  /// either (`this.title`, `other.title`) — no call, no further chaining.
  ///
  /// This is `??`'s one exemption: `field ?? this.field`, repeated once per
  /// field, is `copyWith`'s entire body for a data class with N fields —
  /// and unlike N genuinely different conditions, these branches are not
  /// independent evidence a test suite has to earn one at a time. A test
  /// that passes every field covers every site's "use the new value" side
  /// at once; a bare `copyWith()` covers every site's "keep the old value"
  /// side at once — the branches are perfectly correlated because they are
  /// the same idiom repeated, not N different behaviours. `this.title` (a
  /// bare field) and `title.hashCode` or `this.title.abs()` (a call, or two
  /// levels deep) are different claims — the moment a call or a second
  /// level of chaining appears, this is no longer "keep the field
  /// unchanged," so it goes back to counting normally.
  bool _isSimpleAccess(Expression e) {
    if (e is SimpleIdentifier || e is ThisExpression) {
      return true;
    }
    if (e is PrefixedIdentifier) {
      return _isBareReference(e.prefix);
    }
    if (e is PropertyAccess && e.target != null) {
      return _isBareReference(e.target!);
    }
    return false;
  }

  bool _isBareReference(Expression e) =>
      e is SimpleIdentifier || e is ThisExpression;

  @override
  void visitConditionalExpression(ConditionalExpression node) {
    complexity++;
    super.visitConditionalExpression(node);
  }

  @override
  void visitPropertyAccess(PropertyAccess node) {
    if (node.isNullAware) {
      complexity++;
    }
    super.visitPropertyAccess(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.isNullAware) {
      complexity++;
    }
    super.visitMethodInvocation(node);
  }

  @override
  void visitIndexExpression(IndexExpression node) {
    if (node.isNullAware) {
      complexity++;
    }
    super.visitIndexExpression(node);
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    // A local function is its own unit — do not descend.
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {
    // A closure literal is its own unit — do not descend.
  }
}
