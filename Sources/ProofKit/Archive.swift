import Foundation

// File to Archive (#585, decision 0095): photos copied into a dated folder of an archive the person
// picked, and then, once every file is verified, their originals moved to the Trash. The one place
// Proof organizes files on disk. Everything here blocks on file I/O, so call it off the main thread.

/// A calendar day as the camera wrote it, with no time zone, so a photo taken on the 5th files under
/// the 5th wherever it is filed from.
public struct ArchiveDay: Hashable, Comparable, Codable, Sendable {
    public var year: Int
    public var month: Int
    public var day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// The day of an EXIF time such as `2024:11:05 14:03:22`.
    public init?(exifTime: String) {
        let parts = exifTime.prefix(10).split(separator: ":").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        self.init(year: parts[0], month: parts[1], day: parts[2])
    }

    /// The day `date` falls on in `calendar`, for a file without a capture time.
    public init(_ date: Date, calendar: Calendar = .current) {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year ?? 1970, month: parts.month ?? 1, day: parts.day ?? 1)
    }

    public static func < (a: ArchiveDay, b: ArchiveDay) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }

    /// Whole days from `self` to `other`.
    func days(to other: ArchiveDay) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func date(_ day: ArchiveDay) -> Date {
            calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day)) ?? .distantPast
        }
        return calendar.dateComponents([.day], from: date(self), to: date(other)).day ?? 0
    }

    var yearText: String { String(format: "%04d", year) }
    var monthText: String { String(format: "%02d", month) }
    var dayText: String { String(format: "%02d", day) }
}

/// How finely a folder's date names its photos: a month, as `2024-11`, or a day, as `2024-11-05`.
public enum ArchiveDatePrecision: String, Codable, Sendable {
    case month, day

    func text(_ day: ArchiveDay) -> String {
        switch self {
        case .month: "\(day.yearText)-\(day.monthText)"
        case .day: "\(day.yearText)-\(day.monthText)-\(day.dayText)"
        }
    }
}

/// The folder presets File to Archive offers. The name part of a Date Name folder is typed by the
/// person; Proof writes only the date.
public enum ArchivePattern: String, CaseIterable, Codable, Sendable {
    /// `2024/2024-11 Toronto`
    case yearDateName
    /// `2024/11`
    case yearMonth
    /// `2024-11 Toronto`, all in the archive's top folder.
    case dateName
    /// `2024/11/05`
    case yearMonthDay

    public var title: String {
        switch self {
        case .yearDateName: "Year › Date Name"
        case .yearMonth: "Year › Month"
        case .dateName: "Date Name"
        case .yearMonthDay: "Year › Month › Day"
        }
    }

    /// Whether the folder takes a name the person types.
    public var hasName: Bool { self == .yearDateName || self == .dateName }

    /// The folder, under the archive, for photos starting on `day`. An empty `name` leaves the date alone.
    public func folder(for day: ArchiveDay, precision: ArchiveDatePrecision, name: String) -> [String] {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let dated = precision.text(day) + (name.isEmpty ? "" : " " + name)
        switch self {
        case .yearDateName: return [day.yearText, dated]
        case .yearMonth: return [day.yearText, day.monthText]
        case .dateName: return [dated]
        case .yearMonthDay: return [day.yearText, day.monthText, day.dayText]
        }
    }
}

/// A dated folder found in an archive: an album such as `2024/2024-11 Toronto`, or a month or day folder.
public struct ArchiveFolder: Equatable, Codable, Sendable {
    /// Under the archive's top folder.
    public var path: [String]
    public var pattern: ArchivePattern
    /// The first day its date covers.
    public var day: ArchiveDay
    public var precision: ArchiveDatePrecision
    /// The name after the date, empty when there is none.
    public var name: String

    /// Whether its date covers `day`: the same month for a month folder, the same day for a day folder.
    public func covers(_ day: ArchiveDay) -> Bool {
        switch precision {
        case .month: self.day.year == day.year && self.day.month == day.month
        case .day: self.day == day
        }
    }
}

/// The dated folders of an archive and the pattern most of them follow, read from folder names alone.
public struct ArchiveLayout: Equatable, Sendable {
    public var folders: [ArchiveFolder]

