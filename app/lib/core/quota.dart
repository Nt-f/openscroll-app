import 'quota_native.dart' if (dart.library.js_interop) 'quota_web.dart' as platform;

/// How many bytes this app may store, when the platform says.
///
/// A browser grants each site a share of the disk and reports it through
/// `navigator.storage.estimate()`; native builds have no such grant (the
/// limit is the disk itself), so they answer null and the Offline page
/// shows only what is used.
Future<int?> storageQuota() => platform.storageQuota();
