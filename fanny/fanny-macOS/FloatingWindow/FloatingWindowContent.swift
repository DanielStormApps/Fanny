//
//  FloatingWindowContent.swift
//  fanny-macOS
//
//  Created by Daniel Storm on 11/23/26.
//  Copyright © 2026 Daniel Storm. All rights reserved.
//

import Foundation
import SFSafeSymbols
import IOKit

/// The cards and rows the floating window draws, built from the layout and the latest snapshot so the view only lays them out.
struct FloatingWindowContent: Equatable {
    
    struct Row: Equatable {
        
        enum Style: Equatable {
            case value(String)
            /// From 0.0 at the fan's minimum to 1.0 at its maximum. `nil` when the fan does not report both.
            case bar(Double?)
        }
        
        let stat: FloatingWindowLayout.Stat
        let title: String
        let style: Style
        let spokenText: String
    }
    
    struct Card: Equatable {
        let kind: FloatingWindowLayout.CardKind
        let title: String
        let symbol: SFSymbol
        let rows: [Row]
        /// The stats the card shows when its temperature is on, so a turned off card keeps the same height.
        let reservedStats: [FloatingWindowLayout.Stat]
        /// The temperature is turned off in the Sensors pane, so it is not read and the card says so instead of showing rows.
        let isTurnedOff: Bool
        
        var spokenText: String {
            let parts: [String] = isTurnedOff ? [FloatingWindowContent.turnedOffSpokenText] : rows.map({ $0.spokenText })
            return ([title] + parts).joined(separator: ", ")
        }
        
        init(kind: FloatingWindowLayout.CardKind, title: String, symbol: SFSymbol, rows: [Row], isTurnedOff: Bool = false) {
            self.kind = kind
            self.title = title
            self.symbol = symbol
            self.rows = isTurnedOff ? [] : rows
            reservedStats = rows.map({ $0.stat })
            self.isTurnedOff = isTurnedOff
        }
    }
    
    let orientation: FloatingWindowLayout.Orientation
    let cards: [Card]
    
    var spokenText: String {
        return cards.isEmpty ? FloatingWindowContent.emptyText : cards.map({ $0.spokenText }).joined(separator: ". ")
    }
    
    static var turnedOffText: String {
        return String(localized: "Turned Off", comment: "Floating window: shown on the CPU or GPU card when that temperature is turned off in the Sensors pane.")
    }
    
    private static var turnedOffSpokenText: String {
        return String(localized: "Turned off in Fanny's Sensors settings", comment: "Spoken by VoiceOver for a floating window card whose temperature is turned off in the Sensors pane (keep Fanny).")
    }
    
    static var emptyText: String {
        return String(localized: "No Readings Selected", comment: "Floating window: shown when every card or stat is hidden in Settings.")
    }
    
    // MARK: - Init
    init(orientation: FloatingWindowLayout.Orientation, cards: [Card]) {
        self.orientation = orientation
        self.cards = cards
    }
    