    public init(folders: [ArchiveFolder]) {
        self.folders = folders
    }

    /// The pattern most folders follow, with how many follow it. `nil` when there are no dated folders.
    public var detected: (pattern: ArchivePattern, count: Int)? {
        let counts = Dictionary(grouping: folders, by: \.pattern).mapValues(\.count)
        var best: (pattern: ArchivePattern, count: Int)?
        // Ties go to the order the presets are offered in.
        for pattern in ArchivePattern.allCases {
            if let count = counts[pattern], count > best?.count ?? 0 { best = (pattern, count) }
        }
        return best
    }

    /// How the archive's Date Name folders write their date, `nil` when it has none.
    public var datePrecision: ArchiveDatePrecision? {
        let named = folders.filter(\.pattern.hasName)
        guard !named.isEmpty else { return nil }
        return named.filter { $0.precision == .day }.count * 2 > named.count ? .day : .month
    }

    /// An existing folder of `pattern` whose date covers `day`, to file a group starting that day
    /// into. The most recently named one wins when several do.
    public func suggestion(for day: ArchiveDay, pattern: ArchivePattern) -> ArchiveFolder? {
        folders.last { $0.pattern == pattern && $0.covers(day) }
    }

    /// Reads the folder names under `url`: its year folders, and the month folders inside those.
    /// Photos aren't read.
    public static func read(at url: URL) -> ArchiveLayout {
        var folders: [ArchiveFolder] = []
        for top in subfolders(of: url) {
            if let dated = datedName(top) {
                folders.append(ArchiveFolder(path: [top], pattern: .dateName, day: dated.day,
                                             precision: dated.precision, name: dated.name))
                continue
            }
            guard let year = yearNumber(top) else { continue }
            for child in subfolders(of: url.appendingPathComponent(top)) {
                if let dated = datedName(child) {
                    folders.append(ArchiveFolder(path: [top, child], pattern: .yearDateName, day: dated.day,
                                                 precision: dated.precision, name: dated.name))
                } else if let month = number(child, in: 1...12) {
                    let days = subfolders(of: url.appendingPathComponent(top).appendingPathComponent(child))
                        .filter { number($0, in: 1...31) != nil }
                    if days.isEmpty {
                        folders.append(ArchiveFolder(path: [top, child], pattern: .yearMonth,
                                                     day: ArchiveDay(year: year, month: month, day: 1),
                                                     precision: .month, name: ""))
                    } else {
                        for name in days {
                            folders.append(ArchiveFolder(path: [top, child, name], pattern: .yearMonthDay,
                                                         day: ArchiveDay(year: year, month: month, day: Int(name)!),
                                                         precision: .day, name: ""))
                        }
                    }
                }
            }
        }
        return ArchiveLayout(folders: folders)
    }

    static func subfolders(of url: URL) -> [String] {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey], options: [.skipsHiddenFiles])) ?? []
        return entries.filter { entry in
            let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            return values?.isDirectory == true && values?.isPackage != true
        }
        .map(\.lastPathComponent)
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// A folder named for a year, such as `2024`.
    static func yearNumber(_ name: String) -> Int? {
        name.count == 4 ? number(name, in: 1900...2199) : nil
    }

    private static func number(_ name: String, in range: ClosedRange<Int>) -> Int? {
        guard name.allSatisfy(\.isASCII), name.allSatisfy(\.isNumber), let value = Int(name), range.contains(value)
        else { return nil }
        return value
    }

    /// The date and name of a folder named as `2024-11 Toronto` or `2024-11-05`.
    static func datedName(_ name: String) -> (day: ArchiveDay, precision: ArchiveDatePrecision, name: String)? {
        guard let match = name.wholeMatch(of: /(\d{4})-(\d{2})(?:-(\d{2}))?(?:[ _]+(.*))?/),
              let year = Int(match.1), let month = Int(match.2), (1...12).contains(month) else { return nil }
        let day = match.3.flatMap { Int($0) }
        if let day, !(1...31).contains(day) { return nil }
        return (ArchiveDay(year: year, month: month, day: day ?? 1), day == nil ? .month : .day,
                match.4.map(String.init) ?? "")
    }
}

