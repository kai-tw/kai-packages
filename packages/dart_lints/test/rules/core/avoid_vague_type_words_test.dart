import 'package:dart_lints/src/rules/core/avoid_vague_type_words.dart';
import 'package:test/test.dart';

import '../naming_fixture.dart';

const String _source = r'''
class SessionManager {}
mixin CacheHelper {}
enum DateUtil { a }
extension StringUtils on String {}
extension on int {}
typedef ParseHelper = void Function();
extension type SessionUtil(int value) {}

class SessionRepository {}
class Helpers {}
class Utility {}
class Management {}
class ManagerId {}
class HelperText {}
class TaskManagerPage {}
''';

const String _services = r'''
abstract class BackgroundService {}

class SyncService extends BackgroundService {}
class DownloadService implements BackgroundService {}
class LoginService {}
mixin LocatorService {}
class ServiceLookupData {}
''';

Future<Set<String>> _collectReported(
  AvoidVagueTypeWords rule,
  String source,
) async => collectReportedNames(
  await NamingFixture().runResolved(rule, source),
  source,
);

void main() {
  test(
    '[partition] a listed word as the last word of any kind of type name '
    'is reported; the same word earlier, and partial words, are not',
    () async {
      expect(await _collectReported(AvoidVagueTypeWords(), _source), <String>{
        'SessionManager',
        'CacheHelper',
        'DateUtil',
        'StringUtils',
        'ParseHelper',
        'SessionUtil',
      });
    },
  );

  test('[decision] a configured list replaces the default', () async {
    expect(
      await _collectReported(
        AvoidVagueTypeWords(forbiddenWords: <String>['Repository']),
        _source,
      ),
      <String>{'SessionRepository'},
    );
  });

  test('[boundary] a name whose last word is listed is reported once, even '
      'with another listed word before it', () async {
    const String source = 'class ManagerHelper {}\n';
    expect(
      await NamingFixture().runResolved(AvoidVagueTypeWords(), source),
      hasLength(1),
    );
  });

  test('[decision] a scoped word is allowed on a subtype of a listed type, '
      'extended or implemented, and forbidden everywhere else', () async {
    final AvoidVagueTypeWords rule = AvoidVagueTypeWords(
      forbiddenWords: const <String>[],
      scopedWords: <Map<String, Object?>>[
        <String, Object?>{
          'word': 'Service',
          'unlessExtends': <Object?>['BackgroundService'],
        },
      ],
    );
    expect(await _collectReported(rule, _services), <String>{
      'LoginService',
      'LocatorService',
    });
  });

  test('[partition] a scoped word with no exceptions is forbidden like any '
      'other', () async {
    final AvoidVagueTypeWords rule = AvoidVagueTypeWords(
      forbiddenWords: const <String>[],
      scopedWords: <Map<String, Object?>>[
        <String, Object?>{'word': 'Data'},
      ],
    );
    expect(await _collectReported(rule, _services), <String>{
      'ServiceLookupData',
    });
  });
}
