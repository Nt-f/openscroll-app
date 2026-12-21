// Read-along on Apple devices: the acoustic model on Core ML, and the microphone.
//
// Method channel "openscroll/readalong":
//   available()                          -> Bool (Core ML can run the model: iOS 17 / macOS 14)
//   compile({package})                   -> {path, ms}: compiles an .mlpackage once, next to it (.mlmodelc)
//   load({path, units})                  -> {id, ms}: units "ane" (CPU + Neural Engine), "cpu", "gpu", "all"
//   run({id, audio: Float32List})        -> {logp: Float32List, frames, classes, ms}
//   plan({path, units})                  -> {ops, byDevice: {ane, gpu, cpu}, cost: {...}, offAne: [type x n]}
//                                           (iOS 17.4 / macOS 14.4; where each op of the model would run)
//   unload({id})
//   keepAwake({on})                      : iOS keeps the screen on (no auto-lock) while on
//   health()                             -> {bgLateMax, mainLateMax (s), thermal (0-3), memMB (iOS)}: a watchdog
//                                           started by available(), to tell a blocked main thread from a
//                                           starved device
//   micPermission()                      -> Bool
// Event channel "openscroll/readalong/mic": listening starts the microphone; events are Float32List
// chunks of 16 kHz mono audio; cancelling stops it.
// lib/core/readalong/coreml.dart is the Dart side.

import AVFoundation
import CoreML
import Foundation
import os

#if os(iOS)
  import Flutter
  import UIKit
#else
  import FlutterMacOS
#endif

public class ReadAlongCoreMLPlugin: NSObject, FlutterPlugin, FlutterStreamHandler {
  // Each model runs on its own serial queue, and loads go on a concurrent one:
  // a Neural Engine load (the device compiling the model for it, the first
  // time) can take minutes, and must not hold up the CPU's.
  private var models: [Int: (model: MLModel, queue: DispatchQueue)] = [:]
  private var nextId = 1
  private let lock = NSLock()
  private let queue = DispatchQueue(label: "openscroll.readalong.compile", qos: .userInitiated)
  private let loads = DispatchQueue(label: "openscroll.readalong.load", qos: .userInitiated, attributes: .concurrent)

  private func model(_ id: Int) -> (model: MLModel, queue: DispatchQueue)? {
    lock.lock()
    defer { lock.unlock() }
    return models[id]
  }
  private let mic = Microphone()

  public static func register(with registrar: FlutterPluginRegistrar) {
    let instance = ReadAlongCoreMLPlugin()
    #if os(iOS)
      let messenger = registrar.messenger()
    #else
      let messenger = registrar.messenger
    #endif
    let channel = FlutterMethodChannel(name: "openscroll/readalong", binaryMessenger: messenger)
    registrar.addMethodCallDelegate(instance, channel: channel)
    let events = FlutterEventChannel(name: "openscroll/readalong/mic", binaryMessenger: messenger)
    events.setStreamHandler(instance)
  }

