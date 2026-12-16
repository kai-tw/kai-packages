import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:dart_mutants/src/review/diff_scope.dart';
import 'package:dart_mutants/src/review/review_comments.dart';
import 'package:dart_mutants/src/runner/compile_check.dart';
import 'package:dart_mutants/src/runner/file_mutation_report.dart';
import 'package:dart_mutants/src/runner/line_selection.dart';
import 'package:dart_mutants/src/runner/mutant_progress.dart';
import 'package:dart_mutants/src/runner/mutant_result.dart';
import 'package:dart_mutants/src/runner/mutation_run_report.dart';
import 'package:dart_mutants/src/runner/mutation_test_runner.dart';
import 'package:dart_mutants/src/runner/process_command.dart';
import 'package:dart_mutants/src/runner/run_budget.dart';
import 'package:dart_mutants/src/runner/run_plan.dart';
import 'package:dart_mutants/src/runner/run_record.dart';
import 'package:dart_mutants/src/runner/test_slots.dart';
import 'package:dart_mutants/src/runner/wait_span.dart';
import 'package:dart_mutants/src/version_check.dart';
import 'package:path/path.dart' as p;

/// The CLI contract: a file list and a test command in, per-file
/// total/undetected out. Which files to pass and what to do with the report
/// is deliberately not this binary's concern — that is the caller's job,
/// one layer up.
Future<void> main(List<String> arguments) async {
  if (_RunSignalCommand.parse(arguments) case final _RunSignalCommand command) {
    exitCode = command.send(arguments.skip(1).toList());
    return;
  }
  final ArgResults? args = _parseAndValidate(arguments, _buildParser());
  if (args == null) {
    return;
  }
  final TestSlots slots;
  try {
    slots = await TestSlots.fromEnvironment(
      maxWait: Duration(seconds: int.parse(args['slot-wait'] as String)),
    );
  } on FormatException catch (e) {
    stderr.writeln('dart_mutants: ${e.message}, not "${e.source}".');
    exitCode = 64; // EX_USAGE
    return;
  }

  try {
    await VersionCheck().check();
  } on OutdatedEngineException catch (e) {
    stderr.writeln('dart_mutants: $e');
    exitCode = 2;
    return;
  }

  final DiffScope? scope;
  try {
    scope = await _diffScope(args);
  } on DiffScopeException catch (e) {
    stderr.writeln('--diff: $e — nothing was measured.');
    exitCode = 2;
    return;
  }
  if (scope != null && scope.lines.isEmpty) {
    exitCode = _reportNothingToMutate(args);
    return;
  }
  exitCode = await _runAndReport(args, scope, slots);
}

/// `dart_mutants pause|resume|stop [<pid>]`: the signal each sends to a run
/// in progress — see [RunRecord] for how one is found.
enum _RunSignalCommand {
  pause(ProcessSignal.sigusr1),
  resume(ProcessSignal.sigusr2),
  stop(ProcessSignal.sigterm);

  const _RunSignalCommand(this.signal);

  final ProcessSignal signal;

  /// The command [arguments] start with, or `null` for a run's arguments.
  static _RunSignalCommand? parse(List<String> arguments) {
    for (final _RunSignalCommand command in values) {
      if (arguments.isNotEmpty && arguments.first == command.name) {
        return command;
      }
    }
    return null;
  }

  /// Sends [signal] to the run [rest] names by pid, or else to the one run
  /// in the current directory's package; the exit code — 2 when there is no
  /// single such run.
  int send(List<String> rest) {
    final int? pid = rest.length == 1 ? int.tryParse(rest.single) : null;
    if (rest.length > 1 || (rest.isNotEmpty && pid == null)) {
      stderr.writeln('usage: dart_mutants $name [<pid>]');
      return 64; // EX_USAGE
    }
    final RunRecord? run = _findTarget(pid);
    if (run == null) {
      return 2;
    }
    if (!Process.killPid(run.pid, signal)) {
      stderr.writeln('dart_mutants $name: run ${run.pid} has already ended.');
      return 2;
    }
    return 0;
  }

