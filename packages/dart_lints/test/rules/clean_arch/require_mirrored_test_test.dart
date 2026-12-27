import 'dart:io';

import 'package:dart_lints/src/lint_rule_base.dart';
import 'package:dart_lints/src/rules/clean_arch/require_mirrored_test.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../naming_fixture.dart';

void main() {
  Future<List<LintViolation>> runAt(String path) {
    final NamingFixture fixture = NamingFixture();
    for (final String source in <String>[
      'lib/main.dart',
      'lib/loans/loan.dart',
    ]) {
      File(p.join(fixture.root.path, source)).createSync(recursive: true);
    }
    return fixture.runResolved(
      RequireMirroredTest(),
      'void main() {}',
      path: path,
    );
  }

  test('[partition] a test at the path of its file passes', () async {
    expect(await runAt('test/loans/loan_test.dart'), isEmpty);
    expect(await runAt('test/main_test.dart'), isEmpty);
  });

  test('[partition] words after the file name are allowed', () async {
    expect(await runAt('test/loans/loan_late_fee_test.dart'), isEmpty);
  });

  test('[boundary] a longer word is not the file name', () async {
    expect(await runAt('test/loans/loans_test.dart'), hasLength(1));
  });

  test('[partition] a folder or name with no source is reported', () async {
    expect(await runAt('test/loan_test.dart'), hasLength(1));
    expect(await runAt('test/contracts/loan_test.dart'), hasLength(1));
  });

  test('[partition] shared code passes only in the helper folder', () async {
    expect(await runAt('test/helpers/fake_loan.dart'), isEmpty);
    expect(await runAt('test/helpers/loans/fake_loan.dart'), isEmpty);
    expect(await runAt('test/loans/fake_loan.dart'), hasLength(1));
  });

  test('[partition] flutter_test_config.dart and source files are left '
      'alone', () async {
    expect(await runAt('test/loans/flutter_test_config.dart'), isEmpty);
    expect(await runAt('lib/members/member.dart'), isEmpty);
  });
}