/// Whether a folder can be an archive's top folder, the one that holds the year folders.
public enum ArchiveDestinationCheck: Equatable, Sendable {
    /// It holds dated folders and isn't one itself.
    case looksRight
    /// It holds no dated folders, or is a year or album folder itself. `parent` is suggested when
    /// it is one, since that folder is more likely the top.
    case notTopOfArchive(parent: URL?)
    /// It is inside the Trash or a recycle bin, which holds old copies of an archive.
    case refused
    /// Its drive or share isn't connected.
    case unavailable

    /// Recycle bins NAS systems and Windows shares keep, and the Trash folders on Mac volumes.
    static let binNames: Set<String> = ["#recycle", "@recycle", "#snapshot", "@recently-snapshot", "$recycle.bin",
                                        "recycler", "network trash folder", ".trash", ".trashes", ".recycle"]

    /// Whether `url` is in the Trash or a recycle bin.
    public static func isInBin(_ url: URL) -> Bool {
        if url.standardizedFileURL.pathComponents.contains(where: { binNames.contains($0.lowercased()) }) { return true }
        guard let trash = try? FileManager.default.url(for: .trashDirectory, in: .userDomainMask,
                                                       appropriateFor: url, create: false) else { return false }
        return url.standardizedFileURL.path.hasPrefix(trash.standardizedFileURL.path + "/")
            || url.standardizedFileURL == trash.standardizedFileURL
    }

    /// Checks `url` with its layout, read by `ArchiveLayout.read(at:)`.
    public static func check(_ url: URL, layout: ArchiveLayout) -> ArchiveDestinationCheck {
        if isInBin(url) { return .refused }
        guard FileManager.default.fileExists(atPath: url.path) else { return .unavailable }
        let name = url.lastPathComponent
        if ArchiveLayout.yearNumber(name) != nil || ArchiveLayout.datedName(name) != nil {
            return .notTopOfArchive(parent: url.deletingLastPathComponent())
        }
        // A month folder, as `11` inside `2024`.
        if name.count == 2, Int(name).map({ (1...12).contains($0) }) == true,
           ArchiveLayout.yearNumber(url.deletingLastPathComponent().lastPathComponent) != nil {
            return .notTopOfArchive(parent: url.deletingLastPathComponent().deletingLastPathComponent())
        }
        return layout.folders.isEmpty ? .notTopOfArchive(parent: nil) : .looksRight
    }
}

// MARK: Photos to file

/// One photo to file, with the files that travel with it: its `.proof` and `.xmp` sidecars, and
/// the JPEG or HEIC twin of a RAW with theirs. It is filed, or left, as a whole.
public struct ArchiveItem: Equatable, Sendable {
    public var folder: URL
    /// The photo's name, the RAW of a RAW+JPEG pair.
    public var name: String
    /// Every file's name, the photo's first.
    public var files: [String]
    public var size: Int
    /// `DateTimeOriginal` as `OriginalFingerprint` keeps it, `nil` when the photo has none.
    public var captureTime: String?
    /// The capture day, or the day the file was last changed when it has no capture time.
    public var day: ArchiveDay

    public init(folder: URL, name: String, files: [String], size: Int, captureTime: String?, day: ArchiveDay) {
        self.folder = folder
        self.name = name
        self.files = files
        self.size = size
        self.captureTime = captureTime
        self.day = day
    }

    public var url: URL { folder.appendingPathComponent(name) }

    /// For ordering: the capture time, or the day.
    var sortKey: String { captureTime ?? String(format: "%04d:%02d:%02d", day.year, day.month, day.day) }

