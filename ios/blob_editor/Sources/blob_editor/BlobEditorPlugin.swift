import AVFoundation
import Flutter
import UIKit

/// Reads video size, length and single frames. Same channel and methods as the Android plugin.
public class BlobEditorPlugin: NSObject, FlutterPlugin {
  private let queue = DispatchQueue(label: "dev.blob.editor.video", qos: .userInitiated)
  private var openPath: String?
  private var openAsset: AVURLAsset?

  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "blob_editor/video_poster", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(BlobEditorPlugin(), channel: channel)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    let work: (AVURLAsset) throws -> Any
    switch call.method {
    case "release":
      queue.async {
        self.openAsset = nil
        self.openPath = nil
        DispatchQueue.main.async { result(nil) }
      }
      return
    case "durationMs":
      work = Self.info
    case "posterPng":
      let maxWidth = (args["maxWidth"] as? NSNumber)?.doubleValue ?? 480
      let timeMs = (args["timeMs"] as? NSNumber)?.doubleValue ?? 0
      let accurate = (args["accurate"] as? NSNumber)?.boolValue ?? true
      work = { try Self.frame($0, maxWidth: maxWidth, timeMs: timeMs, accurate: accurate) }
    default:
      result(FlutterMethodNotImplemented)
      return
    }
    guard let path = args["path"] as? String, !path.isEmpty else {
      result(FlutterError(code: "bad_args", message: "path required", details: nil))
      return
    }
    queue.async {
      let answer: Any
      do {
        answer = try work(self.asset(path))
      } catch {
        answer = FlutterError(
          code: "video_failed", message: error.localizedDescription, details: nil)
      }
      DispatchQueue.main.async { result(answer) }
    }
  }

  private func asset(_ path: String) -> AVURLAsset {
    if let open = openAsset, path == openPath { return open }
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    openAsset = asset
    openPath = path
    return asset
  }

  /// Size as shown, after the rotation stored in the file.
  private static func info(_ asset: AVURLAsset) throws -> Any {
    guard let track = asset.tracks(withMediaType: .video).first else {
      throw NSError(
        domain: "blob_editor", code: 1,
        userInfo: [NSLocalizedDescriptionKey: "no video track"])
    }
    let shown = track.naturalSize.applying(track.preferredTransform)
    let seconds = CMTimeGetSeconds(asset.duration)
    return [
      "durationMs": seconds.isFinite ? Int((seconds * 1000).rounded()) : 0,
      "width": Int(abs(shown.width).rounded()),
      "height": Int(abs(shown.height).rounded()),
      "hasAudio": !asset.tracks(withMediaType: .audio).isEmpty,
    ]
  }

  private static func frame(
    _ asset: AVURLAsset, maxWidth: Double, timeMs: Double, accurate: Bool
  ) throws -> Any {
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    // Zero means no limit on that side.
    generator.maximumSize = CGSize(width: maxWidth, height: 0)
    let slack = accurate ? CMTime.zero : CMTime(value: 500, timescale: 1000)
    generator.requestedTimeToleranceBefore = slack
    generator.requestedTimeToleranceAfter = slack
    let time = CMTime(value: CMTimeValue(max(0, timeMs)), timescale: 1000)
    let image: CGImage
    do {
      image = try generator.copyCGImage(at: time, actualTime: nil)
    } catch {
      // Exact seeks fail past the last frame; take the closest one.
      generator.requestedTimeToleranceBefore = .positiveInfinity
      generator.requestedTimeToleranceAfter = .positiveInfinity
      image = try generator.copyCGImage(at: time, actualTime: nil)
    }
    guard let data = UIImage(cgImage: image).jpegData(compressionQuality: accurate ? 0.85 : 0.6)
    else {
      throw NSError(
        domain: "blob_editor", code: 2,
        userInfo: [NSLocalizedDescriptionKey: "could not encode frame"])
    }
    return FlutterStandardTypedData(bytes: data)
  }
}
