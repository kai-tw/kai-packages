import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:path/path.dart' as p;

import 'worker_sandbox.dart';

/// For each of [targets], the test files among [testFiles] that can load it:
/// those whose imports, exports and parts lead to it, through any package.
/// `null` when this cannot tell, and every test file has to be taken.
///
/// A test runs only code compiled into it, and a test file is compiled with
/// what its directives lead to and nothing else. So a test file left out
/// here cannot execute the target, and its coverage would only say so. The
/// one way around the directives is `Isolate.spawnUri`, which loads a file
/// by its path at run time: a test file that leads to a call of it is kept
/// for every target, whatever it imports. Calls inside the test framework's
/// own packages don't count. Every test file leads to them, and they load
/// the runner's own bootstrap code, which the test file didn't choose.
///
/// [testFiles] are as `TestInvocation.testFiles` gives them, relative to
/// [root]; [targets] are relative to the current directory or absolute, and
/// key the answer as given. Each list keeps [testFiles]' own strings and
/// order.
Map<String, List<String>>? testFilesLoading({
  required String root,
  required List<String> testFiles,
  required Iterable<String> targets,
}) {
  final _Packages? packages = _Packages.of(root);
  if (packages == null) {
    return null;
  }
  final _Graph graph = _Graph(packages);
  final Map<String, String> byPath = <String, String>{
    for (final String file in testFiles)
      resolveRealPath(p.join(root, file)): file,
  };
  graph.walkFrom(byPath.keys);
  return <String, List<String>>{
    for (final String target in targets)
      target: _filterAmong(byPath, graph.findReaching(resolveRealPath(target))),
  };
}

/// The test files of [byPath] (real path -> as given) in [reaching].
List<String> _filterAmong(Map<String, String> byPath, Set<String> reaching) =>
    <String>[
      for (final MapEntry<String, String> test in byPath.entries)
        if (reaching.contains(test.key)) test.value,
    ];

/// Every Dart file reachable from the test files, and what leads to what.
class _Graph {
  _Graph(this._packages);

  final _Packages _packages;

  /// Each file read, with the files its directives lead to.
  final Map<String, List<String>> _edges = <String, List<String>>{};

  /// The files that call `Isolate.spawnUri`.
  final Set<String> _spawning = <String>{};

  void walkFrom(Iterable<String> starts) {
    final List<String> pending = <String>[...starts];
    while (pending.isNotEmpty) {
      final String file = pending.removeLast();
      if (_edges.containsKey(file)) {
        continue;
      }
      final List<String> next = _read(file);
      _edges[file] = next;
      pending.addAll(next);
    }
  }

  /// What leads into each file — [_edges] turned around, built once.
  late final Map<String, List<String>> _into = () {
    final Map<String, List<String>> into = <String, List<String>>{};
    for (final MapEntry<String, List<String>> edge in _edges.entries) {
      for (final String to in edge.value) {
        into.putIfAbsent(to, () => <String>[]).add(edge.key);
      }
    }
    return into;
  }();

  /// Every file read that leads to [target], or to a call of
  /// `Isolate.spawnUri`, [target] itself included.
  Set<String> findReaching(String target) {
    final Set<String> seen = <String>{};
    final List<String> pending = <String>[target, ..._spawning];
    while (pending.isNotEmpty) {
      final String file = pending.removeLast();
      if (seen.add(file)) {
        pending.addAll(_into[file] ?? const <String>[]);
      }
    }
    return seen;
  }

  /// The files [file]'s directives lead to: every branch of a conditional
  /// import counts, since which one compiles depends on the platform. A
  /// file that cannot be read leads nowhere — it does not compile, so it
  /// runs nothing either.
  List<String> _read(String file) {
    final String source;
    try {
      source = File(file).readAsStringSync();
    } on FileSystemException {
      return const <String>[];
    }
    if (source.contains('spawnUri') && !_packages.isTestFramework(file)) {
      _spawning.add(file);
    }
    final CompilationUnit unit = parseString(
      content: source,
      path: file,
      throwIfDiagnostics: false,
    ).unit;
    final Uri base = p.toUri(file);
    return <String>[
      for (final String uri in unit.directives.expand(_listUris))
        if (_packages.resolve(base, uri) case final String path) path,
    ];
  }

  /// The URIs [directive] names: none for a directive that names no file,
  /// and every branch of a conditional import.
  static Iterable<String> _listUris(Directive directive) => <String?>[
    if (directive is UriBasedDirective) directive.uri.stringValue,
    if (directive is NamespaceDirective)
      for (final Configuration c in directive.configurations) c.uri.stringValue,
  ].nonNulls;
}

/// Where each `package:` URI points, read from the package config.
class _Packages {
  _Packages(this._lib);

  /// Each package's `lib/` directory (its `packageUri`), by name.
  final Map<String, String> _lib;

  static _Packages? of(String root) {
    final File? config = WorkerSandbox.readPackageConfig(root);
    if (config == null) {
      return null;
    }
    final Uri base = p.toUri(p.absolute(config.path));
    final Object? json;
    try {
      json = jsonDecode(config.readAsStringSync());
    } on FormatException {
      return null;
    }
    // A config in a shape this does not know says nothing, rather than
    // leave a test file out on a misreading.
    if (json case <String, Object?>{'packages': final List<Object?> list}) {
      final Map<String, String> lib = <String, String>{};
      for (final Object? entry in list) {
        if (entry case <String, Object?>{
          'name': final String name,
          'rootUri': final String rootUri,
        }) {
          final String packageUri = switch (entry['packageUri']) {
            final String uri => uri,
            _ => 'lib/',
          };
          final Uri packageLib = base
              .resolve(_asDirectory(rootUri))
              .resolve(_asDirectory(packageUri));
          lib[name] = resolveRealPath(p.fromUri(packageLib));
        } else {
          return null;
        }
      }
      return _Packages(lib);
    }
    return null;
  }

  static String _asDirectory(String uri) => uri.endsWith('/') ? uri : '$uri/';

  /// The packages of `package:test` itself. Since test_core 0.6.22,
  /// `package:test/test.dart` leads to a global-setup runner that calls
  /// `Isolate.spawnUri` on a bootstrap file it writes, so counting them would
  /// keep every test file for every target.
  static const List<String> _testFramework = <String>[
    'test',
    'test_api',
    'test_core',
  ];

  /// Whether [file] is in the `lib/` of one of [_testFramework].
  bool isTestFramework(String file) => _testFramework.any(
    (String name) => switch (_lib[name]) {
      final String lib => p.isWithin(lib, file),
      null => false,
    },
  );

  /// The file [uri] names, written in the file at [base]; `null` for a
  /// `dart:` library, an unknown package, or a URI that does not parse.
  String? resolve(Uri base, String uri) {
    final Uri? parsed = Uri.tryParse(uri);
    if (parsed == null) {
      return null;
    }
    if (parsed.scheme == 'package') {
      final List<String> segments = parsed.pathSegments;
      if (segments.length < 2) {
        return null;
      }
      final String? lib = _lib[segments.first];
      return lib == null ? null : p.joinAll(<String>[lib, ...segments.skip(1)]);
    }
    if (parsed.hasScheme && parsed.scheme != 'file') {
      return null;
    }
    return p.normalize(p.fromUri(base.resolveUri(parsed)));
  }
}