  /// The run with [pid], or without one the single run in the current
  /// directory's package — or `null`, having said on stderr why there is no
  /// single one.
  RunRecord? _findTarget(int? pid) {
    final String package = RunRecord.findPackage(Directory.current.path);
    final List<RunRecord> runs = RunRecord.listLive()
        .where(
          (RunRecord r) =>
              pid == null ? r.packagePath == package : r.pid == pid,
        )
        .toList();
    if (runs.length == 1) {
      return runs.single;
    }
    final String where = pid == null ? 'in $package' : 'with pid $pid';
    stderr.writeln(
      runs.isEmpty
          ? 'dart_mutants $name: no run $where is going.'
          : 'dart_mutants $name: ${runs.length} runs are going $where (pids '
                '${runs.map((RunRecord r) => r.pid).join(', ')}) — name one: '
                'dart_mutants $name <pid>.',
    );
    return null;
  }
}

/// The scope --diff names, or `null` without --diff.
Future<DiffScope?> _diffScope(ArgResults args) async {
  final String? diffRef = args['diff'] as String?;
  if (diffRef == null) {
    return null;
  }
  return DiffScope.of(
    diffRef,
    packageRoot: Directory.current.path,
    files: args.rest.isEmpty ? null : args.rest,
  );
}

/// Says there is nothing to mutate, and writes the empty review a --review
/// caller is waiting for; the exit code, 1 only when that could not be
/// written.
int _reportNothingToMutate(ArgResults args) {
  stdout.writeln(
    'the change since ${args['diff']} only deletes lines, or touches no Dart '
    'file under lib/ — nothing new to mutate.',
  );
  final String? reviewPath = args['review'] as String?;
  return reviewPath != null && !_writeReport(reviewPath, '[]\n') ? 1 : 0;
}

/// The analyzers that judge whether a mutant compiles, and the closing of
/// them: the runner is handed them, so it does not close them.
class _CompileChecks {
  const _CompileChecks(this.check, this.fallback);

  /// With no --analyze-command: the in-process check, backed by `dart analyze`
  /// for any file it cannot judge (see MutationTestRunner.run). With one:
  /// that command alone — a caller who named their judge gets no substitute.
  factory _CompileChecks.of(String? analyzeCommand, List<String> targets) =>
      analyzeCommand == null
      ? _CompileChecks(
          InProcessAnalyzerCheck(targets),
          const AnalyzerProcessCheck(
            ProcessCommand('dart', <String>['analyze']),
          ),
        )
      : _CompileChecks(
          AnalyzerProcessCheck(_parseCommand(analyzeCommand)),
          null,
        );

  final CompileCheck check;
  final CompileCheck? fallback;

  Future<void> close() async {
    await check.close();
    await fallback?.close();
  }
}

/// Runs [scope] (or the files given) and prints the report; the exit code.
Future<int> _runAndReport(
  ArgResults args,
  DiffScope? scope,
  TestSlots slots,
) async {
  final List<String> targets = scope?.files ?? args.rest;
  final _CompileChecks checks = _CompileChecks.of(
    args['analyze-command'] as String?,
    targets,
  );
  // stdout is the JSON report's under --json, and nothing else may share it.
  final bool jsonOnStdout = args['json'] as bool;

  bool emit(MutationRunReport report) => _emitReport(
    report,
    jsonOnStdout: jsonOnStdout,
    outputPath: args['output'] as String?,
    historyPath: args['history'] as String?,
  );

  RunRecord? record;
  final MutationTestRunner runner = _buildRunner(
    args,
    scope,
    checks,
    slots,
    quiet: jsonOnStdout,
    onStopped: (MutationRunReport stopped) {
      emit(stopped);
      record?.delete();
    },
  );
  final MutationRunReport report;
  try {
    // Announced right before run(), which catches the signals the record
    // invites before it first waits on anything.
    record = _announce();
    report = await runner.run(targets);
  } finally {
    record?.delete();
    await checks.close();
  }

  // The report is always printed here, before the exit code is chosen — a
  // non-zero exit (an aborted run, or any file with undetected mutants) must
  // never suppress it. A caller scoring per-file at a threshold other than
  // "zero undetected" depends on reading the JSON even when this process's
  // own exit code disagrees with their verdict.
  final bool written = emit(report);
  if (!written || report.isAborted) {
    return 1;
  }
  return _decideExitCode(report, args, quiet: jsonOnStdout);
}

