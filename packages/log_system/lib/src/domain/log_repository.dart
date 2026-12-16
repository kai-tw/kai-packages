/// Where `LogSystem` sends a log line, after severity routing.
///
/// Separate from `LogDataSource` because the two answer different questions:
/// a data source is *one* destination, this is the policy for how many of them
/// a given severity reaches. `debug` going nowhere near the crash reporter is
/// a decision that lives here, not in each sink.
abstract class LogRepository {
  Future<void> logDebug(
    String message, {
    Object? error,
    StackTrace? stackTrace,
  });

  Future<void> logInfo(String message);

  Future<void> logWarning(
    String message, {
    Object? error,
    StackTrace? stackTrace,
  });

  Future<void> logError(
    String message, {
    Object? error,
    StackTrace? stackTrace,
  });

  Future<void> logFatal(
    String message, {
    Object? error,
    StackTrace? stackTrace,
  });

  Future<void> logEvent(String name, {Map<String, Object>? parameters});
}
