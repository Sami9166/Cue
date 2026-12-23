import Flutter
import UIKit
import AVFoundation
import AudioToolbox
import CoreMedia
import Photos

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "CuePaddleOcr") {
      let channel = FlutterMethodChannel(name: "cue/paddleOcr", binaryMessenger: registrar.messenger())
      let paddle = PaddleOcr()
      channel.setMethodCallHandler { call, reply in paddle.handle(call, reply) }
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "CueGalleryVideo") {
      let channel = FlutterMethodChannel(name: "cue/galleryVideo", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, reply in
        guard call.method == "localURL" else { reply(FlutterMethodNotImplemented); return }
        guard let id = call.arguments as? String,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject,
              asset.mediaType == .video else { reply(nil); return }
        let options = PHVideoRequestOptions()
        options.version = .original
        options.isNetworkAccessAllowed = false
        PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { video, _, _ in
          let url = (video as? AVURLAsset)?.url
          DispatchQueue.main.async { reply(url?.isFileURL == true ? url?.absoluteString : nil) }
        }
      }
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "CueRehearsal") {
      let channel = FlutterMethodChannel(name: "cue/rehearsal", binaryMessenger: registrar.messenger())
      let voice = Rehearsal(channel: channel)
      channel.setMethodCallHandler { call, reply in voice.handle(call, reply) }
    }
  }
}

private final class SpeechCancellation {
  private let lock = NSLock()
  private var cancelled = false

  func cancel() {
    lock.lock()
    cancelled = true
    lock.unlock()
  }

  func isCancelled() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    return cancelled
  }
}

private final class Rehearsal: NSObject {
  private struct Phrase: Equatable {
    let text: String
    let voice: String

    static func == (lhs: Phrase, rhs: Phrase) -> Bool {
      lhs.text.utf8.elementsEqual(rhs.text.utf8) && lhs.voice == rhs.voice
    }
  }

  private final class SpeechJob {
    let phrase: Phrase
    let cancellation = SpeechCancellation()
    let maxSamples: Int?
    var replies = [FlutterResult]()
    var speakToken: Int?

    init(_ phrase: Phrase, maxSamples: Int? = nil) {
      self.phrase = phrase
      self.maxSamples = maxSamples
    }
  }

  private struct AudioLevel {
    let rms: Double
    let duration: TimeInterval
  }

  private let channel: FlutterMethodChannel
  private let worker = DispatchQueue(label: "cue.supertonic")
  // The model and its ONNX sessions are used only on the serial worker.
  private var model: SupertonicOnnx?
  // Job ownership, playback, the cache, and listening state live on the main queue.
  private var preparation: SpeechJob?
  private var speaking: SpeechJob?
  private var prepared: (phrase: Phrase, samples: [Float])?
  private let maxPreparedSamples = 44100 * 60
  private var player: AVAudioPlayerNode?
  private var playback: AVAudioEngine?
  private var engine: AVAudioEngine?
  private var pending: FlutterResult?
  private var ticket = 0
  private var listenTurnId: Int?
  private var noise = 0.0025
  private var onsetDuration: TimeInterval = 0
  private var onsetFrames = 0
  private var resumedDuration: TimeInterval = 0
  private var quietDuration: TimeInterval = 0
  private var lastSample: TimeInterval?
  private var voiceAnnounced = false
  private var changedSession = false
  private var capturing = false
  private var cameraObserver: NSObjectProtocol?
  private var lastCameraSample: TimeInterval?
  private let audio = AVAudioSession.sharedInstance()

  init(channel: FlutterMethodChannel) {
    self.channel = channel
    super.init()
    NotificationCenter.default.addObserver(self, selector: #selector(stop),
      name: UIApplication.didEnterBackgroundNotification, object: nil)
  }