/// This run's [RunRecord], or `null` when it cannot be written — the run
/// goes on, said to be out of reach of pause, resume and stop.
RunRecord? _announce() {
  try {
    return RunRecord.start(RunRecord.findPackage(Directory.current.path));
  } on FileSystemException catch (e) {
    stderr.writeln(
      'note: could not record this run for dart_mutants pause, resume and '
      'stop (${e.message}: ${e.path}). `kill -USR1 $pid` still pauses it, '
      '`kill -USR2 $pid` resumes it and `kill $pid` stops it.',
    );
    return null;
  }
}

/// `--max-memory` in bytes, or `null` for `0`, no limit. Already validated.
int? _parseMaxMemory(ArgResults args) =>
    switch (int.parse(args['max-memory'] as String)) {
      0 => null,
      final int gigabytes => gigabytes * 1024 * 1024 * 1024,
    };

/// `--test-timeout`, or `null` for `0`, no limit. Already validated.
Duration? _testTimeout(ArgResults args) =>
    switch (int.parse(args['test-timeout'] as String)) {
      0 => null,
      final int seconds => Duration(seconds: seconds),
    };

MutationTestRunner _buildRunner(
  ArgResults args,
  DiffScope? scope,
  _CompileChecks checks,
  TestSlots slots, {
  required bool quiet,
  required void Function(MutationRunReport stopped) onStopped,
}) => MutationTestRunner(
  onStopped: onStopped,
  testCommand: _parseCommand(args['test-command'] as String),
  compileCheck: checks.check,
  fallbackCompileCheck: checks.fallback,
  onCompileCheckFallback: (String filePath) => stderr.writeln(
    'note: the in-process analyzer rejects $filePath before it has been '
    'mutated, so its mutants are judged by `dart analyze` instead — one '
    'process per mutant, much slower. One known cause: the file uses '
    'language features newer than the analyzer package this was built with '
    'understands.',
  ),
  // Already validated by _parseAndValidate — safe to parse again here
  // rather than thread the number through as a second return value.
  maxMemory: _parseMaxMemory(args),
  testTimeout: _testTimeout(args),
  baselineFactor: double.parse(args['baseline-factor'] as String),
  baselineTimeout: _parseOptionalSeconds(args['baseline-timeout'] as String?),
  selectByCoverage: args['select-by-coverage'] as bool,
  // `auto` is the one value that is not a number: null opens a lane per
  // free slot.
  workers: int.tryParse(args['workers'] as String),
  slots: slots,
  runBudget: _parseOptionalBudget(args['max-minutes'] as String?),
  journalPath: args['journal'] as String?,
  lines: scope?.lines ?? _parseLines(args),
  perLine: _parsePerLine(args) ?? (scope == null ? null : 1),
  onJournalDiscarded: (String reason) => stderr.writeln(
    'note: the journal at ${args['journal']} was started over — $reason — '
    'so every mutant runs.',
  ),
  onPlan: _planPrinter(quiet: quiet),
  onProgress: _makeProgressPrinter(quiet: quiet),
);

/// The exit code of a run that finished and whose report was written: 1 for
/// any undetected mutant. In review mode the comments are the finding, so
/// the run passes once they are written — unless the caller asked for any
/// survivor to fail it.
int _decideExitCode(
  MutationRunReport report,
  ArgResults args, {
  required bool quiet,
}) {
  final bool anyUndetected = report.files.any(
    (FileMutationReport f) => f.undetected > 0,
  );
  final String? reviewPath = args['review'] as String?;
  if (reviewPath == null) {
    return anyUndetected ? 1 : 0;
  }
  final List<Map<String, Object>> comments = reviewComments(
    report,
    repoRoot: _findRepoRoot(),
  );
  if (!_writeReport(
    reviewPath,
    '${const JsonEncoder.withIndent('  ').convert(comments)}\n',
  )) {
    return 1;
  }
  if (!quiet) {
    stdout.writeln(
      'review: ${_count(comments.length, 'survivor')} to comment on, written '
      'to $reviewPath',
    );
  }
  return args['fail-on-survivors'] as bool && anyUndetected ? 1 : 0;
}

