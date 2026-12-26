import 'package:dart_lints/src/rules/core/require_enum_suffix.dart';
import 'package:test/test.dart';

import '../naming_fixture.dart';

void main() {
  test('[partition] a public enum ends in Enum; private enums and classes are '
      'left alone', () {
    expect(
      NamingFixture()
          .runParsed(
            RequireEnumSuffix(),
            'enum LoanStatusEnum { a }\nenum LoanStatus { a }\n'
            'enum _Step { a }\nclass Loan {}',
          )
          .single
          .message,
      contains('LoanStatus '),
    );
  });

  test('[partition] the suffix is configurable', () {
    expect(
      NamingFixture().runParsed(
        RequireEnumSuffix(suffix: 'Kind'),
        'enum LoanKind { a }',
      ),
      isEmpty,
    );
  });
}