  private func finish(_ error: String? = nil) {
    let reply = pending
    pending = nil
    if let job = speaking {
      job.speakToken = nil
      if preparation !== job { job.cancellation.cancel() }
      speaking = nil
    }
    player?.stop()
    player = nil
    playback?.stop()
    playback = nil
    if let observer = cameraObserver {
      NotificationCenter.default.removeObserver(observer)
      cameraObserver = nil
    }
    lastCameraSample = nil
    listenTurnId = nil
    if let input = engine {
      input.stop()
      input.inputNode.removeTap(onBus: 0)
      engine = nil
    }
    if changedSession {
      if !capturing {
        try? audio.setActive(false, options: .notifyOthersOnDeactivation)
      }
      changedSession = false
    }
    if let code = error {
      reply?(FlutterError(code: code, message: nil, details: nil))
    } else {
      reply?(nil)
    }
  }

  private func stopActive() {
    ticket += 1
    finish("cancelled")
  }

  private func cancelPreparation() {
    guard let job = preparation else { return }
    preparation = nil
    if speaking !== job { job.cancellation.cancel() }
    let replies = job.replies
    job.replies.removeAll()
    for reply in replies {
      reply(FlutterError(code: "cancelled", message: nil, details: nil))
    }
  }

  @objc private func stop() {
    stopActive()
    cancelPreparation()
    prepared = nil
  }

  private static func phrase(_ args: [String: Any]?) -> Phrase? {
    guard let voice = args?["voice"] as? String,
          let text = args?["text"] as? String,
          ["M1", "F1", "M2", "F2", "M3", "F3"].contains(voice),
          !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    return Phrase(text: text, voice: voice)
  }