ArgParser _buildParser() {
  return ArgParser()
    ..addOption(
      'test-command',
      mandatory: true,
      help:
          'The "dart test ..." or "flutter test ..." command that runs the '
          'relevant tests, e.g. "flutter test test/foo_test.dart". It runs '
          'once unmodified; each mutant then runs against its test files '
          'compiled once for the whole run, applying the command\'s '
          'dart_test.yaml and its --name, --plain-name, --tags, '
          '--exclude-tags, --timeout, --preset and --run-skipped. Split on '
          'whitespace — quoting an argument that itself contains a space is '
          'not supported yet.',
    )
    ..addOption(
      'analyze-command',
      help:
          'Judge compile-safety by running this analyzer command once per '
          'mutant instead of the default in-process analyzer. Much slower: a '
          'fresh analyzer process per mutant. "dart analyze" works as-is; '
          '"flutter analyze" needs --no-fatal-infos --no-fatal-warnings, or '
          'it rejects valid mutants that merely trip a lint.',
    )
    ..addOption(
      'test-timeout',
      defaultsTo: '${MutationTestRunner.defaultTestTimeout.inSeconds}',
      help:
          'The most seconds one test may run, unmutated or with a mutant on, '
          'whatever timeout it declares itself. A test slower than this '
          'unmutated stops the run; a mutant that makes a test this slow is '
          'detected. 0 leaves each test to its own timeout.',
    )
    ..addOption(
      'max-memory',
      defaultsTo: '4',
      valueHelp: 'GB',
      help:
          'The most memory, in GB, one process running a test file may use. '
          'Over it, the process tree is killed and the mutant is reported as '
          'over memory, NOT scored, like a timeout: a mutant that deletes a '
          '`close()` can otherwise take the machine before its time is up. '
          '0 sets no limit.',
    )
    ..addOption(
      'baseline-factor',
      defaultsTo: _formatFactor(MutationTestRunner.defaultBaselineFactor),
      help:
          'A mutant\'s budget on a test file is the larger of this many times '
          'that file\'s own unmutated run, and that run plus 5s plus '
          '--test-timeout. The multiple is for machine load changing mid-run. '
          '0 turns it off.',
    )
    ..addOption(
      'baseline-timeout',
      help:
          'Seconds the test command gets against unmodified code before the '
          'run aborts as hanging, and one test file gets to compile or to run '
          'unmutated. Defaults to '
          '${MutationTestRunner.defaultBaselineTimeout.inSeconds}.',
    )
    ..addFlag(
      'select-by-coverage',
      negatable: false,
      help:
          'Run each mutant against only the test files that reach it, and '
          'score a mutant no test reaches as undetected (marked uncovered). '
          'Each test file that imports a target runs unmutated once, which '
          'says which mutants it reaches; there is no separate coverage pass '
          'and no full baseline (under flutter test, the command runs once on '
          'one test file, to build the assets). Without it, the full test '
          'command runs once, then every mutant against every test file.',
    )
    ..addMultiOption(
      'lines',
      valueHelp: 'file:ranges',
      splitCommas: false,
      help:
          'Mutate only these lines of this file, e.g. lib/a.dart:3-7,12 — a '
          'diff\'s changed lines, so a review sees mutants in what it changed. '
          'Repeat it per file; a file given without it is mutated whole.',
    )
    ..addOption(
      'per-line',
      valueHelp: 'n',
      help:
          'At most this many mutants on any one line. Which ones a line keeps '
          'is fixed by the code, so a resumed run keeps the same ones.',
    )
    ..addOption(
      'workers',
      abbr: 'j',
      defaultsTo: '1',
      valueHelp: 'n|auto',
      help:
          'How many test files run at once. Each worker has its own copy of '
          'the package made of links, a few megabytes, plus its own compiler '
          'and test process; the package itself is never written to. Each '
          'worker also waits for one of test_toolkit\'s slots, which every test '
          'run on this machine shares, before it compiles or runs a test file '
          '(see "Test slots" in the README). `auto` opens one worker per '
          'slot free when the mutants start, and at least one.',
    )
    ..addOption(
      'max-minutes',
      valueHelp: 'minutes',
      help:
          'Stop without scoring anything as soon as the pace the mutants are '
          'holding says they will take longer than this. The baseline does '
          'not count against it.',
    )
    ..addOption(
      'slot-wait',
      valueHelp: 'seconds',
      defaultsTo: '${TestSlots.defaultMaxWait.inSeconds}',
      help:
          'How long one worker waits for a test slot before the run stops '
          'without scoring anything, naming who held the slots. There is no '
          'waiting forever.',
    )
    ..addOption(
      'output',
      abbr: 'o',
      valueHelp: 'path',
      help:
          'Also write the report as JSON to this file, replacing it. Written '
          'on every run, aborted ones included. stdout keeps the progress and '
          'the text report.',
    )
    ..addOption(
      'journal',
      valueHelp: 'path',
      help:
          'Record the baseline and each mutant\'s result in '
          'this file as they finish. A run started again with the same file '
          'reuses all of them, except timeouts, and runs only the rest — as '
          'long as the test command, check, operators, --select-by-coverage '
          'and the content of pubspec.yaml, pubspec.lock, lib/, test/ and the '
          'files given are unchanged, and no release since changed how a '
          'verdict is reached; otherwise the file is started over.',
    )
    ..addOption(
      'history',
      valueHelp: 'path',
      help:
          'Append this run\'s report, statistics included, as one JSON line '
          'to this file, so runs can be compared later. Aborted runs are '
          'appended too.',
    )
    ..addOption(
      'diff',
      valueHelp: 'ref',
      help:
          'Review mode: mutate only the lines changed since the merge base of '
          'this ref and HEAD, uncommitted edits to tracked files included, at '
          'most --per-line mutants a line (default 1). With no files given, '
          'every Dart file under the package\'s lib/ that the change touched, '
          'generated files left out; a file whose change only deleted lines '
          'is skipped.',
    )
    ..addOption(
      'review',
      valueHelp: 'path',
      help:
          'With --diff: write each survivor that a test runs past without '
          'failing to this file, as a JSON list of {path, line, body} ready to '
          'post on a pull request. A survivor on a line no test executes is '
          'left out (that is line coverage\'s finding). The run then exits 0 '
          'whatever the scores, unless --fail-on-survivors.',
    )
    ..addFlag(
      'fail-on-survivors',
      negatable: false,
      help:
          'With --review: exit 1 if any mutant survived, on a covered line or '
          'not, once the review file is written.',
    )
    ..addFlag(
      'json',
      help:
          'Print the report as JSON to stdout instead of text, with no '
          'progress. Prefer --output, which keeps the progress.',
    )
    ..addFlag('help', abbr: 'h', negatable: false);
}

