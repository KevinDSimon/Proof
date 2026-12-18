import Foundation
import Observation
import ProofKit

/// File to Archive's sheet, from the photos chosen to the summary (#585, decision 0095). `Library`
/// reads the photos and the archive and files them; this holds the choices in between.
@Observable @MainActor
public final class ArchiveSession {
    public enum Phase {
        case confirming
        case filing(fractionDone: Double)
        case done(ArchiveFiler.Result)
    }

    /// One folder the photos are filed into: a group by day, month or trip, or groups merged.
    public struct Row: Identifiable {
        public let id = UUID()
        public var group: ArchiveGroup
        /// The name after the date, for a preset that has one.
        public var name: String
        /// The archive's folder that covers the group's first day, filled in as the name.
        public var suggestion: ArchiveFolder?
    }

    public var phase = Phase.confirming
    /// How many photos were chosen, before those already archived are taken out. For a card, all
    /// of its photos, known once they are read.
    public internal(set) var photoCount: Int
    /// The memory card the photos are imported from (#586), or `nil` for photos in folders.
    public let card: Card?

    // The archive.
    public internal(set) var destinationName: String?
    public internal(set) var check: ArchiveDestinationCheck?
    public internal(set) var layout = ArchiveLayout(folders: [])
    /// Why the folder just picked can't be the archive.
    public internal(set) var refusal: String?
    /// The archive's top folder, once filing starts.
    var archiveURL: URL?

    // The photos.
    var items: [ArchiveItem]?
    var index: ArchiveIndex?
    /// The photos not in the archive yet. `nil` while the archive is being checked.
    public internal(set) var newItems: [ArchiveItem]?
    public internal(set) var archivedCount = 0

    // The choices.
    public var pattern = ArchivePattern.yearDateName {
        didSet { if pattern != oldValue { makeRows() } }
    }
    public var grouping: ArchiveGrouping {
        didSet {
            guard grouping != oldValue else { return }
            UserDefaults.standard.set(grouping.rawValue, forKey: Self.groupingKey)
            makeRows()
        }
    }
    public var rows: [Row] = [] {
        didSet { markedRows.formIntersection(rows.map(\.id)) }
    }
    /// Rows ticked to merge.
    public var markedRows: Set<Row.ID> = []
    /// False for a card, or when Proof can't tell the kind of drive or may not write there: the
    /// originals stay, and the choice isn't offered.
    public let canRemoveOriginals: Bool
    public var removesOriginals: Bool

    /// The photos' folders, for remembering the choice of originals and reading them again after.
    let sources: [(url: URL, reference: FileReference)]

    static let groupingKey = "archiveGrouping"

    init(photoCount: Int, sources: [(url: URL, reference: FileReference)], canRemoveOriginals: Bool, card: Card? = nil) {
        self.photoCount = photoCount
        self.card = card
        self.sources = sources
        self.canRemoveOriginals = canRemoveOriginals
        grouping = UserDefaults.standard.string(forKey: Self.groupingKey).flatMap(ArchiveGrouping.init) ?? .trip
        removesOriginals = canRemoveOriginals && sources.allSatisfy { Self.remembersRemoving(from: $0.url) }
    }

    // MARK: Originals

    private static let removingKey = "archiveRemovesOriginals"

    private static func remembersRemoving(from folder: URL) -> Bool {
        (UserDefaults.standard.dictionary(forKey: removingKey)?[folder.standardizedFileURL.path] as? Bool) ?? false
    }

    /// Remembers the choice of originals for each source folder.
    func rememberRemoving() {
        guard canRemoveOriginals else { return }
        var stored = UserDefaults.standard.dictionary(forKey: Self.removingKey) ?? [:]
        for source in sources { stored[source.url.standardizedFileURL.path] = removesOriginals }
        UserDefaults.standard.set(stored, forKey: Self.removingKey)
    }

    // MARK: Groups

    /// How Date Name folders write their date: as the archive's do, or as the grouping suggests.
    var precision: ArchiveDatePrecision { layout.datePrecision ?? grouping.precision }

    func makeRows() {
        // Without folders there is one group, filed into the archive's top folder.
        if pattern == .noFolders {
            rows = (newItems ?? []).isEmpty ? [] : [Row(group: ArchiveGroup(items: newItems ?? []), name: "", suggestion: nil)]
        } else {
            rows = grouping.groups(newItems ?? []).map(row)
        }
    }

    private func row(_ group: ArchiveGroup) -> Row {
        let suggestion = pattern.hasName ? layout.suggestion(for: group.first, pattern: pattern) : nil
        return Row(group: group, name: suggestion?.name ?? "", suggestion: suggestion)
    }

    /// Merges the rows into one folder, named as the first of them.
    public func merge(_ ids: Set<Row.ID>) {
        let merged = rows.filter { ids.contains($0.id) }
        guard merged.count > 1, let at = rows.firstIndex(where: { ids.contains($0.id) }) else { return }
        var row = row(ArchiveGroup.merged(merged.map(\.group)))
        row.name = merged[0].name
        rows.removeAll { ids.contains($0.id) }
        rows.insert(row, at: at)
    }

