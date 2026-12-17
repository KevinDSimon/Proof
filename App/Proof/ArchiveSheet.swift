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
        .frame(width: 480)
        .interactiveDismissDisabled(isFiling)
        .fileImporter(isPresented: $isChoosingArchive, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url): library.chooseArchive(url)
            case .failure(let error): library.errorMessage = error.localizedDescription
            }
        }
        .fileDialogDefaultDirectory(session.suggestedDirectory)
        .fileDialogMessage(Text("Choose the archive’s top folder, the one that holds its year folders."))
        .fileDialogConfirmationLabel(Text("Choose"))
    }

    private var isFiling: Bool {
        if case .filing = session.phase { true } else { false }
    }

    // MARK: Confirming

    private var confirming: some View {
        VStack(spacing: 0) {
            Text(session.photoCount == 1 ? "File 1 Photo to Archive" : "File \(session.photoCount) Photos to Archive")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding([.horizontal, .top], 20)
            Form {
                archiveSection
                if session.destinationName != nil, session.newItems != nil {
                    Section {
                        Picker("Folders", selection: $session.pattern) {
                            ForEach(ArchivePattern.allCases, id: \.self) { Text($0.title) }
                        }
                        Picker("Group", selection: $session.grouping) {
                            ForEach(ArchiveGrouping.allCases, id: \.self) { Text($0.title) }
                        }
                        if session.canRemoveOriginals {
                            Picker("After Copying", selection: $session.removesOriginals) {
                                Text("Keep Originals").tag(false)
                                Text("Move Originals to Trash").tag(true)
                            }
                        }
                    }
                    if !session.rows.isEmpty { groupsSection }
                }
            }
            .formStyle(.grouped)
            .frame(maxHeight: 560)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { library.endArchiving() }
                    .keyboardShortcut(.cancelAction)
                Button(session.confirmTitle) { library.fileToArchive() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!session.isReady)
            }
            .padding([.horizontal, .bottom], 20)
        }
    }

    private var archiveSection: some View {
        Section {
            LabeledContent("Archive") {
                Button(session.destinationName.map { "\($0)" } ?? "Choose Folder…") { isChoosingArchive = true }
            }
            if let refusal = session.refusal {
                note(refusal)
            } else if session.check == .unavailable, let name = session.destinationName {
                note("“\(name)” isn’t available. Connect the drive or server it’s on.")
            } else if case .notTopOfArchive(let parent)? = session.check, let name = session.destinationName {
                note(parent.map { "“\(name)” doesn’t look like the top of an archive. Its year folders may be in “\($0.lastPathComponent)”." }
                     ?? "“\(name)” has no dated folders, so it doesn’t look like the top of an archive.")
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

    private var groupsSection: some View {
        Section {
            ForEach($session.rows) { $row in
                HStack(alignment: .firstTextBaseline) {
                    if session.rows.count > 1 {
                        Toggle("Merge", isOn: Binding(
                            get: { session.markedRows.contains(row.id) },
                            set: { if $0 { session.markedRows.insert(row.id) } else { session.markedRows.remove(row.id) } }))
                            .toggleStyle(.checkbox)
                            .labelsHidden()
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(session.datesText(of: row))
                        if session.pattern.hasName {
                            TextField("Name", text: $row.name, prompt: Text("Name"))
                                .textFieldStyle(.roundedBorder)
                                .labelsHidden()
                        }
                        Text(session.pathText(of: row) + (session.isExisting(row) ? " (existing folder)" : ""))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text(session.rows.count == 1 ? "1 Folder" : "\(session.rows.count) Folders")
        } footer: {
            if session.rows.count > 1 {
                HStack {
                    Spacer()
                    Button("Merge into One Folder") { session.merge(session.markedRows) }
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

    private func done(_ result: ArchiveFiler.Result) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(session.summary(of: result),
                  systemImage: result.left.isEmpty ? "checkmark.circle" : "exclamationmark.triangle")
                .font(.headline)
            ForEach(Self.reasons, id: \.reason) { reason, title in
                let names = result.left.filter { $0.reason == reason }.map(\.item.name)
                if !names.isEmpty { list(title(names.count), names) }
            }
            HStack {
                Spacer()
                Button("Done") { library.endArchiving() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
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

    private func list(_ title: String, _ names: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(names, id: \.self) { Text($0).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 100)
        }
    }
}