/// The repository the review's paths are relative to: the git top level
/// above the working directory, or the working directory itself.
String _findRepoRoot() {
  final ProcessResult result = Process.runSync('git', <String>[
    'rev-parse',
    '--show-toplevel',
  ]);
  return result.exitCode == 0
      ? (result.stdout as String).trim()
      : Directory.current.path;
}

/// Parses [arguments] against [parser] and validates them. Returns `null`
/// if something was already wrong enough to handle right here — bad
/// syntax, `--help`, no files, a malformed timeout option — having
/// already printed whatever was needed and set [exitCode]; the caller
/// should just return in that case.
ArgResults? _parseAndValidate(List<String> arguments, ArgParser parser) {
  final ArgResults args;
  try {
    args = parser.parse(arguments);
  } on FormatException catch (e) {
    stderr.writeln(e.message);
    stderr.writeln(parser.usage);
    exitCode = 64; // EX_USAGE
    return null;
  }

  if (args['help'] as bool) {
    stdout
      ..writeln('dart_mutants --test-command "<command>" [options] <files>')
      ..writeln(
        'dart_mutants pause|resume|stop [<pid>]   pause a run between test '
        'file runs, resume it, or stop it scoring nothing; without a pid, the '
        'one run in this package',
      )
      ..writeln()
      ..writeln(parser.usage);
    return null;
  }

  if (args.rest.isEmpty && args['diff'] == null) {
    stderr.writeln('no files given — nothing to mutate');
    stderr.writeln(parser.usage);
    exitCode = 64;
    return null;
  }

  final String? optionError = _checkOptions(args);
  if (optionError != null) {
    stderr.writeln(optionError);
    exitCode = 64;
    return null;
  }

  return args;
}