  func handle(_ call: FlutterMethodCall, _ reply: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]
    switch call.method {
    case "supports":
      reply((call.arguments as? String) == "supertonic-onnx")
    case "modelDirectory":
      do { reply(try Self.modelDirectory().path) }
      catch { reply(FlutterError(code: "storage", message: nil, details: nil)) }
    case "stop":
      stop()
      reply(nil)
    case "captureMode":
      stopActive()
      let enabled = args?["enabled"] as? Bool ?? false
      if enabled {
        do {
          if audio.category != .playAndRecord {
            try audio.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
          }
          try audio.setActive(true)
          capturing = true
        } catch {
          reply(FlutterError(code: "audioSession", message: nil, details: nil))
          return
        }
      } else {
        // The camera owns the audio session while recording and after stopping.
        capturing = false
      }
      reply(nil)
    case "prepare":
      guard let phrase = Self.phrase(args), phrase.text.utf16.count <= 4000 else {
        reply(FlutterError(code: "unavailable", message: nil, details: nil))
        return
      }
      prepare(phrase, reply)
    case "speak":
      stopActive()
      pending = reply
      guard let phrase = Self.phrase(args) else { finish("unavailable"); return }
      let token = ticket
      if let cached = prepared, cached.phrase == phrase {
        play(cached.samples, token)
      } else {
        let job: SpeechJob
        if let preparing = preparation, preparing.phrase == phrase {
          job = preparing
        } else {
          job = SpeechJob(phrase)
          generate(job)
        }
        job.speakToken = token
        speaking = job
      }
    case "listen":
      stopActive()
      pending = reply
      listenTurnId = args?["turnId"] as? Int
      let token = ticket
      let delay = max(0.1, Double(args?["silenceMs"] as? Int ?? 1500) / 1000)
      audio.requestRecordPermission { granted in
        DispatchQueue.main.async {
          guard self.ticket == token else { return }
          guard granted else { self.finish("microphone"); return }
          self.listen(token, delay)
        }
      }
    default:
      reply(FlutterMethodNotImplemented)
    }
  }

  private func prepare(_ phrase: Phrase, _ reply: @escaping FlutterResult) {
    if let cached = prepared, cached.phrase == phrase {
      cancelPreparation()
      reply(nil)
      return
    }
    if let job = preparation, job.phrase == phrase {
      job.replies.append(reply)
      return
    }
    cancelPreparation()
    if let job = speaking, job.phrase == phrase {
      preparation = job
      job.replies.append(reply)
    } else {
      let job = SpeechJob(phrase, maxSamples: maxPreparedSamples)
      preparation = job
      job.replies.append(reply)
      generate(job)
    }
  }

  private func generate(_ job: SpeechJob) {
    worker.async {
      guard !job.cancellation.isCancelled() else { return }
      let samples: [Float]?
      do {
        if self.model == nil {
          self.model = try SupertonicOnnx(directory: Self.modelDirectory())
        }
        samples = try self.model?.synthesize(job.phrase.text, voice: job.phrase.voice,
                                             cancellation: job.cancellation, maxSamples: job.maxSamples)
      } catch {
        samples = nil
      }
      DispatchQueue.main.async { self.generated(job, samples) }
    }
  }

  private func generated(_ job: SpeechJob, _ samples: [Float]?) {
    let forPreparation = preparation === job
    let forSpeech = speaking === job
    guard forPreparation || forSpeech else { return }
    let usable = samples.flatMap { $0.isEmpty ? nil : $0 }
    if forPreparation {
      preparation = nil
      let replies = job.replies
      job.replies.removeAll()
      if let samples = usable, samples.count <= maxPreparedSamples {
        prepared = (job.phrase, samples)
        for reply in replies { reply(nil) }
      } else {
        for reply in replies {
          reply(FlutterError(code: "unavailable", message: nil, details: nil))
        }
      }
    }
    if forSpeech {
      speaking = nil
      let token = job.speakToken
      job.speakToken = nil
      guard let token = token, token == ticket, pending != nil else { return }
      if let samples = usable {
        play(samples, token)
      } else if forPreparation && !job.cancellation.isCancelled() {
        // A failed pre-generation can still be retried as an ordinary speak.
        let fallback = SpeechJob(job.phrase)
        fallback.speakToken = token
        speaking = fallback
        generate(fallback)
      } else {
        finish("unavailable")
      }
    }
  }

  private static func modelDirectory() throws -> URL {
    let files = FileManager.default
    let base = try files.url(for: .applicationSupportDirectory, in: .userDomainMask,
                             appropriateFor: nil, create: true)
    var directory = base.appendingPathComponent("Cue/voice/supertonic-3-w8-fp32", isDirectory: true)
    try files.createDirectory(at: directory, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try directory.setResourceValues(values)
    return directory
  }

  private func listen(_ token: Int, _ delay: Double) {
    do {
      noise = 0.0025
      onsetDuration = 0
      onsetFrames = 0
      resumedDuration = 0
      quietDuration = 0
      lastSample = nil
      voiceAnnounced = false
      if capturing {
        lastCameraSample = ProcessInfo.processInfo.systemUptime
        cameraObserver = NotificationCenter.default.addObserver(
          forName: Notification.Name("cue.camera.audioSample"), object: nil, queue: nil
        ) { [weak self] notification in
          guard let object = notification.object else { return }
          let reference = object as AnyObject
          guard CFGetTypeID(reference) == CMSampleBufferGetTypeID() else { return }
          let sample = unsafeBitCast(reference, to: CMSampleBuffer.self)
          guard let level = Self.cameraLevel(sample) else { return }
          let now = ProcessInfo.processInfo.systemUptime
          DispatchQueue.main.async {
            guard let owner = self, owner.ticket == token, owner.cameraObserver != nil else { return }
            owner.lastCameraSample = now
            owner.receiveVoice(level, at: now, delay: delay)
          }
        }
        watchCamera(token)
        return
      }
      try audio.setCategory(.record, mode: .measurement)
      try audio.setActive(true)
      changedSession = true
      let input = AVAudioEngine()
      let node = input.inputNode
      let format = node.outputFormat(forBus: 0)
      guard format.sampleRate > 0, format.channelCount > 0,
            format.commonFormat == .pcmFormatFloat32 else { finish("microphone"); return }
      node.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0,
              buffer.format.sampleRate > 0 else { return }
        var sum: Double = 0
        var squares: Double = 0
        var peakSquare: Double = 0
        let count = Int(buffer.frameLength)
        for i in 0..<count {
          let sample = Double(samples[i])
          let square = sample * sample
          sum += sample
          squares += square
          peakSquare = max(peakSquare, square)
        }
        let mean = sum / Double(count)
        let rms = sqrt(max(0, (squares - peakSquare) / Double(count) - mean * mean))
        let level = AudioLevel(rms: rms, duration: Double(count) / buffer.format.sampleRate)
        let now = ProcessInfo.processInfo.systemUptime
        DispatchQueue.main.async {
          guard let owner = self, owner.ticket == token, owner.engine != nil else { return }
          owner.receiveVoice(level, at: now, delay: delay)
        }
      }
      engine = input
      try input.start()
    } catch { finish("microphone") }
  }

  private func watchCamera(_ token: Int) {
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
      guard let owner = self, owner.ticket == token, owner.cameraObserver != nil,
            let last = owner.lastCameraSample else { return }
      if ProcessInfo.processInfo.systemUptime - last >= 3 {
        owner.finish("microphone")
      } else {
        owner.watchCamera(token)
      }
    }
  }

  private func receiveVoice(_ level: AudioLevel, at now: TimeInterval, delay: Double) {
    guard level.rms.isFinite, level.duration.isFinite, level.duration > 0 else { return }
    if let previous = lastSample, now - previous > max(0.12, level.duration * 3) {
      onsetDuration = 0
      onsetFrames = 0
      resumedDuration = 0
      quietDuration = 0
    }
    lastSample = now
    let threshold = max(0.006, min(0.035, noise * 2.5))
    let voiced = level.rms >= threshold
    if voiced {
      onsetDuration = min(0.09, onsetDuration + min(level.duration, 0.09))
      onsetFrames = min(2, onsetFrames + 1)
      if !voiceAnnounced && onsetDuration >= 0.09 && onsetFrames >= 2 {
        voiceAnnounced = true
        resumedDuration = 0.03
        if let turnId = listenTurnId {
          channel.invokeMethod("voiceDetected", arguments: ["turnId": turnId])
        }
      }
      if voiceAnnounced {
        resumedDuration = min(0.03, resumedDuration + level.duration)
        if resumedDuration >= 0.03 { quietDuration = 0 } else { quietDuration += level.duration }
      }
    } else {
      onsetDuration = max(0, onsetDuration - level.duration * 2)
      onsetFrames = onsetDuration == 0 ? 0 : max(0, onsetFrames - 1)
      resumedDuration = 0
      if voiceAnnounced {
        quietDuration += level.duration
      } else if onsetDuration == 0 {
        let alpha = 1 - exp(-level.duration / 0.5)
        noise = max(0.0005, min(0.014, noise * (1 - alpha) + level.rms * alpha))
      }
    }
    // Silence before a confirmed onset never ends the turn.
    if voiceAnnounced && !voiced && quietDuration >= delay { finish() }
  }

  // Camera audio is uncompressed PCM. Read the sample synchronously on its capture queue.
  private static func cameraLevel(_ sample: CMSampleBuffer) -> AudioLevel? {
    guard let description = CMSampleBufferGetFormatDescription(sample),
          let format = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
          format.mFormatID == kAudioFormatLinearPCM, format.mSampleRate > 0,
          (format.mFormatFlags & kAudioFormatFlagIsBigEndian) == 0,
          let block = CMSampleBufferGetDataBuffer(sample) else { return nil }
    let frames = CMSampleBufferGetNumSamples(sample)
    let length = CMBlockBufferGetDataLength(block)
    guard frames > 0, length > 0 else { return nil }
    let duration = Double(frames) / format.mSampleRate
    func rms<T>(_ values: inout [T], scale: (T) -> Double) -> AudioLevel? {
      guard !values.isEmpty else { return nil }
      let result = values.withUnsafeMutableBytes { bytes in
        CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes.count, destination: bytes.baseAddress!)
      }
      guard result == noErr else { return nil }
      var sum: Double = 0
      var squares: Double = 0
      var peakSquare: Double = 0
      for value in values {
        let x = scale(value)
        let square = x * x
        sum += x
        squares += square
        peakSquare = max(peakSquare, square)
      }
      let count = Double(values.count)
      let mean = sum / count
      let rms = sqrt(max(0, (squares - peakSquare) / count - mean * mean))
      return AudioLevel(rms: rms, duration: duration)
    }
    if format.mBitsPerChannel == 16 && (format.mFormatFlags & kAudioFormatFlagIsSignedInteger) != 0 {
      var values = [Int16](repeating: 0, count: length / 2)
      return rms(&values) { Double($0) / 32768 }
    }
    if format.mBitsPerChannel == 32 && (format.mFormatFlags & kAudioFormatFlagIsFloat) != 0 {
      var values = [Float](repeating: 0, count: length / 4)
      return rms(&values) { Double($0) }
    }
    if format.mBitsPerChannel == 32 && (format.mFormatFlags & kAudioFormatFlagIsSignedInteger) != 0 {
      var values = [Int32](repeating: 0, count: length / 4)
      return rms(&values) { Double($0) / 2147483648 }
    }
    return nil
  }

  private func play(_ samples: [Float], _ token: Int) {
    guard !samples.isEmpty,
          let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1),
          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
          let dest = buffer.floatChannelData?[0] else { finish("unavailable"); return }
    buffer.frameLength = buffer.frameCapacity
    samples.withUnsafeBufferPointer { src in dest.update(from: src.baseAddress!, count: samples.count) }
    do {
      if !capturing {
        try audio.setCategory(.playback, mode: .spokenAudio)
        try audio.setActive(true)
        changedSession = true
      }
      let output = AVAudioEngine()
      let node = AVAudioPlayerNode()
      playback = output
      player = node
      output.attach(node)
      output.connect(node, to: output.mainMixerNode, format: format)
      try output.start()
      node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { _ in
        DispatchQueue.main.async {
          if self.ticket == token { self.finish() }
        }
      }
      node.play()
    } catch { finish("unavailable") }
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
    if let observer = cameraObserver { NotificationCenter.default.removeObserver(observer) }
  }
}



