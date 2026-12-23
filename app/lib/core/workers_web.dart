/// Work run off the interface's thread; see workers_native.dart. The web
/// has the one thread, so it is run here, after letting a frame through.
abstract final class Workers {
  static Future<R> run<M, R>(R Function(M) task, M message, {required int weight, bool urgent = false}) async {
    if (weight >= inlineBelow) await Future<void>.delayed(Duration.zero);
    return task(message);
  }

  static const inlineBelow = 8 << 10;
}
