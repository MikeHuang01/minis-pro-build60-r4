//
//  DeviceStatusView.swift
//  Minis - home screen (session list, navigation, settings entry)
//
//  [T-device-status] Read-only device dashboard: CPU, memory, thermal state,
//  battery, storage, uptime and OS version, refreshed every 2 s while visible.
//
//  Threading: the Mach / sysctl / file-system reads run on a private serial
//  queue (DeviceStatusSampler, touched only from that queue); the results are
//  published on the main thread by DeviceStatusModel. UIDevice and
//  ProcessInfo power/thermal values are read on the main thread.
//
//  iOS 14 baseline: Timer (not `.task` / TimelineView), Section(header:footer:),
//  ByteCountFormatter / NumberFormatter (not `formatted()`).
//
//  Map of the ContentView files: ContentView/ContentView.swift.
//

import Darwin
import SwiftUI
import UIKit

// MARK: - Snapshot

/// Values gathered off the main thread in one pass.
struct DeviceStatusSnapshot {
    /// Overall CPU usage across all cores, 0...1. nil until two samples exist.
    var cpuUsage: Double?
    var coreCount: Int
    var memoryUsed: UInt64?
    var memoryFree: UInt64?
    var memoryTotal: UInt64
    /// This app's phys_footprint (what jetsam measures).
    var appFootprint: UInt64?
    var storageTotal: Int64?
    var storageAvailable: Int64?
    var uptime: TimeInterval
}

// MARK: - Sampler (background queue only)

/// Owns the previous CPU tick sample. Not thread-safe: every call must come
/// from DeviceStatusModel's serial queue.
private final class DeviceStatusSampler {
    private let host: host_t = mach_host_self()
    /// Flattened per-core ticks: [user, system, idle, nice] per core.
    private var previousTicks: [UInt32]?

    deinit {
        mach_port_deallocate(mach_task_self_, host)
    }

    func reset() {
        previousTicks = nil
    }

    func sample() -> DeviceStatusSnapshot {
        // Two host_processor_info samples are needed for a usage figure. On
        // the first pass after (re)appearing, prime and take the second one a
        // quarter second later so the row does not sit empty for 2 s.
        if previousTicks == nil {
            previousTicks = readCPUTicks()
            usleep(250_000)
        }
        let cpu = cpuUsage()
        let memory = readMemory()
        let storage = readStorage()
        return DeviceStatusSnapshot(
            cpuUsage: cpu,
            coreCount: ProcessInfo.processInfo.activeProcessorCount,
            memoryUsed: memory?.used,
            memoryFree: memory?.free,
            memoryTotal: ProcessInfo.processInfo.physicalMemory,
            appFootprint: readAppFootprint(),
            storageTotal: storage.total,
            storageAvailable: storage.available,
            uptime: readUptime()
        )
    }

    // MARK: CPU

    /// Usage since the previous sample, then stores the current one.
    private func cpuUsage() -> Double? {
        guard let current = readCPUTicks() else { return nil }
        defer { previousTicks = current }
        guard let previous = previousTicks, previous.count == current.count else { return nil }

        var busy: UInt64 = 0
        var total: UInt64 = 0
        var index = 0
        while index + 3 < current.count {
            // Ticks are 32-bit counters that may wrap: subtract with wrapping.
            let user = UInt64(current[index] &- previous[index])
            let system = UInt64(current[index + 1] &- previous[index + 1])
            let idle = UInt64(current[index + 2] &- previous[index + 2])
            let nice = UInt64(current[index + 3] &- previous[index + 3])
            busy += user + system + nice
            total += user + system + nice + idle
            index += 4
        }
        guard total > 0 else { return nil }
        return min(max(Double(busy) / Double(total), 0), 1)
    }

