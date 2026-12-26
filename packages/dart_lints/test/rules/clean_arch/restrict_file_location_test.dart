import 'package:dart_lints/src/config/dart_lints_config_exception.dart';
import 'package:dart_lints/src/lint_rule_base.dart';
import 'package:dart_lints/src/rules/clean_arch/restrict_file_location.dart';
import 'package:test/test.dart';

import '../naming_fixture.dart';

void main() {
  List<LintViolation> runAt(String path, {List<String>? denied}) =>
      NamingFixture().runParsed(
        RestrictFileLocation(
          allowed: const <String>[
            'lib/main.dart',
            'lib/{core,features}/*/domain/{entities,use_cases}/*.dart',
            'lib/features/*/presentation/*/*.dart',
            'lib/features/*/presentation/*/{cubits,widgets}/*.dart',
          ],
          denied: denied,
        ),
        'int x = 0;',
        path: path,
      );

  test('[partition] a listed file and a listed folder pass', () {
    expect(runAt('lib/main.dart'), isEmpty);
    expect(runAt('lib/features/loans/domain/entities/loan.dart'), isEmpty);
    expect(runAt('lib/core/clock/domain/use_cases/tick.dart'), isEmpty);
  });

  test('[partition] a folder nobody listed is reported once', () {
    expect(
      runAt('lib/features/loans/domain/helpers/loan.dart'),
      hasLength(1),
    );
    expect(runAt('lib/shared/loan.dart'), hasLength(1));
  });

  test('[boundary] one level too shallow or too deep is reported', () {
    expect(runAt('lib/features/loans/domain/loan.dart'), hasLength(1));
    expect(
      runAt('lib/features/loans/domain/entities/open/loan.dart'),
      hasLength(1),
    );
  });

  test('[decision] denied takes a place back out of a wide pattern', () {
    const String path =
        'lib/features/loans/presentation/widgets/cubits/loan_cubit.dart';
    expect(runAt(path), isEmpty);
    expect(
      runAt(
        path,
        denied: <String>['lib/features/*/presentation/widgets/*/**'],
      ),
      hasLength(1),
    );
  });

  test('[boundary] an invalid pattern is a config error naming it', () {
    expect(
      () => RestrictFileLocation(allowed: const <String>['lib/{core']),
      throwsA(
        isA<DartLintsConfigException>().having(
          (DartLintsConfigException e) => e.message,
          'message',
          allOf(contains('restrict_file_location'), contains('lib/{core')),
        ),
      ),
    );
  });
}