    /// The items for photos named `names` in `folder`, with their companions. A RAW and its JPEG
    /// or HEIC twin make one item whichever of the two is named. Names not found are left out.
    public static func items(named names: [String], in folder: URL) -> [ArchiveItem] {
        let entries = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { !$0.hasPrefix(".") }
        let byLowercase = Dictionary(entries.map { ($0.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        let photos = entries.filter(FolderContents.isPhoto(name:))
        func base(_ name: String) -> String { (name as NSString).deletingPathExtension.lowercased() }
        var seen: Set<String> = []
        var items: [ArchiveItem] = []
        for named in names {
            guard let found = byLowercase[named.lowercased()], FolderContents.isPhoto(name: found) else { continue }
            let members = photos.filter { base($0) == base(found) }
                .sorted { FolderContents.photoOrder($0, $1) }
            // A RAW travels with the JPEG or HEIC of its name; two JPEGs of one name are two photos.
            let unit = members.contains(where: FolderContents.isRAW(name:)) ? members : [found]
            guard let primary = unit.first, seen.insert(primary.lowercased()).inserted else { continue }
            var files = unit
            for member in unit {
                let companions = [member + ".proof", member + ".xmp", (member as NSString).deletingPathExtension + ".xmp"]
                for companion in companions {
                    if let file = byLowercase[companion.lowercased()], !files.contains(file) { files.append(file) }
                }
            }
            let url = folder.appendingPathComponent(primary)
            let fingerprint = OriginalFingerprint(contentsOf: url)
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            let day = fingerprint?.captureTime.flatMap(ArchiveDay.init(exifTime:)) ?? ArchiveDay(modified ?? Date())
            items.append(ArchiveItem(folder: folder, name: primary, files: files, size: fingerprint?.size ?? 0,
                                     captureTime: fingerprint?.captureTime, day: day))
        }
        return items
    }
}

/// How the photos are split into folders.
public enum ArchiveGrouping: String, CaseIterable, Codable, Sendable {
    case day, month
    /// A new group after a day or more with no photos.
    case trip

    public var title: String {
        switch self {
        case .day: "By Day"
        case .month: "By Month"
        case .trip: "By Trip"
        }
    }

    /// How a Date Name folder writes the date of a group, when the archive has no such folders to follow.
    public var precision: ArchiveDatePrecision { self == .month ? .month : .day }

    /// The items split into groups, in date order.
    public func groups(_ items: [ArchiveItem]) -> [ArchiveGroup] {
        var groups: [ArchiveGroup] = []
        for item in items.sorted(by: { $0.sortKey < $1.sortKey }) {
            if let last = groups.last, belongs(item.day, after: last) {
                groups[groups.count - 1].items.append(item)
            } else {
                groups.append(ArchiveGroup(items: [item]))
            }
        }
        return groups
    }

    private func belongs(_ day: ArchiveDay, after group: ArchiveGroup) -> Bool {
        switch self {
        case .day: group.last == day
        case .month: group.last.year == day.year && group.last.month == day.month
        case .trip: group.last.days(to: day) <= 1
        }
    }
}

/// Photos filed into one folder.
public struct ArchiveGroup: Equatable, Sendable {
    public var items: [ArchiveItem]

    public init(items: [ArchiveItem]) {
        self.items = items
    }

    public var first: ArchiveDay { items.map(\.day).min()! }
    public var last: ArchiveDay { items.map(\.day).max()! }

    /// The groups as one, for groups the person merges into one folder.
    public static func merged(_ groups: [ArchiveGroup]) -> ArchiveGroup {
        ArchiveGroup(items: groups.flatMap(\.items).sorted { $0.sortKey < $1.sortKey })
    }
}

// MARK: Already archived

/// Every photo in an archive, wherever it sits, so a photo filed before is skipped. Photos are
/// matched by name, size and capture time, since cameras restart their numbering after 9999. Names
/// and sizes are listed each time, so a photo moved to another album is still found; capture
/// times are read only for photos whose name and size match, and kept, so a later import over the
/// network doesn't read them again.
public struct ArchiveIndex: Codable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var path: [String]
        public var size: Int
        public var modified: Date?
        /// `nil` until read; `""` when the photo has none.
        public var captureTime: String?
    }

    /// By lowercased name.
    public private(set) var entries: [String: [Entry]] = [:]

    public init() {}

    public var count: Int { entries.values.reduce(0) { $0 + $1.count } }

    /// Lists every photo under `root`, keeping the capture times `earlier` read for files unchanged since.
    public static func read(at root: URL, keeping earlier: ArchiveIndex? = nil) -> ArchiveIndex {
        var index = ArchiveIndex()
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            return index
        }
        let rootCount = root.standardizedFileURL.pathComponents.count
        for case let url as URL in enumerator {
            guard FolderContents.isPhoto(name: url.lastPathComponent),
                  let values = try? url.resourceValues(forKeys: Set(keys)), values.isDirectory != true else { continue }
            let path = Array(url.standardizedFileURL.pathComponents.dropFirst(rootCount))
            var entry = Entry(path: path, size: values.fileSize ?? 0, modified: values.contentModificationDate)
            let key = url.lastPathComponent.lowercased()
            if let before = earlier?.entries[key]?.first(where: {
                $0.path == path && $0.size == entry.size && $0.modified == entry.modified
            }) {
                entry.captureTime = before.captureTime
            }
            index.entries[key, default: []].append(entry)
        }
        return index
    }