    private func readCPUTicks() -> [UInt32]? {
        var cpuCount: natural_t = 0
        var infoArray: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let kr = host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &cpuCount, &infoArray, &infoCount)
        guard kr == KERN_SUCCESS, let info = infoArray else { return nil }
        // The kernel allocated this buffer in our address space; give it back.
        defer {
            vm_deallocate(mach_task_self_,
                          vm_address_t(UInt(bitPattern: info)),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }

        let stride = Int(CPU_STATE_MAX)
        let cores = Int(cpuCount)
        guard cores > 0, Int(infoCount) >= cores * stride else { return nil }
        var ticks: [UInt32] = []
        ticks.reserveCapacity(cores * 4)
        for core in 0..<cores {
            let base = core * stride
            ticks.append(UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]))
            ticks.append(UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]))
            ticks.append(UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]))
            ticks.append(UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]))
        }
        return ticks
    }

    // MARK: Memory

    /// Used = active + wired + compressed pages; free = physical total - used
    /// (inactive / speculative / purgeable pages are reclaimable, so they count
    /// as free here, matching what most system monitors show).
    private func readMemory() -> (used: UInt64, free: UInt64)? {
        var pageSize: vm_size_t = 0
        guard host_page_size(host, &pageSize) == KERN_SUCCESS, pageSize > 0 else { return nil }

        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(host, HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }

        let page = UInt64(pageSize)
        let usedPages = UInt64(stats.active_count) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        let total = ProcessInfo.processInfo.physicalMemory
        let used = min(usedPages * page, total)
        return (used, total - used)
    }

    private func readAppFootprint() -> UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        return UInt64(info.phys_footprint)
    }

    // MARK: Storage

    private func readStorage() -> (total: Int64?, available: Int64?) {
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        guard let values = try? home.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
        ]) else { return (nil, nil) }
        return (values.volumeTotalCapacity.map { Int64($0) },
                values.volumeAvailableCapacityForImportantUsage)
    }

    // MARK: Uptime

    /// Wall-clock time since boot (includes sleep) from kern.boottime; falls
    /// back to ProcessInfo.systemUptime (excludes sleep) if sysctl fails.
    private func readUptime() -> TimeInterval {
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        var boot = timeval()
        var size = MemoryLayout<timeval>.stride
        let mibCount = UInt32(mib.count)
        if sysctl(&mib, mibCount, &boot, &size, nil, 0) == 0, boot.tv_sec > 0 {
            let bootTime = TimeInterval(boot.tv_sec) + TimeInterval(boot.tv_usec) / 1_000_000
            let uptime = Date().timeIntervalSince1970 - bootTime
            if uptime > 0 { return uptime }
        }
        return ProcessInfo.processInfo.systemUptime
    }
}

// MARK: - Model

/// Drives the 2 s refresh. Main-actor isolated: every published change happens
/// on the main thread; only the sampler runs on the background queue.
@MainActor
final class DeviceStatusModel: ObservableObject {
    @Published private(set) var snapshot: DeviceStatusSnapshot?
    @Published private(set) var thermalState: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState
    @Published private(set) var isLowPowerMode: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled
    /// 0...1, or a negative value when unknown (monitoring off / simulator).
    @Published private(set) var batteryLevel: Float = -1
    @Published private(set) var batteryState: UIDevice.BatteryState = .unknown
    let osVersion: String = UIDevice.current.systemName + " " + UIDevice.current.systemVersion

    private let queue = DispatchQueue(label: "com.openminis.device-status", qos: .utility)
    private let sampler = DeviceStatusSampler()
    private var timer: Timer?
    /// Battery monitoring as found on appear, restored on disappear.
    private var savedBatteryMonitoring: Bool?
    /// Skips a tick while the previous background sample is still running.
    private var isSampling = false

