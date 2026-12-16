import 'package:design_mockups/design_mockups.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MockupFilters', () {
    const List<Locale> supported = <Locale>[Locale('zh', 'TW'), Locale('en')];

    MockupFilters makeFilters({
      Set<String> locales = const <String>{},
      Set<String> themes = const <String>{},
      Set<String> sizes = const <String>{},
      Set<String> states = const <String>{},
      Set<String> screens = const <String>{},
    }) => MockupFilters(
      spec: 'smoke',
      locales: locales,
      themes: themes,
      sizes: sizes,
      states: states,
      screens: screens,
    );

    test('an absent filter selects everything, which is not the same as an '
        'empty one', () {
      final MockupFilters all = makeFilters();
      expect(all.wantsSize('compact'), isTrue);
      expect(all.wantsState('anything'), isTrue);
      expect(all.wantsScreen('whatever'), isTrue);
    });

    test('a present filter selects only what it names', () {
      final MockupFilters narrowed = makeFilters(sizes: <String>{'compact'});
      expect(narrowed.wantsSize('compact'), isTrue);
      expect(narrowed.wantsSize('expanded'), isFalse);
    });

    test('locales fall back to the config default when none are asked for', () {
      expect(
        makeFilters().resolveLocales(supported, <String>['zh-TW']),
        <Locale>[const Locale('zh', 'TW')],
      );
    });

    test('a language tag matches case-insensitively', () {
      expect(
        makeFilters(
          locales: <String>{'ZH-tw'},
        ).resolveLocales(supported, const []),
        <Locale>[const Locale('zh', 'TW')],
      );
    });

    test('an unsupported locale throws rather than falling back', () {
      // A silent fallback renders a different locale than the one asked for,
      // and nothing in the output filename says so.
      expect(
        () => makeFilters(
          locales: <String>{'ja'},
        ).resolveLocales(supported, const []),
        throwsArgumentError,
      );
    });

    test('brightnesses fall back to the config default', () {
      expect(
        makeFilters().resolveBrightnesses(<Brightness>[Brightness.dark]),
        <Brightness>[Brightness.dark],
      );
    });

    test('an unknown theme name throws', () {
      expect(
        () => makeFilters(
          themes: <String>{'sepia'},
        ).resolveBrightnesses(const []),
        throwsArgumentError,
      );
    });
  });
}