/// The first thing wrong with any option's value, or `null` if nothing is.
String? _checkOptions(ArgResults args) =>
    _reviewOptionError(args) ??
    _checkTimeoutOption(args) ??
    _checkMaxMinutesOption(args) ??
    _checkSlotWaitOption(args) ??
    _checkOutputOption(args) ??
    _checkWorkersOption(args) ??
    _checkPerLineOption(args) ??
    _checkLinesOption(args);

/// What is wrong with how --diff, --review, --fail-on-survivors and --lines
/// are combined, or `null` if nothing is.
String? _reviewOptionError(ArgResults args) {
  final bool diff = args['diff'] != null;
  if (args['review'] != null && !diff) {
    return '--review needs --diff <ref>: a review comments on changed lines';
  }
  if (args['fail-on-survivors'] as bool && args['review'] == null) {
    return '--fail-on-survivors needs --review <file>';
  }
  if (diff && (args['lines'] as List<String>).isNotEmpty) {
    return '--diff and --lines both choose the lines; give one';
  }
  return null;
}

String? _checkPerLineOption(ArgResults args) {
  final String? perLine = args['per-line'] as String?;
  return perLine != null && (int.tryParse(perLine) ?? 0) < 1
      ? '--per-line must be a positive whole number'
      : null;
}

/// What is wrong with --lines, or `null` if nothing is. A --lines file that
/// is not among the files given would silently narrow nothing, so it is
/// refused.
String? _checkLinesOption(ArgResults args) {
  final Set<String> targets = args.rest.map(_makeAbsolute).toSet();
  for (final String value in args['lines'] as List<String>) {
    try {
      final String file = LineSelection.parse(value).file;
      if (!targets.contains(_makeAbsolute(file))) {
        return '--lines names $file, which is not among the files given';
      }
    } on FormatException catch (e) {
      return '--lines: ${e.message} (${e.source})';
    }
  }
  return null;
}

String _makeAbsolute(String path) => p.normalize(p.absolute(path));

/// --lines as the runner takes it, or `null` when none was given.
Map<String, Set<int>>? _parseLines(ArgResults args) {
  final List<String> values = args['lines'] as List<String>;
  if (values.isEmpty) {
    return null;
  }
  final Map<String, Set<int>> lines = <String, Set<int>>{};
  for (final String value in values) {
    final LineSelection selection = LineSelection.parse(value);
    lines.putIfAbsent(selection.file, () => <int>{}).addAll(selection.lines);
  }
  return lines;
}

int? _parsePerLine(ArgResults args) =>
    int.tryParse(args['per-line'] as String? ?? '');

/// What is wrong with `--max-memory`, or `null` if nothing is.
String? _checkMaxMemoryOption(ArgResults args) {
  final int? gigabytes = int.tryParse(args['max-memory'] as String);
  if (gigabytes == null || gigabytes < 0) {
    return '--max-memory must be a whole number of GB, 0 or more';
  }
  return null;
}

/// What is wrong with the three timeout options or `--max-memory`, or
/// `null` if nothing is.
String? _checkTimeoutOption(ArgResults args) {
  final int? testTimeout = int.tryParse(args['test-timeout'] as String);
  if (testTimeout == null || testTimeout < 0) {
    return '--test-timeout must be a whole number of seconds, 0 or more';
  }
  final String? baselineTimeout = args['baseline-timeout'] as String?;
  if (baselineTimeout != null && !_isPositiveSeconds(baselineTimeout)) {
    return '--baseline-timeout must be a positive number of seconds';
  }
  final double? factor = double.tryParse(
    args['baseline-factor'] as String,
  );
  if (factor == null || !factor.isFinite || factor < 0) {
    return '--baseline-factor must be a number, 0 or more';
  }
  return _checkMaxMemoryOption(args);
}

/// What is wrong with --max-minutes, or `null`. Its own check rather than a
/// fourth branch of [_checkTimeoutOption]: those three bound one command
/// each, this one bounds the whole run.
String? _checkMaxMinutesOption(ArgResults args) {
  final String? maxMinutes = args['max-minutes'] as String?;
  return maxMinutes != null && !_isPositiveNumber(maxMinutes)
      ? '--max-minutes must be a positive number of minutes'
      : null;
}

/// What is wrong with --slot-wait, or `null`.
String? _checkSlotWaitOption(ArgResults args) {
  final int? seconds = int.tryParse(args['slot-wait'] as String);
  return seconds == null || seconds < 0
      ? '--slot-wait must be a whole number of seconds, 0 or more'
      : null;
}

