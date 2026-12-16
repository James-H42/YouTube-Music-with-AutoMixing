import AppKit
import Observation
import SwiftUI

/// Backs the library up on its own, daily or weekly, into a folder the listener chose, keeping
/// the newest few (Settings › Storage). It uses the same backup as File › Back Up Library…, so
/// sign-ins, tokens and downloaded songs are never included. Only backups it made itself
/// (named "Metrolist+ Auto Backup …") are ever removed.
@MainActor
@Observable
final class ScheduledBackup {
    static let shared = ScheduledBackup()

    enum Schedule: String, CaseIterable, Identifiable {
        case off, daily, weekly
        var id: String { rawValue }
        var title: String {
            switch self {
            case .off: "Off"
            case .daily: "Every Day"
            case .weekly: "Every Week"
            }
        }
        var interval: TimeInterval? {
            switch self {
            case .off: nil
            case .daily: 86_400
            case .weekly: 7 * 86_400
            }
        }
    }

    static let prefix = "Metrolist+ Auto Backup "

    var schedule: Schedule {
        didSet { AppPaths.settings.set(schedule.rawValue, forKey: "backupSchedule"); runIfDue() }
    }
    var keep: Int {
        didSet { AppPaths.settings.set(keep, forKey: "backupKeep") }
    }
    /// The folder backups go in (never backed up itself, being a path on this Mac).
    var folder: URL? {
        didSet { AppPaths.settings.set(folder?.path, forKey: "backupFolder"); runIfDue() }
    }
    private(set) var lastBackup: Date?
    private(set) var lastProblem: String?
    @ObservationIgnored private var timer: Timer?

    init() {
        let defaults = AppPaths.settings
        schedule = Schedule(rawValue: defaults.string(forKey: "backupSchedule") ?? "") ?? .off
        keep = max(1, defaults.object(forKey: "backupKeep") as? Int ?? 5)
        folder = defaults.string(forKey: "backupFolder").map { URL(fileURLWithPath: $0, isDirectory: true) }
        lastBackup = defaults.object(forKey: "backupLast") as? Date
    }

    /// Checks once an hour whether a backup is due. Not in command-line checks.
    func start() {
        guard timer == nil, !CommandLine.arguments.dropFirst().contains(where: { $0.hasPrefix("--") }) else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            MainActor.assumeIsolated { ScheduledBackup.shared.runIfDue() }
        }
        timer.tolerance = 600
        self.timer = timer
        // A little after launch, so opening the app stays quick.
        Task { try? await Task.sleep(for: .seconds(60)); runIfDue() }
    }

    static func isDue(schedule: Schedule, last: Date?, now: Date = Date()) -> Bool {
        guard let interval = schedule.interval else { return false }
        guard let last else { return true }
        return now.timeIntervalSince(last) >= interval - 300
    }

    func runIfDue(now: Date = Date()) {
        guard let folder, Self.isDue(schedule: schedule, last: lastBackup, now: now) else { return }
        backUp(into: folder, now: now)
    }

    @discardableResult
    func backUp(into folder: URL, now: Date = Date()) -> URL? {
        AppModel.shared.library.saveNow()
        ListeningLog.shared.saveNow()
        let stamp = now.formatted(.iso8601.year().month().day().dateSeparator(.dash).time(includingFractionalSeconds: false).timeSeparator(.omitted)).replacingOccurrences(of: ":", with: "")
        let destination = folder.appendingPathComponent(Self.prefix + stamp + ".zip")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try LibraryBackup.create(at: destination, includeAnalysis: false)
            lastBackup = now
            lastProblem = nil
            AppPaths.settings.set(now, forKey: "backupLast")
            Self.prune(folder, keep: keep)
            return destination
        } catch {
            lastProblem = error.localizedDescription
            return nil
        }
    }

    /// Removes the oldest automatic backups beyond `keep`; any other file is left alone.
    static func prune(_ folder: URL, keep: Int) {
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(prefix) && $0.pathExtension == "zip" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        for file in files.dropFirst(max(1, keep)) { try? FileManager.default.trashItem(at: file, resultingItemURL: nil) }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose the folder for automatic backups"
        if panel.runModal() == .OK, let url = panel.url { folder = url }
    }
}

struct ScheduledBackupSettings: View {
    @Bindable private var backup = ScheduledBackup.shared

    var body: some View {
        Section("Automatic Backups") {
            Picker("Back up the library", selection: $backup.schedule) {
                ForEach(ScheduledBackup.Schedule.allCases) { Text($0.title).tag($0) }
            }
            LabeledContent("Folder") {
                HStack {
                    Text(backup.folder?.path(percentEncoded: false) ?? "None chosen").lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    Button("Choose…") { backup.chooseFolder() }
                }
            }
            Stepper("Keep the newest \(backup.keep)", value: $backup.keep, in: 1 ... 30)
            if let last = backup.lastBackup { LabeledContent("Last backup", value: last.formatted(date: .abbreviated, time: .shortened)) }
            if let problem = backup.lastProblem { Text(problem).foregroundStyle(.orange) }
            if backup.schedule != .off, backup.folder == nil { Text("Choose a folder to start backing up.").foregroundStyle(.orange) }
            Text("The same backup as File › Back Up Library…: your library, transitions, equalizer, edited lyrics, Wrapped tallies and preferences, never sign-ins or downloads. Older automatic backups beyond the number kept go to the Trash.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}