    /// Fan cards appear once a read finds the fans, so a Mac without fans never shows one.
    init(snapshot: ReadingsSnapshot?, settings: FannySettings, locale: Locale = Locale.current, disks: [DiskSample] = []) {
        let fans: [FanReading] = snapshot?.fanStatus == ReadingsSnapshot.FanStatus.fans ? (snapshot?.fans ?? []) : []
        let layoutCards: [FloatingWindowLayout.Card] = settings.floatingWindowLayout.visibleCards(fanIDs: fans.map({ $0.id }))
        
        orientation = settings.floatingWindowLayout.orientation
        cards = layoutCards.flatMap({ card -> [Card] in
            if card.kind == .internalDisk || card.kind == .externalDisk {
                return disks.filter { $0.external == (card.kind == .externalDisk) }.map { disk in
                    let temperature = disk.degrees.map { TemperatureReading(celsius: Double($0)) }
                    let label = Self.title(for: FloatingWindowLayout.Stat.diskTemperature)
                    let value = ReadingFormatter.temperatureText(temperature, unit: settings.temperatureUnit, style: .compact, locale: locale)
                    let spoken = ReadingFormatter.spokenTemperatureText(temperature, unit: settings.temperatureUnit, style: .compact, locale: locale)
                    let row = Row(stat: .diskTemperature, title: label, style: .value(value), spokenText: label + ", " + spoken)
                    return Card(kind: card.kind, title: disk.name, symbol: Self.symbol(for: card.kind), rows: [row])
                }
            }
            let fan: FanReading? = fans.first(where: { FloatingWindowLayout.CardKind.fan(id: $0.id) == card.kind })
            let rows: [Row] = card.visibleStats.map({ FloatingWindowContent.row(for: $0, fan: fan, snapshot: snapshot, settings: settings, locale: locale) })
            return [Card(kind: card.kind, title: FloatingWindowContent.title(for: card.kind, settings: settings), symbol: FloatingWindowContent.symbol(for: card.kind), rows: rows, isTurnedOff: FloatingWindowContent.isTurnedOff(card.kind, settings: settings))]
        })
    }
    
    /// A temperature turned off in the Sensors pane is never read, so its card reflects that rather than showing dashes.
    static func isTurnedOff(_ kind: FloatingWindowLayout.CardKind, settings: FannySettings) -> Bool {
        let isTurnedOff: Bool
        
        switch kind {
        case .cpu:
            isTurnedOff = settings.showsCPUTemperature == false
        case .gpu:
            isTurnedOff = settings.showsGPUTemperature == false
        case .internalDisk, .externalDisk, .fan:
            isTurnedOff = false
        }
        
        return isTurnedOff
    }
    
    // MARK: - Rows
    private static func row(for stat: FloatingWindowLayout.Stat, fan: FanReading?, snapshot: ReadingsSnapshot?, settings: FannySettings, locale: Locale) -> Row {
        let title: String = FloatingWindowContent.title(for: stat)
        let style: Row.Style
        let spokenValue: String
        
        switch stat {
        case .diskTemperature, .cpuTemperature, .cpuAverage, .cpuHottest, .cpuDie, .gpuTemperature, .gpuAverage, .gpuHottest:
            let temperature: TemperatureReading? = FloatingWindowContent.temperature(for: stat, snapshot: snapshot, settings: settings)
            style = Row.Style.value(ReadingFormatter.temperatureText(temperature, unit: settings.temperatureUnit, style: .compact, locale: locale))
            spokenValue = ReadingFormatter.spokenTemperatureText(temperature, unit: settings.temperatureUnit, style: .compact, locale: locale)
        case .fanSpeed:
            style = Row.Style.value(ReadingFormatter.fanSpeedText(fan, locale: locale))
            spokenValue = ReadingFormatter.spokenFanSpeedText(fan, locale: locale)
        case .fanSpeedBar:
            let fraction: Double? = fan?.speedFraction
            style = Row.Style.bar(fraction)
            spokenValue = fraction.map({ $0.formatted(FloatingPointFormatStyle<Double>.Percent(locale: locale).precision(.fractionLength(0))) }) ?? ReadingFormatter.spokenFanSpeedText(nil, locale: locale)
        case .fanTarget, .fanMinimum, .fanMaximum:
            let rpm: Double? = FloatingWindowContent.rpm(for: stat, fan: fan)
            style = Row.Style.value(rpm.map({ ReadingFormatter.rpmText($0, locale: locale) }) ?? ReadingFormatter.missingText)
            spokenValue = rpm.map({ ReadingFormatter.spokenRPMText($0, locale: locale) }) ?? ReadingFormatter.spokenFanSpeedText(nil, locale: locale)
        }
        
        return Row(stat: stat, title: title, style: style, spokenText: "\(title), \(spokenValue)")
    }
    
