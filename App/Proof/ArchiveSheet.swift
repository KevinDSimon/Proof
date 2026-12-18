import ProofKit
import ProofUI
import SwiftUI

/// File › File to Archive… (#585, decision 0095): the archive, its folder pattern, one row per
/// folder the photos go into, and what happens to the originals; then a bar while the photos are
/// copied and verified, and what was filed and left. It stays until the filing ends.
struct ArchiveSheet: View {
    let library: Library
    @Bindable var session: ArchiveSession
    @State private var isChoosingArchive = false

    var body: some View {
        Group {
            switch session.phase {
            case .confirming: confirming
            case .filing(let fraction): filing(fraction)
            case .done(let result): done(result)
            }
        }
        .frame(width: 540)
        .interactiveDismissDisabled(isFiling)
        .fileImporter(isPresented: $isChoosingArchive, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url): library.chooseArchive(url)
            case .failure(let error): library.errorMessage = error.localizedDescription
            }
        }
        .fileDialogMessage(Text("Choose the folder to file photos into."))
        .fileDialogConfirmationLabel(Text("Choose"))
    }

    private var isFiling: Bool {
        if case .filing = session.phase { true } else { false }
    }

    // MARK: Confirming

    private var confirming: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(session.title)
                .font(.headline)
                .padding([.horizontal, .top], 20)
            Form {
                archiveSection
                if session.destinationName != nil, session.newItems != nil {
                    Section {
                        Picker("Folders", selection: $session.pattern) {
                            Text(ArchivePattern.noFolders.title).tag(ArchivePattern.noFolders)
                            Divider()
                            ForEach(ArchivePattern.allCases.filter { $0 != .noFolders }, id: \.self) { Text($0.title) }
                        }
                        if session.pattern != .noFolders {
                            Picker("Group", selection: $session.grouping) {
                                ForEach(ArchiveGrouping.allCases, id: \.self) { Text($0.title) }
                            }
                        }
                        if session.canRemoveOriginals {
                            Picker("Photos", selection: $session.removesOriginals) {
                                Text("Copy").tag(false)
                                Text("Move").tag(true)
                            }
                            .segmentedPicker()
                            if session.removesOriginals {
                                Text("Originals go to the Trash after each copy is checked.")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    if session.pattern != .noFolders, !session.rows.isEmpty { folders }
                }
            }
            .formStyle(.grouped)
            .frame(maxHeight: 600)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { library.endArchiving() }
                    .keyboardShortcut(.cancelAction)
                Button(session.confirmTitle) { library.fileToArchive() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!session.isReady)
            }
            .padding(20)
        }
    }

    private var archiveSection: some View {
        Section {
            // The folder's name as text and the button beside it, so the button's title isn't read as the pick.
            LabeledContent("Location") {
                HStack(spacing: 8) {
                    Text(session.destinationName ?? "None")
                        .foregroundStyle(session.destinationName == nil ? .secondary : .primary)
                    Button(session.destinationName == nil ? "Choose…" : "Change…") { isChoosingArchive = true }
                }
            }
            if let refusal = session.refusal {
                note(refusal)
            } else if session.check == .unavailable, let name = session.destinationName {
                note("“\(name)” isn’t available. Connect the drive or server it’s on.")
            } else if let detection = session.detectionText {
                Text(detection).foregroundStyle(.secondary)
            }
            if session.isChecking {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Checking the archive…").foregroundStyle(.secondary)
                }
            } else if let count = session.countText {
                Text(count).foregroundStyle(.secondary)
            }
        }
    }

    /// One line per folder, read as the folder it makes: the date path, then the name typed after it.
    /// Ticked rows are merged into one folder.
    private var folders: some View {
        Section {
            ForEach($session.rows) { $row in
                HStack(spacing: 8) {
                    if session.rows.count > 1 {
                        Toggle("Merge", isOn: Binding(
                            get: { session.markedRows.contains(row.id) },
                            set: { if $0 { session.markedRows.insert(row.id) } else { session.markedRows.remove(row.id) } }))
                            .toggleStyle(.checkbox)
                            .labelsHidden()
                    }
                    if session.pattern.hasName {
                        Text(session.datePathText(of: row))
                            .monospacedDigit()
                        TextField("Name", text: $row.name, prompt: Text("Name"))
                            .textFieldStyle(.roundedBorder)
                            .labelsHidden()
                    } else {
                        Text(session.pathText(of: row))
                            .monospacedDigit()
                        Spacer()
                    }
                    // A fixed width, so the name fields line up.
                    Text(session.countText(of: row))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(width: 120, alignment: .trailing)
                }
                .help(session.datesText(of: row))
            }
        } header: {
            Text(session.rows.count == 1 ? "1 Folder" : "\(session.rows.count) Folders")
        } footer: {
            if session.rows.count > 1 {
                HStack(alignment: .firstTextBaseline) {
                    Text("Tick two or more folders to merge them into one.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Merge Folders") { session.merge(session.markedRows) }
                        .disabled(session.markedRows.count < 2)
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Filing

    private func filing(_ fraction: Double) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(session.removesOriginals ? "Moving Photos to “\(session.destinationName ?? "")”"
                                          : "Copying Photos to “\(session.destinationName ?? "")”")
                .font(.headline)
            ProgressView(value: fraction)
                .progressViewStyle(.linear)
            Text("Each file is read back and compared before anything else happens to it.")
                .foregroundStyle(.secondary)
        }
        .padding(20)
    }

    // MARK: Done

    /// What was filed and where, as the confirm view showed the folders, and why any photo stayed.
    private func done(_ result: ArchiveFiler.Result) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Image(systemName: result.left.isEmpty ? "checkmark.circle" : "exclamationmark.triangle")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 4)
                    .accessibilityHidden(true)
                Text(session.title(of: result))
                    .font(.title2.weight(.semibold))
                Text(session.subtitle(of: result))
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding([.horizontal, .top], 20)
            let folders = session.filedFolders(of: result)
            let stayed = Self.reasons.compactMap { reason, title in
                let names = result.left.filter { $0.reason == reason }.map(\.item.name)
                return names.isEmpty ? nil : (title: title(names.count), names: names)
            }
            if !folders.isEmpty || !stayed.isEmpty {
                Form {
                    if !folders.isEmpty {
                        Section(folders.count == 1 ? "1 Folder" : "\(folders.count) Folders") {
                            ForEach(folders, id: \.path) { folder in
                                LabeledContent {
                                    Text(folder.count == 1 ? "1 photo" : "\(folder.count) photos")
                                } label: {
                                    Text(folder.path)
                                        .monospacedDigit()
                                }
                            }
                        }
                    }
                    ForEach(stayed, id: \.title) { group in
                        Section {
                            ForEach(group.names, id: \.self) { Text($0) }
                        } header: {
                            Text(group.title)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .formStyle(.grouped)
                .frame(maxHeight: 420)
                .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if !folders.isEmpty {
                    Button("Show in Finder") { library.showInFinder(session.filedFolderURLs(of: result)) }
                }
                Spacer()
                Button("Done") { library.endArchiving() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(20)
        }
    }

    private static let reasons: [(reason: ArchiveFiler.Reason, title: (Int) -> String)] = [
        (.nameTaken, { $0 == 1 ? "1 photo stayed because a different file with its name is in the archive:"
                               : "\($0) photos stayed because different files with their names are in the archive:" }),
        (.notDownloaded, { $0 == 1 ? "1 photo stayed because it couldn’t be downloaded from iCloud:"
                                   : "\($0) photos stayed because they couldn’t be downloaded from iCloud:" }),
        (.notCopied, { $0 == 1 ? "1 photo stayed because it couldn’t be copied and verified:"
                               : "\($0) photos stayed because they couldn’t be copied and verified:" }),
        (.notTrashed, { $0 == 1 ? "1 photo was copied, but its original couldn’t be moved to the Trash:"
                                : "\($0) photos were copied, but their originals couldn’t be moved to the Trash:" }),
    ]
}
