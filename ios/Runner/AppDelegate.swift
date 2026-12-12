import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, UIDocumentPickerDelegate {
  private let work = DispatchQueue(label: "godspeed.model-files", qos: .userInitiated)
  private var filesChannel: FlutterMethodChannel?
  private var incoming: [[String: Any]] = []
  private var export: (directory: URL, result: FlutterResult)?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    if let controller = window?.rootViewController as? FlutterViewController {
      let converter = FlutterMethodChannel(
        name: "godspeed/blender_worker", binaryMessenger: controller.binaryMessenger)
      converter.setMethodCallHandler { [weak self] call, result in
        guard let self else { return }
        guard call.method == "convert",
              let arguments = call.arguments as? [String: String],
              let input = arguments["input"], let output = arguments["output"] else {
          result(FlutterMethodNotImplemented)
          return
        }
        self.work.async {
          let error = GodspeedConverter.convert(input: input, output: output)
          DispatchQueue.main.async {
            if let error {
              result(FlutterError(code: "MODEL_IMPORT_FAILED", message: error, details: nil))
            } else {
              result(output)
            }
          }
        }
      }
      let files = FlutterMethodChannel(
        name: "godspeed/model_files", binaryMessenger: controller.binaryMessenger)
      files.setMethodCallHandler { [weak self] call, result in
        self?.handleFiles(call, result: result)
      }
      filesChannel = files
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func application(
    _ app: UIApplication, open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    guard url.isFileURL else { return super.application(app, open: url, options: options) }
    work.async {
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      let message: [String: Any]
      do {
        let staged = try self.stage(url, name: url.lastPathComponent)
        message = ["directory": staged.deletingLastPathComponent().path,
                   "files": [["name": staged.lastPathComponent, "path": staged.path]]]
      } catch {
        message = ["error": error.localizedDescription]
      }
      DispatchQueue.main.async {
        self.incoming.append(message)
        self.filesChannel?.invokeMethod("incomingAvailable", arguments: nil)
      }
    }
    return true
  }

  private func handleFiles(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    if call.method == "takeIncoming" {
      result(incoming)
      incoming.removeAll()
      return
    }
    guard call.method == "share" || call.method == "export",
          let args = call.arguments as? [String: String],
          let path = args["path"], let name = args["name"] else {
      result(FlutterMethodNotImplemented)
      return
    }
    work.async {
      do {
        let url = try self.stage(URL(fileURLWithPath: path), name: name)
        DispatchQueue.main.async { self.presentFile(url, exporting: call.method == "export", result: result) }
      } catch {
        DispatchQueue.main.async {
          result(FlutterError(code: "STAGING_FAILED", message: error.localizedDescription, details: nil))
        }
      }
    }
  }

  private func stage(_ source: URL, name: String) throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    let destination = directory.appendingPathComponent(URL(fileURLWithPath: name).lastPathComponent)
    do {
      try FileManager.default.copyItem(at: source, to: destination)
      return destination
    } catch {
      try? FileManager.default.removeItem(at: directory)
      throw error
    }
  }

  private func presentFile(_ url: URL, exporting: Bool, result: @escaping FlutterResult) {
    guard let root = window?.rootViewController, root.presentedViewController == nil else {
      try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
      result(FlutterError(code: "FILE_PICKER_BUSY", message: "Close the open dialog and try again.", details: nil))
      return
    }
    if exporting {
      let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
      picker.delegate = self
      export = (url.deletingLastPathComponent(), result)
      root.present(picker, animated: true)
    } else {
      let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
      sheet.popoverPresentationController?.sourceView = root.view
      sheet.popoverPresentationController?.sourceRect = CGRect(
        x: root.view.bounds.midX, y: root.view.bounds.midY, width: 1, height: 1)
      sheet.completionWithItemsHandler = { _, completed, _, error in
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        if let error {
          result(FlutterError(code: "SHARE_FAILED", message: error.localizedDescription, details: nil))
        } else {
          result(completed)
        }
      }
      root.present(sheet, animated: true)
    }
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    finishExport(!urls.isEmpty)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finishExport(false)
  }

  private func finishExport(_ saved: Bool) {
    guard let current = export else { return }
    export = nil
    try? FileManager.default.removeItem(at: current.directory)
    current.result(saved)
  }
}