    private static func temperature(for stat: FloatingWindowLayout.Stat, snapshot: ReadingsSnapshot?, settings: FannySettings) -> TemperatureReading? {
        let cpuTemperatures: [FannySettings.CPUSensorMode: TemperatureReading] = snapshot?.cpuTemperatures ?? [:]
        let gpuTemperatures: [FannySettings.GPUSensorMode: TemperatureReading] = snapshot?.gpuTemperatures ?? [:]
        let temperature: TemperatureReading?
        
        if let mode: FannySettings.CPUSensorMode = stat.cpuSensorMode(selectedMode: settings.cpuSensorMode) {
            temperature = cpuTemperatures[mode]
        }
        else if let mode: FannySettings.GPUSensorMode = stat.gpuSensorMode(selectedMode: settings.gpuSensorMode) {
            temperature = gpuTemperatures[mode]
        }
        else {
            temperature = nil
        }
        
        return temperature
    }
    
    private static func rpm(for stat: FloatingWindowLayout.Stat, fan: FanReading?) -> Double? {
        let rpm: Double?
        
        switch stat {
        case .fanTarget: rpm = fan?.targetRPM
        case .fanMinimum: rpm = fan?.minimumRPM
        case .fanMaximum: rpm = fan?.maximumRPM
        default: rpm = nil
        }
        
        return rpm
    }
    
    // MARK: - Titles
    static func title(for kind: FloatingWindowLayout.CardKind, settings: FannySettings) -> String {
        let title: String
        
        switch kind {
        case .internalDisk: title = String(localized: "Internal SSD")
        case .externalDisk: title = String(localized: "External Drives")
        case .cpu:
            title = ReadingFormatter.cpuTitle
        case .gpu:
            title = ReadingFormatter.gpuTitle
        case .fan(let id):
            title = ReadingFormatter.fanName(id: id, settings: settings)
        }
        
        return title
    }
    
    /// Every symbol a card header can show, so the cards can share one symbol width.
    static var cardSymbols: [SFSymbol] {
        let kinds: [FloatingWindowLayout.CardKind] = [FloatingWindowLayout.CardKind.fan(id: 0),
                                                      FloatingWindowLayout.CardKind.cpu,
                                                      FloatingWindowLayout.CardKind.gpu,
                                                      .internalDisk, .externalDisk,]
        return kinds.map({ symbol(for: $0) })
    }
    
    private static func symbol(for kind: FloatingWindowLayout.CardKind) -> SFSymbol {
        let symbol: SFSymbol
        
        switch kind {
        case .internalDisk: symbol = .internaldrive
        case .externalDisk: symbol = .externaldrive
        case .cpu:
            symbol = .cpu
        case .gpu:
            symbol = .thermometerMedium
        case .fan:
            symbol = .fan
        }
        
        return symbol
    }
    
    static func title(for stat: FloatingWindowLayout.Stat) -> String {
        let title: String
        
        switch stat {
        case .diskTemperature, .cpuTemperature, .gpuTemperature:
            title = String(localized: "Temperature", comment: "Floating window and its Settings: a card's temperature, using the sensor chosen in the Sensors pane.")
        case .cpuDie:
            title = String(localized: "Die", comment: "Settings pop-up item: the CPU die temperature sensor.")
        case .cpuAverage, .gpuAverage:
            title = String(localized: "Average", comment: "Settings pop-up item: the average of the temperature sensors.")
        case .cpuHottest, .gpuHottest:
            title = String(localized: "Hottest", comment: "Settings pop-up item: the hottest temperature sensor.")
        case .fanSpeed:
            title = String(localized: "Speed", comment: "Floating window and its Settings: a fan's current speed.")
        case .fanSpeedBar:
            title = String(localized: "Speed Bar", comment: "Floating window Settings: a bar showing a fan's speed between its minimum and maximum.")
        case .fanTarget:
            title = String(localized: "Target", comment: "Floating window and its Settings: the speed macOS is driving a fan toward.")
        case .fanMinimum:
            title = String(localized: "Minimum", comment: "Floating window and its Settings: a fan's minimum speed.")
        case .fanMaximum:
            title = String(localized: "Maximum", comment: "Floating window and its Settings: a fan's maximum speed.")
        }
        
        return title
    }
}