/// CPU inference for the pinned Supertonic 3 W8-FP32 ONNX files.
/// The sessions and style tensors are used only on Rehearsal's serial worker.
private final class SupertonicOnnx {
  private struct Style {
    let ttl: ORTValue
    let dp: ORTValue
  }

  private let directory: URL
  private let environment: ORTEnv
  private let duration: ORTSession
  private let encoder: ORTSession
  private let vector: ORTSession
  private let vocoder: ORTSession
  private let indexer: [Int]
  private let sampleRate: Int
  private let chunkSize: Int
  private let latentChannels: Int
  private var styles: [String: Style] = [:]

  private static func json(_ url: URL) throws -> Any {
    try JSONSerialization.jsonObject(with: Data(contentsOf: url))
  }

  private static func invalid() -> NSError {
    NSError(domain: "CueSupertonic", code: 1, userInfo: nil)
  }

  init(directory: URL) throws {
    self.directory = directory
    let onnx = directory.appendingPathComponent("onnx", isDirectory: true)
    let env = try ORTEnv(loggingLevel: .warning)
    let options = try ORTSessionOptions()
    try options.setIntraOpNumThreads(2)
    func session(_ name: String) throws -> ORTSession {
      try ORTSession(env: env, modelPath: onnx.appendingPathComponent(name + ".onnx").path,
                     sessionOptions: options)
    }
    guard let config = try Self.json(onnx.appendingPathComponent("tts.json")) as? [String: Any],
          let ae = config["ae"] as? [String: Any],
          let ttl = config["ttl"] as? [String: Any],
          let rate = ae["sample_rate"] as? Int,
          let base = ae["base_chunk_size"] as? Int,
          let factor = ttl["chunk_compress_factor"] as? Int,
          let latent = ttl["latent_dim"] as? Int,
          rate == 44100, base > 0, factor > 0, latent > 0,
          let indices = try Self.json(onnx.appendingPathComponent("unicode_indexer.json")) as? [Int],
          indices.count >= 65536 else { throw Self.invalid() }
    environment = env
    sampleRate = rate
    chunkSize = base * factor
    latentChannels = latent * factor
    indexer = indices
    duration = try session("duration_predictor")
    encoder = try session("text_encoder")
    vector = try session("vector_estimator")
    vocoder = try session("vocoder")
  }

