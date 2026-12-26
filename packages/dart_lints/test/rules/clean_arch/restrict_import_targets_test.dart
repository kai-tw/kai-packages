import 'package:dart_lints/src/config/dart_lints_config_exception.dart';
import 'package:dart_lints/src/lint_rule_base.dart';
import 'package:dart_lints/src/rules/clean_arch/import_boundary.dart';
import 'package:dart_lints/src/rules/clean_arch/restrict_import_targets.dart';
import 'package:test/test.dart';

import '../naming_fixture.dart';

void main() {
  List<LintViolation> runWith(String directive, {required String path}) =>
      NamingFixture().runParsed(
        RestrictImportTargets(
          packageName: 'myapp',
          capsules: const <String>['lib/features/*', 'lib/core/*'],
          boundaries: <ImportBoundary>[
            ImportBoundary(
              from: const <String>['lib/app/routers/app_router.dart'],
              to: const <String>['lib/features/*/build_router.dart'],
            ),
            ImportBoundary(
              from: const <String>['lib/app/**'],
              to: const <String>['lib/app/**', 'lib/core/**'],
            ),
            ImportBoundary(
              from: const <String>['lib/features/*/domain/**'],
              to: const <String>['<capsule>/domain/**', 'lib/core/*/domain/**'],
            ),
          ],
        ),
        directive,
        path: path,
      );

  const String entity = 'lib/features/loans/domain/entities/loan.dart';

  test('[partition] the same capsule passes, another one is reported', () {
    expect(
      runWith(
        "import 'package:myapp/features/loans/domain/a.dart';",
        path: entity,
      ),
      isEmpty,
    );
    expect(
      runWith(
        "import 'package:myapp/features/members/domain/a.dart';",
        path: entity,
      ),
      hasLength(1),
    );
  });

  test('[boundary] a capsule whose name starts with this one is another '
      'capsule', () {
    expect(
      runWith(
        "import 'package:myapp/features/loans_history/domain/a.dart';",
        path: entity,
      ),
      hasLength(1),
    );
  });

  test('[partition] a layer the boundary leaves out is reported', () {
    expect(
      runWith(
        "import 'package:myapp/features/loans/data/a.dart';",
        path: entity,
      ),
      hasLength(1),
    );
    expect(
      runWith("import 'package:myapp/core/clock/domain/a.dart';", path: entity),
      isEmpty,
    );
  });

  test('[partition] a relative import and an export are checked too', () {
    expect(
      runWith("import '../../data/a.dart';", path: entity),
      hasLength(1),
    );
    expect(runWith("import '../a.dart';", path: entity), isEmpty);
    expect(
      runWith(
        "export 'package:myapp/features/loans/data/a.dart';",
        path: entity,
      ),
      hasLength(1),
    );
  });

  test('[partition] dart: and other packages are left alone', () {
    expect(
      runWith(
        "import 'dart:io';\nimport 'package:other/data/a.dart';",
        path: entity,
      ),
      isEmpty,
    );
  });

  test('[decision] the first matching boundary decides, not a later one', () {
    const String page = "import 'package:myapp/features/loans/a.dart';";
    const String router =
        "import 'package:myapp/features/loans/build_router.dart';";
    expect(
      runWith(router, path: 'lib/app/routers/app_router.dart'),
      isEmpty,
    );
    expect(
      runWith(page, path: 'lib/app/routers/app_router.dart'),
      hasLength(1),
    );
    expect(runWith(router, path: 'lib/app/app.dart'), hasLength(1));
  });

  test('[boundary] a file no boundary covers is not checked', () {
    expect(
      runWith(
        "import 'package:myapp/features/loans/a.dart';",
        path: 'lib/main.dart',
      ),
      isEmpty,
    );
  });

  test('[partition] every file of a conditional import is checked', () {
    final RestrictImportTargets rule = RestrictImportTargets(
      packageName: 'myapp',
      boundaries: <ImportBoundary>[
        ImportBoundary(
          from: const <String>['lib/core/**'],
          to: const <String>['lib/core/**'],
        ),
      ],
    );
    final List<LintViolation> violations = NamingFixture().runParsed(
      rule,
      "import 'package:myapp/core/a.dart' "
      "if (dart.library.io) 'package:myapp/features/loans/b.dart' "
      "if (dart.library.js_interop) 'package:myapp/core/c.dart';",
      path: 'lib/core/d.dart',
    );
    expect(violations, hasLength(1));
    expect(violations.single.message, contains('lib/features/loans/b.dart'));
  });

  test('[boundary] <capsule> outside every capsule matches nothing', () {
    final RestrictImportTargets rule = RestrictImportTargets(
      packageName: 'myapp',
      boundaries: <ImportBoundary>[
        ImportBoundary(
          from: const <String>['lib/app/**'],
          to: const <String>['<capsule>/domain/**'],
        ),
      ],
    );
    expect(
      NamingFixture().runParsed(
        rule,
        "import 'package:myapp/app/domain/a.dart';",
        path: 'lib/app/app.dart',
      ),
      hasLength(1),
    );
  });

  test('[boundary] an entry with a missing or misspelled key is a config '
      'error', () {
    for (final Map<String, Object?> entry in <Map<String, Object?>>[
      <String, Object?>{'from': 'lib/**'},
      <String, Object?>{'from': 'lib/**', 'to': <Object?>[]},
      <String, Object?>{'from': 'lib/**', 'to': 'lib/**', 'form': 'lib/**'},
    ]) {
      expect(
        () => ImportBoundary.fromMap(entry),
        throwsA(isA<DartLintsConfigException>()),
        reason: '$entry',
      );
    }
  });
}