    /// Whether `item` is in the archive under `root`. Reads the capture time of photos of the
    /// same name and size that haven't been read yet.
    public mutating func contains(_ item: ArchiveItem, root: URL) -> Bool {
        let key = item.name.lowercased()
        guard let candidates = entries[key] else { return false }
        for index in candidates.indices where candidates[index].size == item.size {
            if entries[key]![index].captureTime == nil {
                let url = entries[key]![index].path.reduce(root) { $0.appendingPathComponent($1) }
                entries[key]![index].captureTime = OriginalFingerprint(contentsOf: url)?.captureTime ?? ""
            }
            if entries[key]![index].captureTime == (item.captureTime ?? "") { return true }
        }
        return false
    }

    /// Notes a photo Proof filed, so it counts as archived at once.
    public mutating func add(_ item: ArchiveItem, at path: [String]) {
        entries[item.name.lowercased(), default: []].append(
            Entry(path: path + [item.name], size: item.size, modified: nil, captureTime: item.captureTime ?? ""))
    }

    public static func load(from url: URL) -> ArchiveIndex? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(ArchiveIndex.self, from: $0) }
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}

// MARK: Filing

/// Copies photos into an archive and verifies each file before any original moves to the Trash.
public struct ArchiveFiler: Sendable {
    /// Why a photo stayed where it was.
    public enum Reason: Equatable, Sendable {
        /// A different file of one of its names is in the folder.
        case nameTaken
        /// It is in iCloud and couldn't be downloaded.
        case notDownloaded
        /// A file couldn't be copied, or its copy didn't match.
        case notCopied
        /// Copied and verified, but the original couldn't be moved to the Trash.
        case notTrashed
    }

    public struct Result: Sendable {
        /// Copied, verified and kept in place.
        public var copied: [ArchiveItem] = []
        /// Copied, verified and moved to the Trash.
        public var moved: [ArchiveItem] = []
        public var left: [(item: ArchiveItem, reason: Reason)] = []
        /// The folders filed into, under the archive.
        public var folders: [[String]] = []

        public init() {}
        public var filedCount: Int { copied.count + moved.count }
    }

    public var copyFile: @Sendable (URL, URL) throws -> Void
    public var trash: @Sendable (URL) throws -> Void
    public var download: @Sendable (URL) async -> Bool

    public init(copyFile: @escaping @Sendable (URL, URL) throws -> Void = ArchiveFiler.coordinatedCopy,
                trash: @escaping @Sendable (URL) throws -> Void = LinkedPhotoStore.moveToTrash,
                download: @escaping @Sendable (URL) async -> Bool = { await CloudDownload.download($0) }) {
        self.copyFile = copyFile
        self.trash = trash
        self.download = download
    }