  private static func tensor<T>(_ values: [T], type: ORTTensorElementDataType,
                                shape: [Int]) throws -> ORTValue {
    guard !values.isEmpty, shape.reduce(1, *) == values.count else { throw invalid() }
    let data = values.withUnsafeBufferPointer {
      Data(bytes: $0.baseAddress!, count: $0.count * MemoryLayout<T>.stride)
    }
    return try ORTValue(tensorData: NSMutableData(data: data), elementType: type,
                        shape: shape.map { NSNumber(value: $0) })
  }

  private static func floats(_ value: ORTValue) throws -> [Float] {
    let data = try value.tensorData() as Data
    guard data.count > 0, data.count % MemoryLayout<Float>.stride == 0 else { throw invalid() }
    var output = [Float](repeating: 0, count: data.count / MemoryLayout<Float>.stride)
    withExtendedLifetime(value) {
      _ = output.withUnsafeMutableBytes { data.copyBytes(to: $0) }
    }
    return output
  }

  private static func run(_ session: ORTSession, _ inputs: [String: ORTValue],
                          output: String) throws -> ORTValue {
    guard let value = try session.run(withInputs: inputs, outputNames: [output],
                                      runOptions: nil)[output] else { throw invalid() }
    return value
  }

  private static func flatten(_ value: Any, into result: inout [Float]) throws {
    if let number = value as? NSNumber {
      result.append(number.floatValue)
    } else if let array = value as? [Any] {
      for element in array { try flatten(element, into: &result) }
    } else {
      throw invalid()
    }
  }

