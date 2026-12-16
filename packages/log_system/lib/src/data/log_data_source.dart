/// One destination a log line can reach.
///
/// Implementations are the console and the crash reporter. Every method
/// returns `Future<void>` rather than `void` even where the work is
/// synchronous, so a sink that later becomes async does not change this
/// interface and every fan-out can await uniformly.
abstract class LogDataSource {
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
