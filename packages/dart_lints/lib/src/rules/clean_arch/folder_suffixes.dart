import '../../config/option_reader.dart';
import 'path_patterns.dart';

/// Folders, and the words a class declared in them may end in.
class FolderSuffixes {
  FolderSuffixes({required List<String> paths, required this.suffixes})
    : paths = PathPatterns(paths, owner: _owner);

  factory FolderSuffixes.fromMap(Map<String, Object?> map) {
    final OptionReader reader = OptionReader(
      map,
      owner: _owner,
      keys: const <String>{'paths', 'suffixes'},
    );
    return FolderSuffixes(
      paths: reader.readStrings('paths'),
      suffixes: reader.readStrings('suffixes'),
    );
  }

  static const String _owner = 'require_folder_suffix.folders';

  final PathPatterns paths;
  final List<String> suffixes;

  bool accepts(String className) => suffixes.any(className.endsWith);
}
