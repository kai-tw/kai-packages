import 'package:dart_lints/src/lint_rule_base.dart';
import 'package:dart_lints/src/rules/clean_arch/require_feature_prefix.dart';
import 'package:test/test.dart';

import '../naming_fixture.dart';

void main() {
  List<LintViolation> runWith(
    String source, {
    String path = 'lib/features/gift_card/domain/entities/a.dart',
  }) => NamingFixture().runParsed(RequireFeaturePrefix(), source, path: path);

  test('[partition] the folder name in upper camel case passes', () {
    expect(runWith('class GiftCardBalance {}\nenum GiftCard { a }'), isEmpty);
  });

  test('[partition] any other start is reported, on every kind of type', () {
    expect(
      runWith(
        'class CardBalance {}\nenum CardKind { a }\nmixin CardMixin {}\n'
        'class BlueGiftCard {}',
      ),
      hasLength(4),
    );
  });

  test('[boundary] the name has to end where a word ends', () {
    expect(runWith('class GiftCards {}'), hasLength(1));
    expect(runWith('class GiftCard2Balance {}'), isEmpty);
  });

  test('[partition] private types and extensions are left alone', () {
    expect(runWith('class _Row {}\nextension Rows on int {}'), isEmpty);
  });

  test('[boundary] a file outside a feature is not checked', () {
    const String source = 'class CardBalance {}';
    expect(runWith(source, path: 'lib/core/cards/a.dart'), isEmpty);
    expect(runWith(source, path: 'lib/features/a.dart'), isEmpty);
    expect(runWith(source, path: 'lib/features_old/x/a.dart'), isEmpty);
  });
}