/// What is wrong with --output or --history that can be seen before the
/// run, or `null`.
/// Checked up front: a run can take hours, and finding out at the end that
/// the report has nowhere to go loses all of it.
String? _checkOutputOption(ArgResults args) {
  for (final String option in <String>['output', 'history', 'journal']) {
    final String? path = args[option] as String?;
    if (path != null &&
        (path.isEmpty || FileSystemEntity.isDirectorySync(path))) {
      return '--$option must name a file, not a directory';
    }
  }
  return null;
}

/// Prints [report] — as JSON when [jsonOnStdout], as text otherwise — writes
/// it to [outputPath] and appends it to [historyPath], each when given.
/// Returns whether every write worked; both are attempted either way.
bool _emitReport(
  MutationRunReport report, {
  required bool jsonOnStdout,
  required String? outputPath,
  required String? historyPath,
}) {
  final Map<String, Object?> data = report.toJson();
  final String json = const JsonEncoder.withIndent('  ').convert(data);
  if (jsonOnStdout) {
    stdout.writeln(json);
  } else {
    _printText(report);
  }
  final bool written = outputPath == null || _writeReport(outputPath, json);
  final bool appended =
      historyPath == null || _appendHistory(historyPath, jsonEncode(data));
  return written && appended;
}

/// Appends [line] to [path], creating it and its directory if needed.
/// Returns whether it worked, having said why on stderr when it did not.
bool _appendHistory(String path, String line) {
  try {
    File(path)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
    return true;
  } on FileSystemException catch (e) {
    stderr.writeln('could not append the report to $path: $e');
    return false;
  }
}

/// Writes [json] to [path] through a sibling temporary file and a rename,
/// so a reader never sees half a report. Returns whether it worked, having
/// said why on stderr when it did not.
bool _writeReport(String path, String json) {
  final File target = File(path);
  final File partial = File('$path.partial');
  try {
    target.parent.createSync(recursive: true);
    partial.writeAsStringSync('$json\n', flush: true);
    partial.renameSync(target.path);
    return true;
  } on FileSystemException catch (e) {
    stderr.writeln('could not write the report to $path: $e');
    return false;
  }
}

String? _checkWorkersOption(ArgResults args) {
  final String given = args['workers'] as String;
  final int? workers = int.tryParse(given);
  return given != 'auto' && (workers == null || workers < 1)
      ? '--workers must be a whole number, 1 or more, or auto'
      : null;
}

bool _isPositiveSeconds(String value) {
  final int? seconds = int.tryParse(value);
  return seconds != null && seconds > 0;
}

/// Minutes take a fraction — half an hour of mutants is a plausible cap,
/// and `--max-minutes 0.5` should mean it rather than be a usage error.
bool _isPositiveNumber(String value) {
  final double? number = double.tryParse(value);
  return number != null && number.isFinite && number > 0;
}

Duration? _parseOptionalSeconds(String? value) =>
    value == null ? null : Duration(seconds: int.parse(value));

RunBudget? _parseOptionalBudget(String? value) => value == null
    ? null
    : RunBudget(
        Duration(milliseconds: (double.parse(value) * 60000).round()),
      );

/// `4`, not `4.0`, in `--help`.
String _formatFactor(double factor) => factor == factor.truncateToDouble()
    ? factor.toInt().toString()
    : factor.toString();

String _formatSeconds(Duration d) =>
    '${(d.inMilliseconds / 1000).toStringAsFixed(1)}s';

/// What a full-command mutant's timeout was measured against — see
/// MutationTestRunner.baselineFactor.
void _printBudget(MutationRunReport report) {
  final Duration? baseline = report.baselineDuration;
  final Duration? budget = report.mutantTimeout;
  if (baseline != null && budget != null) {
    stdout.writeln(
      'baseline ${_formatSeconds(baseline)}, ${_describeBudget(budget)}',
    );
  }
}

String _describeBudget(Duration budget) =>
    'each mutant given at least ${_formatSeconds(budget)} a test file';