  private func style(_ voice: String) throws -> Style {
    if let cached = styles[voice] { return cached }
    let file = directory.appendingPathComponent("voice_styles", isDirectory: true)
      .appendingPathComponent(voice + ".json")
    guard let json = try Self.json(file) as? [String: Any] else { throw Self.invalid() }
    func read(_ name: String) throws -> ORTValue {
      guard let object = json[name] as? [String: Any],
            let dims = object["dims"] as? [Int],
            let data = object["data"] else { throw Self.invalid() }
      var values = [Float]()
      try Self.flatten(data, into: &values)
      return try Self.tensor(values, type: .float, shape: dims)
    }
    let result = try Style(ttl: read("style_ttl"), dp: read("style_dp"))
    styles[voice] = result
    return result
  }

  private func textIds(_ input: String) -> [Int64] {
    let decomposed = input.decomposedStringWithCompatibilityMapping
    let scalars = decomposed.unicodeScalars.filter { scalar in
      let v = scalar.value
      return !((0x1f300...0x1faff).contains(v) || (0x2600...0x26ff).contains(v) ||
               (0x2700...0x27bf).contains(v) || (0x1f1e6...0x1f1ff).contains(v) ||
               "♥☆♡©\\".unicodeScalars.contains(scalar))
    }
    var text = String(String.UnicodeScalarView(scalars))
    let replacements = [
      ("–", "-"), ("‑", "-"), ("—", "-"), ("_", " "),
      ("“", "\""), ("”", "\""), ("‘", "'"), ("’", "'"), ("´", "'"), ("`", "'"),
      ("[", " "), ("]", " "), ("|", " "), ("/", " "), ("#", " "), ("→", " "), ("←", " "),
      ("@", " at "), ("e.g.,", "for example, "), ("i.e.,", "that is, ")
    ]
    for (old, new) in replacements { text = text.replacingOccurrences(of: old, with: new) }
    for mark in [",", ".", "!", "?", ";", ":", "'"] {
      text = text.replacingOccurrences(of: " " + mark, with: mark)
    }
    for mark in ["\"", "'", "`"] {
      while text.contains(mark + mark) { text = text.replacingOccurrences(of: mark + mark, with: mark) }
    }
    text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if let last = text.last, !".!?;:,'\"')]}…。」』】〉》›»".contains(last) { text += "." }
    text = "<ko>" + text + "</ko>"
    return text.unicodeScalars.map { scalar in
      let value = Int(scalar.value)
      return Int64(value < indexer.count ? indexer[value] : indexer[32])
    }
  }

