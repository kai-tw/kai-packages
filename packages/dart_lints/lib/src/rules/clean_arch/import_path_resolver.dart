import 'package:path/path.dart' as p;

/// Turns an import URI into the project-relative path it refers to.
///
/// An import URI never contains a literal `lib/`: `package:myapp/a/b.dart` is
/// `lib/a/b.dart`. [packageName] is what tells this project's own `package:`
/// imports from a dependency's.
class ImportPathResolver {
  const ImportPathResolver({required this.packageName});

  final String? packageName;

  /// The path [importUri], written in [filePath], refers to, or null when it
  /// is not a file of this project: `dart:`, or another package.
  String? resolve(String importUri, {required String filePath}) {
    if (importUri.startsWith('package:')) {
      final String rest = importUri.substring('package:'.length);
      final int slash = rest.indexOf('/');
      if (slash == -1 || rest.substring(0, slash) != packageName) {
        return null;
      }
      return p.posix.join('lib', rest.substring(slash + 1));
    }
    if (importUri.contains(':')) {
      return null;
    }
    return p.posix.normalize(
      p.posix.join(p.posix.dirname(filePath), importUri),
    );
  }
}
