import 'package:dart_lints/src/lint_rule_base.dart';
import 'package:dart_lints/src/rules/core/function_verb_naming.dart';
import 'package:test/test.dart';

import '../naming_fixture.dart';

void main() {
  late NamingFixture fixture;

  setUp(() => fixture = NamingFixture());

  List<LintViolation> runLint(
    String source, {
    List<String>? extraVerbs,
    List<String>? prefixes,
    List<String>? exemptAnnotations,
  }) => fixture.runParsed(
    FunctionVerbNaming(
      extraVerbs: extraVerbs,
      prefixes: prefixes,
      exemptAnnotations: exemptAnnotations,
    ),
    source,
  );

  Set<String> collectReported(
    String source, {
    List<String>? extraVerbs,
    List<String>? prefixes,
    List<String>? exemptAnnotations,
  }) => collectReportedNames(
    runLint(
      source,
      extraVerbs: extraVerbs,
      prefixes: prefixes,
      exemptAnnotations: exemptAnnotations,
    ),
    source,
  );

  group('a function name must start with a verb', () {
    test('[partition] a noun name is reported, a verb name is not', () {
      expect(
        collectReported(
          'class C {\n'
          '  List<int> loadScores() => <int>[];\n'
          '  List<int> scores() => <int>[];\n'
          '}',
        ),
        <String>{'scores'},
      );
    });

    test('[partition] the first word is read after a leading `_` or `\$`', () {
      expect(
        collectReported(
          'void _buildRow() {}\n'
          'void _row() {}\n'
          r'void $fetchAll() {}'
          '\n'
          r'void $all() {}',
        ),
        <String>{'_row', r'$all'},
      );
    });

    test('[partition] a name of one word is judged whole', () {
      expect(collectReported('void parse() {}\nvoid header() {}'), <String>{
        'header',
      });
    });

    test('[partition] top-level, static, extension and local functions '
        'are checked', () {
      expect(
        collectReported(
          'void summary() {\n'
          '  void total() {}\n'
          '}\n'
          'class C {\n  static void registry() {}\n}\n'
          'extension E on int {\n  int doubled() => this * 2;\n}\n'
          'mixin M {\n  void palette() {}\n}',
        ),
        <String>{'summary', 'total', 'registry', 'doubled', 'palette'},
      );
    });

    test('[partition] an abstract method is checked where it is declared', () {
      expect(
        collectReported(
          'abstract class Store {\n  Future<void> snapshotAll();\n'
          '  Future<int> size();\n}',
        ),
        <String>{'size'},
      );
    });
  });

  group('words that pass without being verbs', () {
    test('[partition] each default prefix passes', () {
      expect(
        collectReported(
          'class C {\n'
          '  bool isAtLeast(int n) => true;\n'
          '  bool areEqual(C o) => true;\n'
          '  bool wasSentBefore(int t) => true;\n'
          '  bool hasKey(String k) => true;\n'
          '  bool canPop(int depth) => true;\n'
          '  bool shouldRetry(int n) => true;\n'
          '  void onTap() {}\n'
          '  String toJson() => "";\n'
          '  C fromParts(int a) => this;\n'
          '  Stream<int> asStream() => const Stream<int>.empty();\n'
          '  static C of(Object context) => C();\n'
          '}',
        ),
        isEmpty,
      );
    });

    test('[boundary] `prefixes` replaces the default list', () {
      expect(
        collectReported(
          'void onTap() {}\nbool whenReady() => true;',
          prefixes: <String>['when'],
        ),
        <String>{'onTap'},
      );
    });

    test('[partition] `maybe` defers to the word after it', () {
      expect(
        collectReported(
          'class C {\n'
          '  bool maybePop() => true;\n'
          '  static C? maybeOf(Object context) => null;\n'
          '  C? maybeResult() => null;\n'
          '  void maybe() {}\n'
          '}',
        ),
        <String>{'maybeResult', 'maybe'},
      );
    });

    test('[partition] a third-person verb passes: `s`, `es` and `ies`', () {
      expect(
        collectReported(
          'bool holdsLock() => true;\n'
          'bool matchesAll() => true;\n'
          'bool carriesData() => true;\n'
          'bool containsKey(int k) => true;\n'
          'bool booksLeft() => true;\n'
          'bool cities() => true;',
        ),
        <String>{'booksLeft', 'cities'},
      );
    });

    test('[partition] a third-person verb passes on what a predicate or a '
        'matcher returns', () {
      expect(
        collectReported(
          'class Matcher {}\n'
          'Future<bool> existsOnDisk() async => true;\n'
          'bool? equalsZero() => null;\n'
          'Matcher throwsTimeout() => Matcher();\n'
          'maybe() {}',
        ),
        <String>{'maybe'},
      );
    });

    test('[partition] on anything else it is a plural noun', () {
      expect(
        collectReported(
          'List<int> scores() => <int>[];\n'
          'int recordsFor(int id) => 0;\n'
          'holdsLock() => true;',
        ),
        <String>{'scores', 'recordsFor', 'holdsLock'},
      );
    });
  });

  group('`extraVerbs`', () {
    test('[partition] adds to the built-in verbs without replacing them', () {
      expect(
        collectReported(
          'void transmogrifyAll() {}\nvoid loadAll() {}\nvoid all() {}',
          extraVerbs: <String>['transmogrify'],
        ),
        <String>{'all'},
      );
    });

    test('[partition] its third-person form passes too', () {
      expect(
        collectReported(
          'bool frobsAll() => true;',
          extraVerbs: <String>['frob'],
        ),
        isEmpty,
      );
    });
  });

  group('left alone', () {
    test('[partition] getters, setters and operators', () {
      expect(
        collectReported(
          'int get total => 0;\n'
          'set total(int v) {}\n'
          'class C {\n'
          '  int get count => 0;\n'
          '  set count(int v) {}\n'
          '  C operator +(C other) => this;\n'
          '}',
        ),
        isEmpty,
      );
    });

    test('[partition] an `@override`', () {
      expect(
        collectReported(
          'class C {\n'
          '  @override\n'
          '  String toString() => "";\n'
          '  @override\n'
          '  int get hashCode => 0;\n'
          '  @override\n'
          '  bool operator ==(Object o) => true;\n'
          '}\n'
          'class D extends C {\n  @override\n  String widgetLabel() => "";\n}',
        ),
        isEmpty,
      );
    });

    test('[partition] a top-level `main`, but not a method named `main`', () {
      expect(
        collectReported('void main() {}\nclass C {\n  void main() {}\n}'),
        <String>{'main'},
      );
      expect(
        runLint(
          'void main() {}\nclass C {\n  void main() {}\n}',
        ).single.line,
        3,
      );
    });

    test('[partition] a declaration with an exempt annotation', () {
      const String source =
          'const Object riverpod = Object();\n'
          '@riverpod\n'
          'int counterValue(Object ref) => 0;\n'
          '@Deprecated("x")\n'
          'int legacyValue() => 0;';
      expect(collectReported(source), <String>{'counterValue', 'legacyValue'});
      expect(
        collectReported(source, exemptAnnotations: <String>['riverpod']),
        <String>{'legacyValue'},
      );
    });

    test('[boundary] a name that starts with a capital', () {
      expect(collectReported('void Widget() {}'), isEmpty);
    });
  });

  group('the message', () {
    String readMessage(String source) => runLint(source).single.message;

    test('[partition] a squeezed phrasal verb gets its two-word spelling', () {
      expect(
        readMessage('void setupDatabase() {}'),
        contains('`setUpDatabase`'),
      );
      expect(readMessage('void _teardown() {}'), contains('`_tearDown`'));
      expect(readMessage('int lookupId() => 0;'), contains('`lookUpId`'));
    });

    test('[partition] an abbreviation gets the word spelled out', () {
      expect(readMessage('void initCache() {}'), contains('`initializeCache`'));
    });

    test('[partition] any other word points at `extraVerbs`', () {
      final String message = readMessage('int scoreboardTotal() => 0;');
      expect(message, contains('`scoreboard`'));
      expect(message, contains('extraVerbs'));
    });
  });

  group('the built-in verbs', () {
    test('[partition] hold no word that is mostly a noun in a name', () {
      for (final String noun in <String>[
        'name',
        'type',
        'page',
        'view',
        'offset',
        'stack',
        'book',
        'file',
        'status',
        'value',
      ]) {
        expect(
          FunctionVerbNaming().startsWithVerb('${noun}Of'),
          isFalse,
          reason: noun,
        );
      }
    });
  });
}
