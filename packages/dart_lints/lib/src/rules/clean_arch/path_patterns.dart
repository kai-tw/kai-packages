import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;

import '../../config/dart_lints_config_exception.dart';

/// A list of globs matched against project-relative paths, such as
/// `lib/features/*/data/{converters,repositories}/*.dart`.
///
/// `*` stays inside one path segment and `**` crosses them, so a pattern says
/// exactly how deep a file may sit.
class PathPatterns {
  PathPatterns(List<String> patterns, {required String owner})
    : _globs = <Glob>[
        for (final String pattern in patterns) _parse(pattern, owner),
      ];

  final List<Glob> _globs;

  bool matches(String path) => _globs.any((Glob glob) => glob.matches(path));

  static Glob _parse(String pattern, String owner) {
    try {
      return Glob(pattern, context: p.posix);
    } on FormatException catch (e) {
      throw DartLintsConfigException(
        '$owner: "$pattern" is not a valid path pattern: ${e.message}',
      );
    }
  }
}