    private let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .memory
        f.allowedUnits = [.useMB, .useGB]
        return f
    }()
    private let storageFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowedUnits = [.useMB, .useGB, .useTB]
        return f
    }()
    private let percentFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .percent
        f.maximumFractionDigits = 0
        return f
    }()
    private let durationFormatter: DateComponentsFormatter = {
        let f = DateComponentsFormatter()
        f.allowedUnits = [.day, .hour, .minute]
        f.unitsStyle = .abbreviated
        f.zeroFormattingBehavior = .dropLeading
        return f
    }()

    func start() {
        guard timer == nil else { return }
        let device = UIDevice.current
        if savedBatteryMonitoring == nil {
            savedBatteryMonitoring = device.isBatteryMonitoringEnabled
        }
        device.isBatteryMonitoringEnabled = true

        let sampler = self.sampler
        queue.async { sampler.reset() }

        refresh()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] timer in
            // Safety net if the view went away without onDisappear.
            guard self != nil else { timer.invalidate(); return }
            Task { @MainActor in self?.refresh() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let saved = savedBatteryMonitoring {
            UIDevice.current.isBatteryMonitoringEnabled = saved
            savedBatteryMonitoring = nil
        }
    }

    private func refresh() {
        let device = UIDevice.current
        thermalState = ProcessInfo.processInfo.thermalState
        isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        batteryLevel = device.batteryLevel
        batteryState = device.batteryState

        guard !isSampling else { return }
        isSampling = true
        let sampler = self.sampler
        queue.async { [weak self] in
            let snapshot = sampler.sample()
            Task { @MainActor in
                guard let self = self else { return }
                self.isSampling = false
                self.snapshot = snapshot
            }
        }
    }

    // MARK: Formatting

    func memoryString(_ bytes: UInt64?) -> String {
        guard let bytes = bytes else { return "—" }
        return byteFormatter.string(fromByteCount: Int64(clamping: bytes))
    }

    func storageString(_ bytes: Int64?) -> String {
        guard let bytes = bytes else { return "—" }
        return storageFormatter.string(fromByteCount: bytes)
    }

    func percentString(_ fraction: Double?) -> String {
        guard let fraction = fraction else { return "—" }
        return percentFormatter.string(from: NSNumber(value: fraction)) ?? "—"
    }

    func durationString(_ seconds: TimeInterval) -> String {
        durationFormatter.string(from: seconds) ?? "—"
    }
}

// MARK: - View

struct DeviceStatusView: View {
    @StateObject private var model = DeviceStatusModel()

    init() {}