void _printPlan(RunPlan plan) {
  final String reused = plan.reused == 0
      ? ''
      : ' (${plan.reused} more reused from the journal)';
  final Duration? baseline = plan.baseline;
  final String baselinePhrase = baseline == null
      ? ''
      : 'baseline ${_formatSeconds(baseline)}'
            '${plan.baselineReused ? ' (from the journal)' : ''}, ';
  stdout.writeln(
    '${_count(plan.mutantCount, 'mutant')} in '
    '${_count(plan.fileCount, 'file')}$reused — '
    '$baselinePhrase${_describeBudget(plan.budget)}',
  );
}

/// Nothing when [quiet]: under --json, stdout is the report's alone.
void Function(RunPlan)? _planPrinter({required bool quiet}) =>
    quiet ? null : _printPlan;

void Function(MutantProgress)? _makeProgressPrinter({required bool quiet}) =>
    quiet ? null : _printProgress;

String _count(int n, String noun) => '$n $noun${n == 1 ? '' : 's'}';

/// One line per mutant, `[completed/total] verdict path:line:column
/// operator (elapsed, ~left)`, written as it finishes.
void _printProgress(MutantProgress progress) {
  final MutantResult r = progress.result;
  final String verdict = r.uncovered ? 'uncovered' : r.verdict.name;
  final String left = progress.completed == progress.total
      ? ''
      : ', ~${formatWait(progress.projectedRemaining)} left';
  stdout.writeln(
    '[${progress.completed}/${progress.total}] $verdict '
    '${r.mutant.filePath}:${r.mutant.line}:${r.mutant.column} '
    '${r.mutant.operatorName} (${_formatSeconds(progress.elapsed)}$left)',
  );
}

ProcessCommand _parseCommand(String command) {
  final List<String> parts = command.trim().split(RegExp(r'\s+'));
  return ProcessCommand(parts.first, parts.skip(1).toList());
}

void _printText(MutationRunReport report) {
  if (report.isAborted) {
    stdout.writeln('aborted: ${report.abortReason}');
    return;
  }
  _printBudget(report);
  for (final FileMutationReport f in report.files) {
    final String rate = f.detectionRate == null
        ? 'n/a'
        : '${(f.detectionRate! * 100).toStringAsFixed(0)}%';
    stdout.writeln(
      '${f.filePath}: $rate (${f.detected}/${f.total} detected, '
      '${f.invalid} invalid, ${f.timedOut} timed out, '
      '${f.diagnostic} diagnostic, ${f.overMemory} over memory)',
    );
    _printMutants(
      f,
      f.undetectedMutants,
      (MutantResult r) =>
          r.uncovered ? 'undetected (no test enters it)' : 'undetected',
    );
    // Printed with the same weight as an undetected one — see
    // FileMutationReport.invalidMutants for why a bare `invalid` count is
    // not something a caller can act on.
    _printMutants(f, f.invalidMutants, (_) => 'invalid (NOT scored)');
    // Printed with the same weight as an undetected one. A timed-out mutant is
    // real code that went unmeasured, and the count on the line above says so
    // without saying which — so on its own it is a number nobody acts on.
    // A timed-out mutant always ran, so it always has a budget.
    _printMutants(
      f,
      f.timedOutMutants,
      (MutantResult r) =>
          'timed out at ${_formatSeconds(r.timeout!)} (NOT scored)',
    );
    // Each one named: the score leaves these out on the word of the API's
    // owner, not of a test, and a count alone gives nobody a line to check
    // that word against.
    _printMutants(f, f.diagnosticMutants, (_) => 'diagnostic (NOT scored)');
    // Named, because one that deleted a release such as `controller.close()`
    // is a gap no test caught, and only a person can tell it from a loop that
    // allocated forever.
    _printMutants(
      f,
      f.overMemoryMutants,
      (_) =>
          'over the memory limit, killed (NOT scored; did a test check it releases what it holds?)',
    );
  }
}

/// One line per mutant of [mutants], all of [file]'s:
/// `  <label>: operator at path:line:column — description`.
void _printMutants(
  FileMutationReport file,
  List<MutantResult> mutants,
  String Function(MutantResult) label,
) {
  for (final MutantResult r in mutants) {
    stdout.writeln(
      '  ${label(r)}: ${r.mutant.operatorName} at '
      '${file.filePath}:${r.mutant.line}:${r.mutant.column} — '
      '${r.mutant.description}',
    );
  }
}