  private func chunks(_ text: String) -> [String] {
    let characters = Array(text)
    var result = [String]()
    var start = 0
    while start < characters.count {
      let end = min(start + 120, characters.count)
      var split = end
      if end < characters.count {
        let lower = start + 60
        for i in stride(from: end - 1, through: lower, by: -1) {
          if ".!?。！？".contains(characters[i]) { split = i + 1; break }
        }
        if split == end {
          for i in stride(from: end - 1, through: lower, by: -1) {
            if characters[i].isWhitespace { split = i + 1; break }
          }
        }
      }
      let part = String(characters[start..<split]).trimmingCharacters(in: .whitespacesAndNewlines)
      if !part.isEmpty { result.append(part) }
      start = split
    }
    return result
  }

  private func synthesizeChunk(_ text: String, style: Style,
                               cancellation: SpeechCancellation) throws -> [Float] {
    let ids = textIds(text)
    let count = ids.count
    let idTensor = try Self.tensor(ids, type: .int64, shape: [1, count])
    let mask = try Self.tensor([Float](repeating: 1, count: count), type: .float, shape: [1, 1, count])
    let durationValue = try Self.run(duration, ["text_ids": idTensor, "style_dp": style.dp,
                                                "text_mask": mask], output: "duration")
    guard let raw = try Self.floats(durationValue).first else { throw Self.invalid() }
    let seconds = Double(raw) / 1.05
    guard seconds.isFinite, seconds > 0, seconds < 120 else { throw Self.invalid() }
    let samples = Int(seconds * Double(sampleRate))
    let frames = max(1, (samples + chunkSize - 1) / chunkSize)
    if cancellation.isCancelled() { return [] }
    let embedding = try Self.run(encoder, ["text_ids": idTensor, "style_ttl": style.ttl,
                                         "text_mask": mask], output: "text_emb")
    let latentMask = try Self.tensor([Float](repeating: 1, count: frames), type: .float, shape: [1, 1, frames])
    let total = try Self.tensor([Float(8)], type: .float, shape: [1])
    var randomState: UInt64 = 42
    func uniform() -> Double {
      randomState = randomState &+ 0x9e3779b97f4a7c15
      var value = randomState
      value = (value ^ (value >> 30)) &* 0xbf58476d1ce4e5b9
      value = (value ^ (value >> 27)) &* 0x94d049bb133111eb
      value ^= value >> 31
      return (Double(value >> 12) + 0.5) / 4503599627370496.0
    }
    var noise = [Float](repeating: 0, count: latentChannels * frames)
    var i = 0
    while i < noise.count {
      let radius = sqrt(-2 * log(uniform()))
      let angle = 2 * Double.pi * uniform()
      noise[i] = Float(radius * cos(angle))
      if i + 1 < noise.count { noise[i + 1] = Float(radius * sin(angle)) }
      i += 2
    }
    var latent = try Self.tensor(noise, type: .float, shape: [1, latentChannels, frames])
    for step in 0..<8 {
      if cancellation.isCancelled() { return [] }
      let current = try Self.tensor([Float(step)], type: .float, shape: [1])
      latent = try Self.run(vector, ["noisy_latent": latent, "text_emb": embedding,
        "style_ttl": style.ttl, "text_mask": mask, "latent_mask": latentMask,
        "current_step": current, "total_step": total], output: "denoised_latent")
    }
    if cancellation.isCancelled() { return [] }
    let wave = try Self.run(vocoder, ["latent": latent], output: "wav_tts")
    var result = Array(try Self.floats(wave).prefix(samples))
    guard !result.isEmpty, result.allSatisfy({ $0.isFinite }) else { throw Self.invalid() }
    if result.count < samples {
      result.append(contentsOf: repeatElement(Float(0), count: samples - result.count))
    }
    return result
  }