    var body: some View {
        List {
            cpuSection
            memorySection
            powerSection
            batterySection
            storageSection
            systemSection
        }
        .compatInsetGroupedList()
        .navigationTitle(LKey("Device Status"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }

    // MARK: Sections

    private var cpuSection: some View {
        let snapshot = model.snapshot
        return Section(header: Text(AppLocalized("CPU"))) {
            row(AppLocalized("Usage"), symbol: "cpu",
                value: snapshot?.cpuUsage == nil ? AppLocalized("Measuring…") : model.percentString(snapshot?.cpuUsage))
            if let usage = snapshot?.cpuUsage {
                meter(usage)
            }
            row(AppLocalized("Cores"), symbol: "square.grid.2x2",
                value: String(snapshot?.coreCount ?? ProcessInfo.processInfo.activeProcessorCount))
        }
    }

    private var memorySection: some View {
        let snapshot = model.snapshot
        let total = snapshot?.memoryTotal ?? ProcessInfo.processInfo.physicalMemory
        return Section(header: Text(AppLocalized("Memory Usage")),
                       footer: Text(AppLocalized("Used counts active, wired and compressed memory. App Footprint is the memory iOS charges to Minis."))) {
            row(AppLocalized("Used"), symbol: "memorychip", value: model.memoryString(snapshot?.memoryUsed))
            if let used = snapshot?.memoryUsed, total > 0 {
                meter(Double(used) / Double(total))
            }
            row(AppLocalized("Free"), symbol: "circle.dashed", value: model.memoryString(snapshot?.memoryFree))
            row(AppLocalized("Total"), symbol: "sum", value: model.memoryString(total))
            row(AppLocalized("App Footprint"), symbol: "app", value: model.memoryString(snapshot?.appFootprint))
        }
    }

    private var powerSection: some View {
        Section(header: Text(AppLocalized("Thermal & Power"))) {
            row(AppLocalized("Thermal State"), symbol: "thermometer",
                value: thermalText(model.thermalState), valueColor: thermalColor(model.thermalState))
            row(AppLocalized("Low Power Mode"), symbol: "leaf",
                value: model.isLowPowerMode ? AppLocalized("On") : AppLocalized("Off"),
                valueColor: model.isLowPowerMode ? .orange : .secondary)
        }
    }

    private var batterySection: some View {
        Section(header: Text(AppLocalized("Battery"))) {
            row(AppLocalized("Battery Level"), symbol: batterySymbol,
                value: model.batteryLevel < 0 ? AppLocalized("Unknown") : model.percentString(Double(model.batteryLevel)))
            row(AppLocalized("Charge State"), symbol: "bolt",
                value: batteryStateText(model.batteryState),
                valueColor: model.batteryState == .charging || model.batteryState == .full ? .green : .secondary)
        }
    }

    private var storageSection: some View {
        let snapshot = model.snapshot
        return Section(header: Text(AppLocalized("Storage"))) {
            row(AppLocalized("Available"), symbol: "internaldrive", value: model.storageString(snapshot?.storageAvailable))
            if let available = snapshot?.storageAvailable, let total = snapshot?.storageTotal, total > 0 {
                meter(1 - Double(available) / Double(total))
            }
            row(AppLocalized("Total"), symbol: "sum", value: model.storageString(snapshot?.storageTotal))
        }
    }

    private var systemSection: some View {
        Section(header: Text(AppLocalized("System Info"))) {
            row(AppLocalized("Uptime"), symbol: "clock",
                value: model.snapshot.map { model.durationString($0.uptime) } ?? "—")
            row(AppLocalized("OS Version"), symbol: "iphone", value: model.osVersion)
        }
    }

    // MARK: Rows

    private func row(_ title: String, symbol: String, value: String, valueColor: Color = .secondary) -> some View {
        HStack(spacing: 10) {
            Image(systemName: CompatSymbol.resolve(symbol))
                .font(.system(size: 14))
                .foregroundColor(.secondary)
                .frame(width: 22)
            Text(title)
            Spacer(minLength: 8)
            Text(value)
                .foregroundColor(valueColor)
                .multilineTextAlignment(.trailing)
        }
    }

    private func meter(_ fraction: Double) -> some View {
        let clamped = min(max(fraction, 0), 1)
        return ProgressView(value: clamped)
            .accentColor(clamped > 0.9 ? .red : (clamped > 0.75 ? .orange : .blue))
            .padding(.leading, 32)
    }

    // MARK: Labels

    private func thermalText(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return AppLocalized("Nominal")
        case .fair: return AppLocalized("Fair")
        case .serious: return AppLocalized("Serious")
        case .critical: return AppLocalized("Critical")
        @unknown default: return AppLocalized("Unknown")
        }
    }

    private func thermalColor(_ state: ProcessInfo.ThermalState) -> Color {
        switch state {
        case .nominal: return .green
        case .fair: return .yellow
        case .serious: return .orange
        case .critical: return .red
        @unknown default: return .secondary
        }
    }

    private func batteryStateText(_ state: UIDevice.BatteryState) -> String {
        switch state {
        case .charging: return AppLocalized("Charging")
        case .full: return AppLocalized("Full")
        case .unplugged: return AppLocalized("Not Charging")
        case .unknown: return AppLocalized("Unknown")
        @unknown default: return AppLocalized("Unknown")
        }
    }

    private var batterySymbol: String {
        if model.batteryState == .charging || model.batteryState == .full { return "battery.100.bolt" }
        let level = model.batteryLevel
        if level < 0 { return "battery.100" }
        if level < 0.2 { return "battery.0" }
        if level < 0.5 { return "battery.25" }
        return "battery.100"
    }
}
