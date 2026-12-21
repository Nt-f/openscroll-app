import 'dart:js_interop';

@JS('navigator.storage')
external _StorageManager? get _storage;

extension type _StorageManager(JSObject _) implements JSObject {
  external JSPromise<_Estimate> estimate();
}

extension type _Estimate(JSObject _) implements JSObject {
  external JSNumber? get quota;
}

Future<int?> storageQuota() async {
  try {
    final storage = _storage;
    if (storage == null) return null;
    final quota = (await storage.estimate().toDart).quota?.toDartDouble;
    return quota == null || quota <= 0 ? null : quota.toInt();
  } catch (_) {
    return null;
  }
}