  func synthesize(_ text: String, voice: String, cancellation: SpeechCancellation,
                  maxSamples: Int? = nil) throws -> [Float] {
    let selected = try style(voice)
    var result = [Float]()
    for part in chunks(text) {
      if cancellation.isCancelled() { return [] }
      let chunk = try synthesizeChunk(part, style: selected, cancellation: cancellation)
      if cancellation.isCancelled() { return [] }
      let pause = result.isEmpty ? 0 : sampleRate * 3 / 10
      if let limit = maxSamples, result.count + pause + chunk.count > limit { throw Self.invalid() }
      if pause > 0 { result.append(contentsOf: repeatElement(Float(0), count: pause)) }
      result.append(contentsOf: chunk)
    }
    return result
  }
}

// AppDelegate's bridging header exposes the existing ONNX Runtime pod.
// All sessions are used on the serial queue.
private final class PaddleOcr {
  private let worker = DispatchQueue(label: "cue.paddle-ocr")
  private var env: ORTEnv?
  private var sessions = [String: ORTSession]()

  private func invalid() -> NSError {
    NSError(domain: "CuePaddleOcr", code: 1)
  }

  private func session(_ model: String) throws -> ORTSession {
    if let session = sessions[model] { return session }
    guard model == "det" || model == "rec" else { throw invalid() }
    let key = FlutterDartProject.lookupKey(forAsset: "assets/ocr/\(model).onnx")
    guard let path = Bundle.main.path(forResource: key, ofType: nil) else { throw invalid() }
    if env == nil { env = try ORTEnv(loggingLevel: .warning) }
    guard let env = env else { throw invalid() }
    let options = try ORTSessionOptions()
    try options.setIntraOpNumThreads(2)
    let session = try ORTSession(env: env, modelPath: path, sessionOptions: options)
    sessions[model] = session
    return session
  }

  func handle(_ call: FlutterMethodCall, _ reply: @escaping FlutterResult) {
    guard call.method == "run" else { reply(FlutterMethodNotImplemented); return }
    guard let args = call.arguments as? [String: Any], let model = args["model"] as? String,
          let input = args["input"] as? FlutterStandardTypedData,
          let shape = args["shape"] as? [Int], shape.count == 4,
          shape.allSatisfy({ $0 > 0 }), shape.reduce(1, *) * 4 == input.data.count else {
      reply(FlutterError(code: "paddle_args", message: nil, details: nil)); return
    }
    worker.async {
      do {
        let response: [String: Any] = try autoreleasepool {
          let tensor = try ORTValue(tensorData: NSMutableData(data: input.data), elementType: .float,
                                    shape: shape.map { NSNumber(value: $0) })
          guard let output = try self.session(model).run(withInputs: ["x": tensor],
              outputNames: ["fetch_name_0"], runOptions: nil)["fetch_name_0"] else { throw self.invalid() }
          let dims = try output.tensorTypeAndShapeInfo().shape.map { $0.intValue }
          let data = try output.tensorData() as Data
          if model == "det" {
            return ["shape": dims, "values": FlutterStandardTypedData(float32: data)]
          }
          guard dims.count == 3, dims[0] == 1, dims[1] > 0, dims[2] > 0,
                data.count == dims[1] * dims[2] * 4 else { throw self.invalid() }
          let steps = dims[1], classes = dims[2]
          var tokens = [Int32](repeating: 0, count: steps)
          var scores = [Float](repeating: 0, count: steps)
          data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            let values = bytes.bindMemory(to: Float.self)
            for t in 0..<steps {
              let offset = t * classes
              var best = 0
              for c in 1..<classes where values[offset + c] > values[offset + best] { best = c }
              tokens[t] = Int32(best)
              scores[t] = values[offset + best]
            }
          }
          let tokenData = tokens.withUnsafeBufferPointer { Data(buffer: $0) }
          let scoreData = scores.withUnsafeBufferPointer { Data(buffer: $0) }
          return ["tokens": FlutterStandardTypedData(int32: tokenData),
                  "scores": FlutterStandardTypedData(float32: scoreData)]
        }
        DispatchQueue.main.async { reply(response) }
      } catch {
        DispatchQueue.main.async { reply(FlutterError(code: "paddle_error", message: error.localizedDescription, details: nil)) }
      }
    }
  }
}
