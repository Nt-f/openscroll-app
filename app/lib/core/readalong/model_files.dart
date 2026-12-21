/// The read-along model on disk: downloaded once (about 95 MB), unpacked,
/// kept in the app's support folder. Native only; on the web there is none.
library;

import 'model_files_native.dart' if (dart.library.js_interop) 'model_files_web.dart' as platform;

/// The model the app uses. A new model gets a new name: the folder is keyed
/// by it, and the old one is removed.
const readAlongModel = 'ashk-k8n-v1';
const readAlongModelUrl = 'https://models.nt-wrks.xyz/models/$readAlongModel.mlpackage.zip';

/// The unpacked model: its .mlpackage and the self-check clip and reference.
class ModelFiles {
  ModelFiles(this.package, this.checkPcm, this.checkJson);
  final String package;
  final List<int> checkPcm;
  final String checkJson;
}

/// The model's files, downloading them first if need be. [progress] gets
/// bytes done and total (0 when unknown).
Future<ModelFiles> ensureModelFiles({void Function(int done, int total)? progress}) =>
    platform.ensureModelFiles(readAlongModel, readAlongModelUrl, progress: progress);

/// Whether the model is already on this device.
Future<bool> modelFilesPresent() => platform.modelFilesPresent(readAlongModel);

/// The Neural Engine probe pack (Mishniac train/export_ane_probe.py): small
/// cuts of the model, to find out what keeps the Neural Engine from loading
/// it. Downloaded only when asked for, from the read-along report.
const aneProbe = 'ane-probe-v1';
const aneProbeUrl = 'https://models.nt-wrks.xyz/models/$aneProbe.zip';

/// A text file of the probe pack.
Future<String> readProbeFile(String path) => platform.readProbeFile(path);

/// The probe pack's folder, downloading it first if need be.
Future<String> ensureProbeFiles({void Function(int done, int total)? progress}) =>
    platform.ensureProbeFiles(aneProbe, aneProbeUrl, progress: progress);

/// Why the Neural Engine is not to be tried for the model on this device:
/// never asked for, or given up on. Null when it is to be tried (asked for
/// with [setAneFailed] null, or it has worked: [setAneWorked]).
Future<String?> aneFailed() => platform.aneFailed(readAlongModel);

Future<void> setAneFailed(String? why) => platform.setAneFailed(readAlongModel, why);

Future<void> setAneWorked() => platform.setAneWorked(readAlongModel);

/// Why the Neural Engine is not tried when it has never been asked for.
const aneOffReason = platform.aneOff;

/// Removes the downloaded model (Settings, to free the space).
Future<void> deleteModelFiles() => platform.deleteModelFiles();