// MARK: - Drive temperatures

enum DriveTemperature {
    private struct Report: Decodable {
        struct Sensor: Decodable { let current: Int }
        let temperature: Sensor
    }

    static func parse(_ data: Data) -> Int? {
        guard let value = try? JSONDecoder().decode(Report.self, from: data).temperature.current,
              (-40...150).contains(value) else { return nil }
        return value
    }

    // Resolve the same physical storage driver used by the throughput sampler.
    static func device(_ id: UInt64) -> String? {
        let driver = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(id))
        guard driver != 0 else { return nil }
        defer { IOObjectRelease(driver) }
        var media: io_registry_entry_t = 0
        guard IORegistryEntryGetChildEntry(driver, kIOServicePlane, &media) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(media) }
        guard let name = IORegistryEntryCreateCFProperty(media, "BSD Name" as CFString,
            kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
            name.range(of: "^disk[0-9]+$", options: .regularExpression) != nil else { return nil }
        return "/dev/" + name
    }

    static func read(_ ids: Set<UInt64>) -> [UInt64: Int] {
        guard let tool = ["/opt/homebrew/bin/smartctl", "/usr/local/bin/smartctl", "/opt/local/bin/smartctl"]
            .first(where: FileManager.default.isExecutableFile(atPath:)) else { return [:] }
        var result: [UInt64: Int] = [:]
        for id in ids {
            guard let path = device(id) else { continue }
            let process = Process()
            let pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = ["-n", "standby", "-j", "-A", path]
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { continue }
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
                if process.isRunning { process.terminate() }
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            if device(id) == path { result[id] = parse(data) }
        }
        return result
    }
}

struct DiskSample {
    let name: String
    let external: Bool
    let degrees: Int?

    static func scan(local: Bool, external: Bool) -> [DiskSample] {
        var drives: [(String, Bool, UInt64)] = []
        if local, let id = driverID() { drives.append((String(localized: "Internal SSD"), false, id)) }
        if external {
            let keys: Set<URLResourceKey> = [.volumeIsLocalKey, .volumeIsInternalKey, .volumeNameKey]
            let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: .skipHiddenVolumes) ?? []
            for url in urls.sorted(by: { $0.path < $1.path }) where url.path.hasPrefix("/Volumes/") {
                guard let info = try? url.resourceValues(forKeys: keys),
                      info.volumeIsLocal == true, info.volumeIsInternal == false,
                      let id = driverID(path: url.path), !drives.contains(where: { $0.2 == id }) else { continue }
                drives.append((info.volumeName ?? url.lastPathComponent, true, id))
            }
        }
        let readings = DriveTemperature.read(Set(drives.map { $0.2 }))
        return drives.map { DiskSample(name: $0.0, external: $0.1, degrees: readings[$0.2]) }
    }

    private static func driverID(path: String = "/System/Volumes/Data") -> UInt64? {
        var fs = statfs()
        guard statfs(path, &fs) == 0 else { return nil }
        let device = withUnsafeBytes(of: fs.f_mntfromname) {
            String(cString: $0.bindMemory(to: CChar.self).baseAddress!)
        }
        guard device.hasPrefix("/dev/"),
              let match = IOBSDNameMatching(kIOMainPortDefault, 0, String(device.dropFirst(5))) else { return nil }
        var entry = IOServiceGetMatchingService(kIOMainPortDefault, match)
        while entry != 0 {
            let current = entry
            defer { IOObjectRelease(current) }
            if IOObjectConformsTo(current, "IOBlockStorageDriver") != 0 {
                var id: UInt64 = 0
                return IORegistryEntryGetRegistryEntryID(current, &id) == KERN_SUCCESS ? id : nil
            }
            guard IORegistryEntryGetParentEntry(current, kIOServicePlane, &entry) == KERN_SUCCESS else { break }
        }
        return nil
    }
}
