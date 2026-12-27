import 'package:dart_lints/src/lint_rule_base.dart';
import 'package:dart_lints/src/rules/clean_arch/folder_suffixes.dart';
import 'package:dart_lints/src/rules/clean_arch/require_folder_suffix.dart';
import 'package:test/test.dart';

import '../naming_fixture.dart';

void main() {
  List<LintViolation> runWith(String source, {required String path}) =>
      NamingFixture().runParsed(
        RequireFolderSuffix(
          folders: <FolderSuffixes>[
            FolderSuffixes.fromMap(const <String, Object?>{
              'paths': 'lib/*/domain/repositories/*.dart',
              'suffixes': 'Repository',
            }),
            FolderSuffixes.fromMap(const <String, Object?>{
              'paths': 'lib/*/data/repositories/*.dart',
              'suffixes': 'RepositoryImpl',
            }),
            FolderSuffixes.fromMap(const <String, Object?>{
              'paths': <Object?>['lib/*/cubits/*.dart'],
              'suffixes': <Object?>['Cubit', 'State'],
            }),
          ],
        ),
        source,
        path: path,
      );

  const String contracts = 'lib/loans/domain/repositories/loan.dart';

  test('[partition] the folder decides which suffix passes', () {
    expect(runWith('class LoanRepository {}', path: contracts), isEmpty);
    expect(
      runWith('class LoanRepositoryImpl {}', path: contracts),
      hasLength(1),
    );
    expect(
      runWith(
        'class LoanRepositoryImpl {}',
        path: 'lib/loans/data/repositories/loan.dart',
      ),
      isEmpty,
    );
  });

  test('[partition] a folder with two suffixes takes either', () {
    expect(
      runWith(
        'class LoanCubit {}\nclass LoanState {}\nclass LoanBundle {}',
        path: 'lib/loans/cubits/loan_cubit.dart',
      ).single.message,
      contains('LoanBundle'),
    );
  });

  test('[partition] a listed suffix outside its folder is reported', () {
    expect(
      runWith('class LoanRepository {}', path: 'lib/loans/loan.dart'),
      hasLength(1),
    );
    expect(runWith('class LoanCard {}', path: 'lib/loans/loan.dart'), isEmpty);
  });

  test('[partition] mixins and extension types count, enums, extensions and '
      'private classes do not', () {
    expect(
      runWith(
        'mixin LoanMixin {}\nextension type LoanId(int value) {}',
        path: contracts,
      ),
      hasLength(2),
    );
    expect(
      runWith(
        'enum Loan { open }\nextension LoanX on int {}\nclass _Loan {}\n'
        'typedef LoanCallback = void Function();',
        path: contracts,
      ),
      isEmpty,
    );
  });
}
