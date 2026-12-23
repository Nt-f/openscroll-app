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

/// The same model rebuilt for the Neural Engine, in stages (Mishniac
/// train/export_ane.py; about 113 MB). Downloaded behind the first start, which
/// listens on the CPU meanwhile.
const aneModel = 'ashk-k8n-ane-v1';
const aneStages = 4;
const aneModelUrl = 'https://models.nt-wrks.xyz/models/$aneModel.zip';

/// A text file of the Neural Engine pack.
Future<String> readAneFile(String path) => platform.readAneFile(path);

/// The Neural Engine pack's folder, downloading it first if need be.
Future<String> ensureAneFiles({void Function(int done, int total)? progress}) =>
    platform.ensureAneFiles(aneModel, aneModelUrl, progress: progress);

/// What this device's Neural Engine did with the pack, as saved (JSON; see
/// AneStanding), or null.
Future<String?> readAneStanding() => platform.readAneStanding();
Future<void> writeAneStanding(String json) => platform.writeAneStanding(json);

/// Removes the downloaded model (Settings, to free the space).
Future<void> deleteModelFiles() => platform.deleteModelFiles();