    /// Files each group's items into its folder under `root`, creating the folders. With
    /// `removingOriginals`, an item whose every file was copied and verified moves to the Trash.
    public func file(_ plan: [(items: [ArchiveItem], folder: [String])], into root: URL, removingOriginals: Bool,
                     progress: @escaping @Sendable (Double) -> Void = { _ in }) async -> Result {
        var result = Result()
        let total = max(plan.reduce(0) { $0 + $1.items.count }, 1)
        var done = 0
        for (items, path) in plan {
            let folder = path.reduce(root) { $0.appendingPathComponent($1) }
            var filedHere = false
            for item in items {
                defer {
                    done += 1
                    progress(Double(done) / Double(total))
                }
                if let reason = await file(item, to: folder) {
                    result.left.append((item, reason))
                    continue
                }
                filedHere = true
                guard removingOriginals else {
                    result.copied.append(item)
                    continue
                }
                do {
                    for name in item.files { try trash(item.folder.appendingPathComponent(name)) }
                    result.moved.append(item)
                } catch {
                    result.left.append((item, .notTrashed))
                }
            }
            if filedHere, !result.folders.contains(path) { result.folders.append(path) }
        }
        return result
    }

    /// Copies every file of `item` into `folder` and reads each copy back. Returns why it was left,
    /// with nothing it wrote left behind, or `nil` when every file is there and matches.
    func file(_ item: ArchiveItem, to folder: URL) async -> Reason? {
        let manager = FileManager.default
        for name in item.files {
            let source = item.folder.appendingPathComponent(name)
            if !CloudDownload.isDownloaded(source), await !download(source) { return .notDownloaded }
        }
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            return .notCopied
        }
        // Lowercased, as the archive's disk may ignore case.
        let existing = Dictionary(((try? manager.contentsOfDirectory(atPath: folder.path)) ?? []).map { ($0.lowercased(), $0) },
                                  uniquingKeysWith: { a, _ in a })
        var toCopy: [String] = []
        for name in item.files {
            if let present = existing[name.lowercased()] {
                guard Self.sameContents(item.folder.appendingPathComponent(name), folder.appendingPathComponent(present))
                else { return .nameTaken }
            } else {
                toCopy.append(name)
            }
        }
        var partials: [(partial: URL, final: URL)] = []
        func discard() { for file in partials { try? manager.removeItem(at: file.partial) } }
        for name in toCopy {
            let source = item.folder.appendingPathComponent(name)
            let partial = folder.appendingPathComponent(".proof-archive-" + UUID().uuidString)
            partials.append((partial, folder.appendingPathComponent(name)))
            // Written beside its final name first, so a copy cut short never looks like a photo.
            guard (try? copyFile(source, partial)) != nil, Self.sameContents(source, partial) else {
                discard()
                return .notCopied
            }
        }
        var named: [URL] = []
        for file in partials {
            // Moving never replaces a file, so one that appeared since the folder was listed stays.
            guard (try? manager.moveItem(at: file.partial, to: file.final)) != nil else {
                discard()
                for url in named { try? manager.removeItem(at: url) }
                return .nameTaken
            }
            named.append(file.final)
        }
        return nil
    }

    /// Copies a file, coordinated so a sidecar being written by Proof or another app isn't copied halfway.
    @Sendable public static func coordinatedCopy(_ source: URL, _ destination: URL) throws {
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: source, options: [], error: &coordinationError) { url in
            do { try FileManager.default.copyItem(at: url, to: destination) } catch { copyError = error }
        }
        if let error = coordinationError ?? copyError { throw error }
    }

    /// Whether two files hold the same bytes, read in full.
    static func sameContents(_ a: URL, _ b: URL) -> Bool {
        guard let first = try? FileHandle(forReadingFrom: a), let second = try? FileHandle(forReadingFrom: b) else { return false }
        defer {
            try? first.close()
            try? second.close()
        }
        do {
            while true {
                let chunkA = try first.read(upToCount: 1 << 20) ?? Data()
                let chunkB = try second.read(upToCount: 1 << 20) ?? Data()
                guard chunkA == chunkB else { return false }
                if chunkA.isEmpty { return true }
            }
        } catch {
            return false
        }
    }

    /// Whether originals may move to the Trash from `folder`: never from a removable drive such as
    /// a card, nor when the kind of drive can't be told.
    public static func canRemoveOriginals(from folder: URL) -> Bool {
        (try? folder.resourceValues(forKeys: [.volumeIsRemovableKey]))?.volumeIsRemovable == false
    }
}