    /// The row's folder under the archive. A suggested folder keeps its own date while its name is unchanged.
    public func folder(of row: Row) -> [String] {
        if let suggestion = row.suggestion, suggestion.name == row.name.trimmingCharacters(in: .whitespaces) {
            return suggestion.path
        }
        return pattern.folder(for: row.group.first, precision: precision, name: row.name)
    }

    /// Whether the row's folder is in the archive already.
    public func isExisting(_ row: Row) -> Bool {
        let path = folder(of: row)
        return layout.folders.contains { $0.path == path }
    }

    var plan: [(items: [ArchiveItem], folder: [String])] {
        rows.map { ($0.group.items, folder(of: $0)) }
    }

    // MARK: Text

    public var title: String {
        if let card { return "Import from “\(card.name)”" }
        return photoCount == 1 ? "File 1 Photo to Archive" : "File \(photoCount) Photos to Archive"
    }

    public var isReady: Bool {
        guard case .confirming = phase, destinationName != nil, let newItems, !newItems.isEmpty else { return false }
        return check == .usable
    }

    public var isChecking: Bool { destinationName != nil && check != .unavailable && check != .refused && newItems == nil }

    public var confirmTitle: String {
        let count = newItems?.count ?? photoCount
        let verb = removesOriginals ? "Move" : "Copy"
        return count == 1 ? "\(verb) 1 Photo" : "\(verb) \(count) Photos"
    }

    /// “86 new, 412 already archived”.
    public var countText: String? {
        guard let newItems else { return nil }
        return archivedCount == 0 ? "\(newItems.count) new" : "\(newItems.count) new, \(archivedCount) already archived"
    }

    /// What was found in the archive, as “Albums: Year › Date Name, from 105 folders”.
    public var detectionText: String? {
        guard let destinationName, let detected = layout.detected else { return nil }
        let folders = detected.count == 1 ? "1 folder" : "\(detected.count) folders"
        return "\(destinationName): \(detected.pattern.title), from \(folders)"
    }

    public func datesText(of row: Row) -> String {
        let (first, last) = (Self.date(row.group.first), Self.date(row.group.last))
        let count = row.group.items.count == 1 ? "1 photo" : "\(row.group.items.count) photos"
        if first == last { return "\(Self.dayFormatter.string(from: first)) · \(count)" }
        return "\(Self.rangeFormatter.string(from: first, to: last)) · \(count)"
    }

    public func pathText(of row: Row) -> String {
        folder(of: row).joined(separator: " › ")
    }

    /// The row's folder without its name, as “2016 › 2016-12-21”, which the sheet shows before the name field.
    public func datePathText(of row: Row) -> String {
        var path = folder(of: row)
        // The date before the name has no spaces, so the first one starts the name.
        if pattern.hasName, let last = path.last, let space = last.firstIndex(of: " ") {
            path[path.count - 1] = String(last[..<space])
        }
        return path.joined(separator: " › ")
    }

    /// “5 photos”, with “existing” when the folder is in the archive already.
    public func countText(of row: Row) -> String {
        let count = row.group.items.count == 1 ? "1 photo" : "\(row.group.items.count) photos"
        return isExisting(row) ? count + " · existing" : count
    }

    /// The summary's title: “212 Photos Copied”, or “209 of 212 Photos Filed” when some stayed.
    public func title(of result: ArchiveFiler.Result) -> String {
        let filed = result.filedCount
        let total = filed + result.left.count
        if filed == 0 { return total == 1 ? "The Photo Wasn’t Filed" : "No Photos Were Filed" }
        if !result.left.isEmpty { return "\(filed) of \(total) Photos Filed" }
        let verb = result.moved.isEmpty ? "Copied" : result.copied.isEmpty ? "Moved" : "Filed"
        return filed == 1 ? "1 Photo \(verb)" : "\(filed) Photos \(verb)"
    }

    /// The line under it: where they went, the originals sent to the Trash, and the photos the
    /// archive had already.
    public func subtitle(of result: ArchiveFiler.Result) -> String {
        var parts = ["Into “\(destinationName ?? "")”"]
        if !result.moved.isEmpty { parts.append("originals in the Trash") }
        if archivedCount > 0 { parts.append("\(archivedCount) already archived") }
        return parts.joined(separator: " · ")
    }

    /// The folders filed into, as the confirm rows showed them, with how many photos each took.
    public func filedFolders(of result: ArchiveFiler.Result) -> [(path: String, count: Int)] {
        let filed = result.copied + result.moved
        return rows.compactMap { row in
            let count = row.group.items.filter { filed.contains($0) }.count
            guard count > 0 else { return nil }
            let path = pathText(of: row)
            return (path.isEmpty ? "Top folder" : path, count)
        }
    }

    /// The folders filed into, for Show in Finder.
    public func filedFolderURLs(of result: ArchiveFiler.Result) -> [URL] {
        guard let archiveURL else { return [] }
        return result.folders.map { $0.reduce(archiveURL) { $0.appendingPathComponent($1) } }
    }

    private static let utc = TimeZone(secondsFromGMT: 0)!

    private static func date(_ day: ArchiveDay) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day)) ?? .distantPast
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeZone = utc
        return formatter
    }()

    private static let rangeFormatter: DateIntervalFormatter = {
        let formatter = DateIntervalFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        formatter.timeZone = utc
        return formatter
    }()
}