  // MARK: methods

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "available":
      startWatch()
      if #available(iOS 17.0, macOS 14.0, *) { result(true) } else { result(false) }
    case "health":
      startWatch()
      result(health())
    case "keepAwake":
      // Reading aloud leaves the screen untouched; locked, the app stops.
      #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = args["on"] as? Bool ?? false
      #endif
      result(nil)
    case "compile":
      guard let path = args["path"] as? String else { return result(badArgs()) }
      queue.async { self.reply(result) { try self.compile(path) } }
    case "load":
      guard let path = args["path"] as? String else { return result(badArgs()) }
      let units = args["units"] as? String ?? "ane"
      loads.async { self.reply(result) { try self.load(path, units) } }
    case "run":
      guard let id = args["id"] as? Int, let audio = args["audio"] as? FlutterStandardTypedData else {
        return result(badArgs())
      }
      guard let m = model(id) else {
        return result(FlutterError(code: "coreml", message: "no model \(id)", details: nil))
      }
      m.queue.async { self.reply(result) { try self.run(m.model, audio.data) } }
    case "runZeros":
      // one run on zeros of the model's own input: the Neural Engine probes,
      // whose inputs are not all audio
      guard let id = args["id"] as? Int, let m = model(id) else { return result(badArgs()) }
      m.queue.async { self.reply(result) { try self.runZeros(m.model) } }
    case "plan":
      guard let path = args["path"] as? String else { return result(badArgs()) }
      let units = args["units"] as? String ?? "ane"
      if #available(iOS 17.4, macOS 14.4, *) {
        Task {
          do {
            let r = try await self.plan(path, units)
            DispatchQueue.main.async { result(r) }
          } catch {
            DispatchQueue.main.async { result(FlutterError(code: "plan", message: "\(error)", details: nil)) }
          }
        }
      } else {
        result(["unavailable": "needs iOS 17.4 / macOS 14.4"])
      }
    case "unload":
      let id = args["id"] as? Int ?? 0
      lock.lock()
      models[id] = nil
      lock.unlock()
      result(nil)
    case "micPermission":
      Microphone.requestPermission { ok in DispatchQueue.main.async { result(ok) } }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: watchdog

  // A tick a second on a background queue. How late it comes says whether
  // the whole device is starved; how late its hop onto the main thread runs
  // says whether the main thread (where Dart runs too) is held.
  private var watch: DispatchSourceTimer?
  private var lastTick: DispatchTime?
  private var bgLateMax = 0.0
  private var mainLateMax = 0.0
  private let watchQueue = DispatchQueue(label: "openscroll.readalong.watch", qos: .utility)

  private func startWatch() {
    lock.lock()
    defer { lock.unlock() }
    if watch != nil { return }
    let t = DispatchSource.makeTimerSource(queue: watchQueue)
    t.schedule(deadline: .now() + 1, repeating: 1.0)
    t.setEventHandler { [weak self] in
      guard let self = self else { return }
      let now = DispatchTime.now()
      if let last = self.lastTick {
        let late = Double(now.uptimeNanoseconds - last.uptimeNanoseconds) / 1e9 - 1.0
        self.lock.lock()
        self.bgLateMax = max(self.bgLateMax, late)
        self.lock.unlock()
      }
      self.lastTick = now
      DispatchQueue.main.async {
        let late = Double(DispatchTime.now().uptimeNanoseconds - now.uptimeNanoseconds) / 1e9
        self.lock.lock()
        self.mainLateMax = max(self.mainLateMax, late)
        self.lock.unlock()
      }
    }
    t.resume()
    watch = t
  }

  private func health() -> [String: Any] {
    lock.lock()
    var r: [String: Any] = ["bgLateMax": bgLateMax, "mainLateMax": mainLateMax]
    lock.unlock()
    r["thermal"] = ProcessInfo.processInfo.thermalState.rawValue
    #if os(iOS)
      r["memMB"] = Double(os_proc_available_memory()) / 1e6
    #endif
    return r
  }

  private func badArgs() -> FlutterError {
    FlutterError(code: "args", message: "bad arguments", details: nil)
  }

  private func reply(_ result: @escaping FlutterResult, _ body: () throws -> Any?) {
    do {
      let r = try body()
      DispatchQueue.main.async { result(r) }
    } catch {
      DispatchQueue.main.async {
        result(FlutterError(code: "coreml", message: "\(error)", details: nil))
      }
    }
  }

  private static func ms(since t0: DispatchTime) -> Double {
    Double(DispatchTime.now().uptimeNanoseconds - t0.uptimeNanoseconds) / 1e6
  }

  private func compile(_ path: String) throws -> [String: Any] {
    let src = URL(fileURLWithPath: path)
    let dst = src.deletingPathExtension().appendingPathExtension("mlmodelc")
    let fm = FileManager.default
    if fm.fileExists(atPath: dst.path) { return ["path": dst.path, "ms": 0.0] }
    let t0 = DispatchTime.now()
    let tmp = try MLModel.compileModel(at: src)
    try? fm.removeItem(at: dst)
    try fm.moveItem(at: tmp, to: dst)
    return ["path": dst.path, "ms": Self.ms(since: t0)]
  }

  private static func config(_ units: String) -> MLModelConfiguration {
    let c = MLModelConfiguration()
    switch units {
    case "cpu": c.computeUnits = .cpuOnly
    case "gpu": c.computeUnits = .cpuAndGPU
    case "all": c.computeUnits = .all
    default:
      if #available(iOS 16.0, macOS 13.0, *) { c.computeUnits = .cpuAndNeuralEngine } else { c.computeUnits = .all }
    }
    return c
  }

  private func load(_ path: String, _ units: String) throws -> [String: Any] {
    let t0 = DispatchTime.now()
    let model = try MLModel(contentsOf: URL(fileURLWithPath: path), configuration: Self.config(units))
    lock.lock()
    let id = nextId
    nextId += 1
    models[id] = (model, DispatchQueue(label: "openscroll.readalong.run.\(id)", qos: .userInitiated))
    lock.unlock()
    return ["id": id, "ms": Self.ms(since: t0)]
  }

  private func runZeros(_ model: MLModel) throws -> [String: Any] {
    var inputs: [String: Any] = [:]
    for (name, d) in model.modelDescription.inputDescriptionsByName {
      guard let c = d.multiArrayConstraint else { continue }
      let a = try MLMultiArray(shape: c.shape, dataType: .float32)
      memset(a.dataPointer, 0, a.count * 4)
      inputs[name] = a
    }
    let t0 = DispatchTime.now()
    let out = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: inputs))
    let ms = Self.ms(since: t0)
    let shapes = out.featureNames.sorted().map { n in
      "\(n) \(out.featureValue(for: n)?.multiArrayValue?.shape.map { $0.intValue } ?? [])"
    }
    return ["ms": ms, "outputs": shapes.joined(separator: ", ")]
  }

  private func run(_ model: MLModel, _ data: Data) throws -> [String: Any] {
    let n = data.count / 4
    let input = try MLMultiArray(shape: [1, NSNumber(value: n)], dataType: .float32)
    data.withUnsafeBytes { raw in
      let dst = input.dataPointer.bindMemory(to: Float.self, capacity: n)
      raw.bindMemory(to: Float.self).baseAddress.map { dst.update(from: $0, count: n) }
    }
    let t0 = DispatchTime.now()
    let out = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["audio": input]))
    let ms = Self.ms(since: t0)
    guard let logp = out.featureValue(for: "logp")?.multiArrayValue else {
      throw NSError(domain: "readalong", code: 2, userInfo: [NSLocalizedDescriptionKey: "no logp output"])
    }
    let shape = logp.shape.map { $0.intValue }
    let frames = shape.count >= 2 ? shape[shape.count - 2] : 0
    let classes = shape.last ?? 0
    var flat = [Float](repeating: 0, count: frames * classes)
    let strides = logp.strides.map { $0.intValue }
    let st = strides[strides.count - 2]
    let sc = strides[strides.count - 1]
    if logp.dataType == .float32 {
      let p = logp.dataPointer.bindMemory(to: Float.self, capacity: logp.count)
      for t in 0..<frames {
        for c in 0..<classes { flat[t * classes + c] = p[t * st + c * sc] }
      }
    } else {
      for t in 0..<frames {
        for c in 0..<classes {
          flat[t * classes + c] = logp[[0, NSNumber(value: t), NSNumber(value: c)]].floatValue
        }
      }
    }
    let bytes = flat.withUnsafeBufferPointer { Data(buffer: $0) }
    return [
      "logp": FlutterStandardTypedData(float32: bytes), "frames": frames, "classes": classes, "ms": ms,
    ]
  }

  @available(iOS 17.4, macOS 14.4, *)
  private func plan(_ path: String, _ units: String) async throws -> [String: Any] {
    let plan = try await MLComputePlan.load(
      contentsOf: URL(fileURLWithPath: path), configuration: Self.config(units))
    guard case let .program(program) = plan.modelStructure, let main = program.functions["main"] else {
      return ["unavailable": "not an ML program"]
    }
    var count: [String: Int] = ["ane": 0, "gpu": 0, "cpu": 0, "none": 0]
    var cost: [String: Double] = ["ane": 0, "gpu": 0, "cpu": 0]
    var offAne: [String: Int] = [:]
    var ops = 0
    for op in main.block.operations {
      ops += 1
      var dev = "none"
      if let usage = plan.deviceUsage(for: op) {
        switch usage.preferred {
        case .neuralEngine: dev = "ane"
        case .gpu: dev = "gpu"
        case .cpu: dev = "cpu"
        @unknown default: dev = "none"
        }
      }
      count[dev, default: 0] += 1
      if let w = plan.estimatedCost(of: op)?.weight, dev != "none" { cost[dev, default: 0] += w }
      if dev != "ane" && dev != "none" { offAne["\(op.operatorName) (\(dev))", default: 0] += 1 }
    }
    return [
      "ops": ops, "byDevice": count, "cost": cost,
      "offAne": offAne.sorted { $0.value > $1.value }.prefix(12).map { "\($0.key) ×\($0.value)" },
    ]
  }

  // MARK: microphone

  public func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    do {
      try mic.start { chunk in
        let bytes = chunk.withUnsafeBufferPointer { Data(buffer: $0) }
        DispatchQueue.main.async { events(FlutterStandardTypedData(float32: bytes)) }
      }
      return nil
    } catch {
      return FlutterError(code: "mic", message: "\(error)", details: nil)
    }
  }

  public func onCancel(withArguments arguments: Any?) -> FlutterError? {
    mic.stop()
    return nil
  }
}

