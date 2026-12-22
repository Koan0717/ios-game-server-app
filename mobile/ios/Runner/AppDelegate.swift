import Darwin
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let channelName = "dev.koan0717.gameforge/android_server"
  private var isServerActive = false
  private var bgTaskId: UIBackgroundTaskIdentifier = .invalid
  private var bgObserver: NSObjectProtocol?
  private var fgObserver: NSObjectProtocol?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UIDevice.current.isBatteryMonitoringEnabled = true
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
}
