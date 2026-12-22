import Darwin
import Flutter
import UIKit
import UniformTypeIdentifiers

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, UIDocumentPickerDelegate {
  private let channelName = "dev.koan0717.gameforge/android_server"
  private let filesChannelName = "dev.koan0717.gameforge/files"
  private var isServerActive = false
  private var bgTaskId: UIBackgroundTaskIdentifier = .invalid
  private var bgObserver: NSObjectProtocol?
  private var fgObserver: NSObjectProtocol?
  private var pendingFilePickerResult: FlutterResult?
  private let sharedCategories = [
    "mods", "resourcepacks", "datapacks", "behavior_packs", "resource_packs", "worlds"
  ]

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UIDevice.current.isBatteryMonitoringEnabled = true
    ensureSharedDirectories()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "GameForgeDeviceServer") {
      let channel = FlutterMethodChannel(
        name: channelName,
        binaryMessenger: registrar.messenger()
      )
      channel.setMethodCallHandler { [weak self] call, result in
        self?.handleMethodCall(call, result: result)
      }
      let filesChannel = FlutterMethodChannel(
        name: filesChannelName,
        binaryMessenger: registrar.messenger()
      )
      filesChannel.setMethodCallHandler { [weak self] call, result in
        self?.handleFilesMethodCall(call, result: result)
      }
    }
    registerLifecycleObservers()
  }

  private func registerLifecycleObservers() {
    if bgObserver == nil {
      bgObserver = NotificationCenter.default.addObserver(
        forName: UIApplication.didEnterBackgroundNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        guard let self = self, self.isServerActive else { return }
        self.beginServerBackgroundTask()
      }
    }
    if fgObserver == nil {
      fgObserver = NotificationCenter.default.addObserver(
        forName: UIApplication.willEnterForegroundNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        self?.endServerBackgroundTask()
      }
    }
  }

  private func beginServerBackgroundTask() {
    endServerBackgroundTask()
    bgTaskId = UIApplication.shared.beginBackgroundTask(withName: "GameForgeServer") { [weak self] in
      self?.endServerBackgroundTask()
    }
  }

  private func endServerBackgroundTask() {
    if bgTaskId != .invalid {
      UIApplication.shared.endBackgroundTask(bgTaskId)
      bgTaskId = .invalid
    }
  }

  private func handleMethodCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "getDeviceInfo":
      result(readDeviceInfo())
    case "startForegroundService":
      isServerActive = true
      DispatchQueue.main.async {
        UIApplication.shared.isIdleTimerDisabled = true
      }
      result(true)
    case "updateNotification":
      result(true)
    case "stopForegroundService":
      isServerActive = false
      endServerBackgroundTask()
      DispatchQueue.main.async {
        UIApplication.shared.isIdleTimerDisabled = false
      }
      result(true)
    case "setKeepAwake":
      let args = call.arguments as? [String: Any]
      let enabled = args?["enabled"] as? Bool ?? false
      DispatchQueue.main.async {
        UIApplication.shared.isIdleTimerDisabled = enabled
      }
      result(true)
    case "openBatteryOptimizationSettings":
      result(false)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func readDeviceInfo() -> [String: Any] {
    let info = ProcessInfo.processInfo
    let totalMemMb = Int(info.physicalMemory / (1024 * 1024))
    let availMemMb = readAvailableMemoryMb(fallbackTotalMb: totalMemMb)
    let cpuCores = info.processorCount
    let cpuPct = readAppCpuPercent()
    let thermal = readThermalState(info.thermalState)

    UIDevice.current.isBatteryMonitoringEnabled = true
    let rawBattery = UIDevice.current.batteryLevel
    let batteryLevel = rawBattery >= 0 ? Int((rawBattery * 100.0).rounded()) : -1
    let batteryState = UIDevice.current.batteryState
    let isCharging = batteryState == .charging || batteryState == .full

    let (storageTotalGb, storageFreeGb) = readStorageGb()
    let model = "\(UIDevice.current.model) (iOS \(UIDevice.current.systemVersion))"

    return [
      "isAndroid": false,
      "isIos": true,
      "sdkInt": 0,
      "abi": "arm64",
      "model": model,
      "totalMemoryMb": totalMemMb,
      "availMemoryMb": availMemMb,
      "cpuCores": cpuCores,
      "cpuPercent": cpuPct,
      "cpuFreqMhz": 0,
      "cpuTempC": NSNull(),
      "batteryTempC": NSNull(),
      "batteryLevel": batteryLevel,
      "isCharging": isCharging,
      "thermalState": thermal,
      "storageTotalGb": storageTotalGb,
      "storageFreeGb": storageFreeGb,
      "isIgnoringBatteryOptimizations": true,
      "foregroundRunning": isServerActive,
      "keepAwakeEnabled": UIApplication.shared.isIdleTimerDisabled,
    ]
  }

  private func readThermalState(_ state: ProcessInfo.ThermalState) -> String {
    switch state {
    case .nominal: return "nominal"
    case .fair: return "fair"
    case .serious: return "serious"
    case .critical: return "critical"
    @unknown default: return "nominal"
    }
  }

  private func readAvailableMemoryMb(fallbackTotalMb: Int) -> Int {
    var pageSize: vm_size_t = 0
    host_page_size(mach_host_self(), &pageSize)
    var vmStats = vm_statistics64()
    var count = mach_msg_type_number_t(
      MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride
    )
    let kerr = withUnsafeMutablePointer(to: &vmStats) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
      }
    }
    if kerr == KERN_SUCCESS && pageSize > 0 {
      let freeBytes = (UInt64(vmStats.free_count) + UInt64(vmStats.inactive_count)) * UInt64(pageSize)
      return min(Int(freeBytes / (1024 * 1024)), fallbackTotalMb)
    }
    return fallbackTotalMb / 2
  }

  private func readAppCpuPercent() -> Double {
    var threadList: thread_act_array_t?
    var threadCount: mach_msg_type_number_t = 0
    let result = task_threads(mach_task_self_, &threadList, &threadCount)
    guard result == KERN_SUCCESS, let list = threadList else {
      return 0.0
    }
    defer {
      for i in 0..<Int(threadCount) {
        mach_port_deallocate(mach_task_self_, list[i])
      }
      let size = vm_size_t(Int(threadCount) * MemoryLayout<thread_t>.stride)
      vm_deallocate(mach_task_self_, vm_address_t(bitPattern: list), size)
    }

    var totalCpu: Double = 0.0
    let basicInfoCount = mach_msg_type_number_t(
      MemoryLayout<thread_basic_info_data_t>.stride / MemoryLayout<integer_t>.stride
    )
    for i in 0..<Int(threadCount) {
      var basicInfo = thread_basic_info()
      var infoCount = basicInfoCount
      let infoResult = withUnsafeMutablePointer(to: &basicInfo) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(infoCount)) {
          thread_info(list[i], thread_flavor_t(THREAD_BASIC_INFO), $0, &infoCount)
        }
      }
      if infoResult == KERN_SUCCESS && (basicInfo.flags & TH_FLAGS_IDLE) == 0 {
        totalCpu += (Double(basicInfo.cpu_usage) / Double(TH_USAGE_SCALE)) * 100.0
      }
    }
    return min(max((totalCpu * 10.0).rounded() / 10.0, 0.0), 100.0)
  }

  private func readStorageGb() -> (Double, Double) {
    let url = URL(fileURLWithPath: NSHomeDirectory())
    do {
      let values = try url.resourceValues(forKeys: [
        .volumeTotalCapacityKey,
        .volumeAvailableCapacityForImportantUsageKey,
      ])
      let gb = 1024.0 * 1024.0 * 1024.0
      let total = values.volumeTotalCapacity.map { (Double($0) / gb * 10.0).rounded() / 10.0 } ?? 0.0
      let free = values.volumeAvailableCapacityForImportantUsage.map { (Double($0) / gb * 10.0).rounded() / 10.0 } ?? 0.0
      return (total, free)
    } catch {
      return (0.0, 0.0)
    }
  }

  private func documentsRootURL() -> URL {
    FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
  }

  private func ensureSharedDirectories() {
    let fm = FileManager.default
    let root = documentsRootURL()
    for cat in sharedCategories {
      let dir = root.appendingPathComponent(cat, isDirectory: true)
      if !fm.fileExists(atPath: dir.path) {
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
      }
    }
  }

  private func handleFilesMethodCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]
    switch call.method {
    case "getSharedDirectory":
      ensureSharedDirectories()
      let category = (args?["category"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      let dir = category.isEmpty
        ? documentsRootURL()
        : documentsRootURL().appendingPathComponent(category, isDirectory: true)
      try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      result(dir.path)
    case "pickFile":
      DispatchQueue.main.async { [weak self] in
        guard let self = self else { return }
        if self.pendingFilePickerResult != nil {
          result(FlutterError(code: "PICKER_BUSY", message: "ファイル選択画面は既に開いています", details: nil))
          return
        }
        guard let presenter = self.topViewController() else {
          result(FlutterError(code: "NO_VIEW", message: "ファイル選択画面を開けませんでした", details: nil))
          return
        }
        self.pendingFilePickerResult = result
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        presenter.present(picker, animated: true)
      }
    case "listSharedFiles":
      ensureSharedDirectories()
      let category = (args?["category"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      result(listSharedFiles(category: category))
    case "readSharedFile":
      let path = (args?["path"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      if let payload = readSharedFile(path: path) {
        result(payload)
      } else {
        result(FlutterError(code: "READ_ERROR", message: "ファイルを読み込めませんでした（上限50MB）", details: nil))
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func topViewController() -> UIViewController? {
    var vc = window?.rootViewController
    while let presented = vc?.presentedViewController {
      vc = presented
    }
    return vc
  }

  private func listSharedFiles(category: String) -> [[String: Any]] {
    let fm = FileManager.default
    let root = documentsRootURL()
    var targets: [URL] = []
    if !category.isEmpty {
      targets.append(root.appendingPathComponent(category, isDirectory: true))
    }
    targets.append(root)

    var out: [[String: Any]] = []
    var seen = Set<String>()
    for dir in targets {
      guard let urls = try? fm.contentsOfDirectory(
        at: dir,
        includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
        options: [.skipsHiddenFiles]
      ) else { continue }
      for url in urls {
        if seen.contains(url.path) { continue }
        let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
        guard vals?.isRegularFile == true else { continue }
        seen.insert(url.path)
        let size = vals?.fileSize ?? 0
        let modMs = Int64((vals?.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000)
        out.append([
          "name": url.lastPathComponent,
          "path": url.path,
          "size": size,
          "modifiedMs": modMs,
        ])
      }
    }
    return out
  }

  private func readSharedFile(path: String) -> [String: Any]? {
    let rootPath = documentsRootURL().standardizedFileURL.path
    let targetURL = URL(fileURLWithPath: path).standardizedFileURL
    guard targetURL.path.hasPrefix(rootPath) else { return nil }
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: targetURL.path),
          let size = attrs[.size] as? NSNumber,
          size.int64Value <= 50 * 1024 * 1024,
          let data = try? Data(contentsOf: targetURL) else {
      return nil
    }
    return [
      "name": targetURL.lastPathComponent,
      "size": data.count,
      "bytes": FlutterStandardTypedData(bytes: data),
    ]
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let callback = pendingFilePickerResult else { return }
    pendingFilePickerResult = nil
    guard let url = urls.first else {
      callback(nil)
      return
    }
    let needsStop = url.startAccessingSecurityScopedResource()
    defer {
      if needsStop { url.stopAccessingSecurityScopedResource() }
    }
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
          let size = attrs[.size] as? NSNumber,
          size.int64Value <= 50 * 1024 * 1024,
          let data = try? Data(contentsOf: url) else {
      callback(FlutterError(code: "FILE_TOO_LARGE", message: "ファイル読み込みに失敗しました（上限50MB）", details: nil))
      return
    }
    callback([
      "name": url.lastPathComponent,
      "size": data.count,
      "bytes": FlutterStandardTypedData(bytes: data),
    ])
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    pendingFilePickerResult?(nil)
    pendingFilePickerResult = nil
  }
}