/// AVAudioEngine input, converted to 16 kHz mono Float32. The tap takes the input's own format
/// (any other format makes installTap throw); AVAudioConverter does the rest.
final class Microphone {
  private let engine = AVAudioEngine()
  private var converter: AVAudioConverter?
  private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
  private var running = false

  static func requestPermission(_ done: @escaping (Bool) -> Void) {
    #if os(iOS)
      if #available(iOS 17.0, *) {
        AVAudioApplication.requestRecordPermission(completionHandler: done)
      } else {
        AVAudioSession.sharedInstance().requestRecordPermission(done)
      }
    #else
      switch AVCaptureDevice.authorizationStatus(for: .audio) {
      case .authorized: done(true)
      case .notDetermined: AVCaptureDevice.requestAccess(for: .audio, completionHandler: done)
      default: done(false)
      }
    #endif
  }

  func start(_ onChunk: @escaping ([Float]) -> Void) throws {
    if running { stop() }
    #if os(iOS)
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth, .mixWithOthers])
      try session.setActive(true)
    #endif
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else {
      throw NSError(domain: "readalong", code: 3, userInfo: [NSLocalizedDescriptionKey: "no microphone input"])
    }
    guard let conv = AVAudioConverter(from: format, to: target) else {
      throw NSError(domain: "readalong", code: 4, userInfo: [NSLocalizedDescriptionKey: "no converter from \(format)"])
    }
    converter = conv
    let ratio = target.sampleRate / format.sampleRate
    input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
      guard let self = self, let conv = self.converter else { return }
      let cap = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 64)
      guard let out = AVAudioPCMBuffer(pcmFormat: self.target, frameCapacity: cap) else { return }
      var fed = false
      var err: NSError?
      conv.convert(to: out, error: &err) { _, status in
        if fed {
          status.pointee = .noDataNow
          return nil
        }
        fed = true
        status.pointee = .haveData
        return buffer
      }
      if err != nil || out.frameLength == 0 { return }
      guard let ch = out.floatChannelData?[0] else { return }
      onChunk(Array(UnsafeBufferPointer(start: ch, count: Int(out.frameLength))))
    }
    engine.prepare()
    try engine.start()
    running = true
  }

  func stop() {
    guard running else { return }
    engine.inputNode.removeTap(onBus: 0)
    engine.stop()
    converter = nil
    running = false
    #if os(iOS)
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    #endif
  }
}
