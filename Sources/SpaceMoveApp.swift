import AppKit
import SwiftUI

@main
struct SpaceMoveApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = SpaceModel()

    var body: some Scene {
        WindowGroup {
            SpaceView()
                .environmentObject(model)
                .onAppear { model.refresh() }
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 520, height: 560)
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct MoveItem: Identifiable, Hashable {
    let id: URL
    let url: URL
    let bytes: Int64
    let kind: String
}

@MainActor
final class SpaceModel: ObservableObject {
    @Published var items: [MoveItem] = []
    @Published var selected = Set<URL>()
    @Published var destination: URL?
    @Published var status = "Ready"
    @Published var hasFolderAccess = false
    @Published var busy = false
    @Published var confirm = false

    var totalBytes: Int64 { items.filter { selected.contains($0.url) }.reduce(0) { $0 + $1.bytes } }

    func refresh() {
        hasFolderAccess = Access.canSeeProtectedFolders()
        items = Catalog.scan()
        selected = Set(items.map(\.url))
        if items.isEmpty {
            status = hasFolderAccess ? "Nothing to move" : "Allow Full Disk Access, then Scan"
        } else {
            status = "\(items.count) items"
        }
    }

    func pickDestination() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Move here"
        panel.message = "Pick a USB or folder. Files leave the internal disk."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        destination = url
        status = "Destination: \(url.lastPathComponent)"
    }

    func openFullDiskAccess() {
        Access.revealFullDiskAccess()
        status = "Turn on SpaceMove in Full Disk Access, then Scan"
    }

    func runMove() {
        guard let destination else {
            status = "Pick a destination first"
            return
        }
        let chosen = items.filter { selected.contains($0.url) }
        guard !chosen.isEmpty else {
            status = "Pick at least one file"
            return
        }
        busy = true
        confirm = false
        status = "Moving…"
        DispatchQueue.global(qos: .userInitiated).async {
            var moved = 0
            var failed = 0
            for item in chosen {
                do {
                    try Catalog.move(item.url, to: destination)
                    moved += 1
                } catch {
                    failed += 1
                }
            }
            DispatchQueue.main.async {
                self.busy = false
                self.status = failed == 0
                    ? "Moved \(moved) item\(moved == 1 ? "" : "s")"
                    : "Moved \(moved), failed \(failed)"
                self.refresh()
            }
        }
    }
}

enum Access {
    static func canSeeProtectedFolders() -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let probe = home.appendingPathComponent("Library/Safari")
        if FileManager.default.isReadableFile(atPath: probe.path) { return true }
        let downloads = home.appendingPathComponent("Downloads")
        if (try? FileManager.default.contentsOfDirectory(atPath: downloads.path)) != nil { return true }
        return false
    }

    static func revealFullDiskAccess() {
        let urls = [
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        ]
        for raw in urls {
            if let url = URL(string: raw) {
                NSWorkspace.shared.open(url)
                return
            }
        }
    }
}

enum Catalog {
    static let keepNames: Set<String> = [
        "Photos Library.photoslibrary"
    ]

    static let keepExtensions: Set<String> = [
        "docx", "pptx", "pages", "key", "rtf", "odt", "pdf"
    ]

    static let keepSubstrings = [
        "essay", "assignment", "school"
    ]

