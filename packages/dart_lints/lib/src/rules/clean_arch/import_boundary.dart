import '../../config/option_reader.dart';
import 'path_patterns.dart';

/// What the files matching [from] may import from this project.
class ImportBoundary {
  ImportBoundary({required List<String> from, required this.to})
    : from = PathPatterns(from, owner: _owner) {
    // Parsed here as well as per capsule, so a bad pattern is a configuration
    // fault at start-up rather than at the first file that reaches it.
    resolveTargets('capsule');
  }

  factory ImportBoundary.fromMap(Map<String, Object?> map) {
    final OptionReader reader = OptionReader(
      map,
      owner: _owner,
      keys: const <String>{'from', 'to'},
    );
    return ImportBoundary(
      from: reader.readStrings('from'),
      to: reader.readStrings('to'),
    );
  }

  static const String _owner = 'restrict_import_targets.boundaries';

  /// Stands in [to] for the importing file's own capsule.
  static const String capsulePlaceholder = '<capsule>';

  final PathPatterns from;
  final List<String> to;

  /// [to] for a file inside [capsule]. With no capsule, the patterns that name
  /// one match nothing.
  PathPatterns resolveTargets(String? capsule) => PathPatterns(<String>[
    for (final String pattern in to)
      if (!pattern.contains(capsulePlaceholder))
        pattern
      else if (capsule != null)
        pattern.replaceAll(capsulePlaceholder, capsule),
  ], owner: _owner);
}