    static func extraKeepNames() -> Set<String> {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SpaceMove/keep-names.txt")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return Set(
            text.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.hasPrefix("#") }
                .map { String($0) }
        )
    }

    static func scan() -> [MoveItem] {
        var result: [MoveItem] = []
        let home = FileManager.default.homeDirectoryForCurrentUser
        let pictures = home.appendingPathComponent("Pictures/Screenshots")
        let downloads = home.appendingPathComponent("Downloads")
        let desktop = home.appendingPathComponent("Desktop")
        result.append(contentsOf: screenshotItems(in: pictures, kind: "Screenshot"))
        result.append(contentsOf: screenshotItems(in: desktop, kind: "Screenshot"))
        result.append(contentsOf: leftoverDownloads(in: downloads))
        return result.sorted { $0.url.lastPathComponent.localizedCaseInsensitiveCompare($1.url.lastPathComponent) == .orderedAscending }
    }

    static func move(_ src: URL, to destDir: URL) throws {
        let dest = uniqueDest(destDir.appendingPathComponent(src.lastPathComponent))
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: src, to: dest)
    }

    private static func uniqueDest(_ url: URL) -> URL {
        var dest = url
        var n = 2
        while FileManager.default.fileExists(atPath: dest.path) {
            let name = url.deletingPathExtension().lastPathComponent
            let ext = url.pathExtension
            let next = ext.isEmpty ? "\(name) \(n)" : "\(name) \(n).\(ext)"
            dest = url.deletingLastPathComponent().appendingPathComponent(next)
            n += 1
        }
        return dest
    }

    private static func screenshotItems(in folder: URL, kind: String) -> [MoveItem] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
        return names.compactMap { name in
            guard isScreenshotName(name) else { return nil }
            let url = folder.appendingPathComponent(name)
            guard !isKeep(url) else { return nil }
            return item(url, kind: kind)
        }
    }

    private static func leftoverDownloads(in folder: URL) -> [MoveItem] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
        return names.compactMap { name in
            if name.hasPrefix(".") { return nil }
            let url = folder.appendingPathComponent(name)
            if isKeep(url) { return nil }
            return item(url, kind: "Download")
        }
    }

    private static func isScreenshotName(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasPrefix("screenshot") || lower.hasPrefix("screen shot") || lower.hasPrefix("screen recording")
    }

    private static func isKeep(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        if keepNames.contains(name) || extraKeepNames().contains(name) { return true }
        let ext = url.pathExtension.lowercased()
        if keepExtensions.contains(ext) { return true }
        let lower = name.lowercased()
        if keepSubstrings.contains(where: { lower.contains($0) }) { return true }
        if name == "Photos Library.photoslibrary" { return true }
        return false
    }

    private static func item(_ url: URL, kind: String) -> MoveItem? {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return nil }
        let bytes = (try? FileManager.default.allocatedSize(of: url)) ?? 0
        return MoveItem(id: url, url: url, bytes: bytes, kind: kind)
    }
}

extension FileManager {
    func allocatedSize(of url: URL) throws -> Int64 {
        let values = try url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isDirectoryKey])
        if values.isDirectory == true {
            let kids = try contentsOfDirectory(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey], options: [.skipsHiddenFiles])
            return try kids.reduce(Int64(0)) { $0 + (try allocatedSize(of: $1)) }
        }
        return Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
    }
}

struct SpaceView: View {
    @EnvironmentObject private var model: SpaceModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "externaldrive.badge.timemachine")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("SpaceMove")
                        .font(.title2.weight(.semibold))
                    Text("Screenshots and leftover Downloads")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            if !model.hasFolderAccess {
                HStack {
                    Text("Full Disk Access is required before a move.")
                        .font(.callout)
                    Spacer()
                    Button("Open Settings") { model.openFullDiskAccess() }
                }
                .padding(8)
                .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
            }
            HStack {
                Button("Scan") { model.refresh() }
                    .disabled(model.busy)
                Button(model.destination == nil ? "Pick destination" : "Change destination") {
                    model.pickDestination()
                }
                .disabled(model.busy)
                Spacer()
                Text(byteString(model.totalBytes))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            List(model.items, selection: $model.selected) { item in
                HStack {
                    VStack(alignment: .leading) {
                        Text(item.url.lastPathComponent)
                        Text("\(item.kind) · \(item.url.deletingLastPathComponent().path)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(byteString(item.bytes))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .tag(item.url)
            }
            .environment(\.defaultMinListRowHeight, 36)
            HStack {
                Text(model.status)
                    .font(.callout)
                Spacer()
                Button("Move selected") { model.confirm = true }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .disabled(model.busy || model.selected.isEmpty || model.destination == nil)
            }
        }
        .padding(18)
        .frame(minWidth: 520, minHeight: 480)
        .confirmationDialog(
            "Move \(model.selected.count) item(s) off this disk?",
            isPresented: $model.confirm,
            titleVisibility: .visible
        ) {
            Button("Move", role: .destructive) { model.runMove() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Photos, school files, and named keep-downloads stay. This is a move, not a delete.")
        }
    }

    private func byteString(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }
}
