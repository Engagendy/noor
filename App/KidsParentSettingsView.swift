import CoreTransferable
import DesignSystem
import SwiftUI
import UniformTypeIdentifiers

/// The grown-up side of kids mode: the parent PIN, the children, and the
/// backup file. Reached from Settings › Kids mode (kids mode off), and from
/// the kids settings sheet behind the gate.
struct KidsParentSettingsView: View {
    /// Observed so the lists redraw whenever the roster, the active child or
    /// the PIN changes — including from iCloud or an import.
    @AppStorage(KidsMode.profilesKey) private var profilesRaw = ""
    @AppStorage(KidsMode.activeProfileKey) private var activeRaw = ""
    @AppStorage(KidsPin.hashKey) private var pinHashMirror = ""
    @Environment(\.locale) private var locale

    @State private var pinMode: KidsPinSetupSheet.Mode?
    @State private var editor: KidsProfileEditor.Target?
    @State private var pendingDelete: KidsProfile?
    @State private var lastChildToRename: KidsProfile?
    @State private var showImporter = false
    @State private var importMessage: Text?
    @State private var pendingPinHash: String?
    @State private var showPinChoice = false

    private var roster: KidsRoster {
        _ = profilesRaw; _ = activeRaw
        return KidsMode.roster()
    }
    private var hasPin: Bool {
        _ = pinHashMirror
        return KidsPin.isSet()
    }
    private var isArabicUI: Bool { locale.language.languageCode?.identifier == "ar" }

    var body: some View {
        Form {
            pinSection
            childrenSection
            backupSection
        }
        .scrollContentBackground(.hidden)
        .background(NoorColor.bgPrimary)
        .navigationTitle(Text("Kids mode"))
        .sheet(item: $pinMode) { mode in
            KidsPinSetupSheet(mode: mode, onFinish: { pinMode = nil })
                .environment(\.locale, locale)
                .noorInterfaceDirection()
        }
        .sheet(item: $editor) { target in
            KidsProfileEditor(target: target, onDone: { editor = nil })
                .environment(\.locale, locale)
                .noorInterfaceDirection()
        }
        .confirmationDialog(
            Text("Delete this child?"),
            isPresented: Binding(get: { pendingDelete != nil },
                                 set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { profile in
            Button(role: .destructive) {
                KidsMode.updateRoster { $0.delete(id: profile.id) }
            } label: {
                Text("Delete")
            }
            Button(role: .cancel) {} label: { Text("Cancel") }
        } message: { profile in
            Text("\(profile.name)’s stars will be removed from this device and from iCloud.")
        }
        .alert(
            Text("There is always at least one child"),
            isPresented: Binding(get: { lastChildToRename != nil },
                                 set: { if !$0 { lastChildToRename = nil } }),
            presenting: lastChildToRename
        ) { profile in
            Button {
                editor = .edit(profile.id)
            } label: { Text("Rename") }
            Button(role: .cancel) {} label: { Text("Cancel") }
        } message: { _ in
            Text("You can rename this child instead.")
        }
        .alert(
            Text("Kids backup"),
            isPresented: Binding(get: { importMessage != nil },
                                 set: { if !$0 { importMessage = nil } })
        ) {
            // The PIN question waits until this alert is gone: two
            // presentations at once would drop one of them.
            Button(role: .cancel) { showPinChoice = pendingPinHash != nil } label: { Text("OK") }
        } message: {
            importMessage ?? Text(verbatim: "")
        }
        .confirmationDialog(
            Text("Use the parent PIN from the file?"),
            isPresented: $showPinChoice,
            titleVisibility: .visible
        ) {
            Button {
                if let hash = pendingPinHash { KidsPin.store(hash) }
                pendingPinHash = nil
            } label: { Text("Use the file’s PIN") }
            Button(role: .cancel) { pendingPinHash = nil } label: { Text("Keep the current PIN") }
        } message: {
            Text("The backup has a different parent PIN from the one on this device.")
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
            handleImport(result)
        }
    }

    // MARK: Parent PIN

    private var pinSection: some View {
        Section {
            if hasPin {
                Button { pinMode = .change } label: { Text("Change PIN") }
                    .frame(minHeight: NoorMetrics.minTapTarget)
                Button(role: .destructive) { pinMode = .remove } label: { Text("Remove PIN") }
                    .frame(minHeight: NoorMetrics.minTapTarget)
            } else {
                Button { pinMode = .set } label: { Text("Set a PIN") }
                    .frame(minHeight: NoorMetrics.minTapTarget)
            }
        } header: {
            Text("Parent PIN")
        } footer: {
            hasPin
                ? Text("Leaving kids mode asks for this PIN.")
                : Text("Without a PIN, leaving kids mode asks a simple sum instead.")
        }
    }

    // MARK: Children

    private var childrenSection: some View {
        let roster = roster
        return Section {
            ForEach(roster.profiles) { profile in
                KidsChildRow(profile: profile,
                             isActive: profile.id == roster.activeId,
                             isArabicUI: isArabicUI,
                             onActivate: { KidsMode.updateRoster { $0.activate(id: profile.id) } },
                             onEdit: { editor = .edit(profile.id) })
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) { requestDelete(profile) } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        Button { editor = .edit(profile.id) } label: {
                            Label("Edit", systemImage: "pencil")
                        }
                    }
                    .contextMenu {
                        Button { editor = .edit(profile.id) } label: {
                            Label("Edit", systemImage: "pencil")
                        }
                        Button(role: .destructive) { requestDelete(profile) } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                NavigationLink {
                    KidsProgressView(childId: profile.id)
                } label: {
                    KidsProgressLinkLabel(profile: profile, isArabicUI: isArabicUI)
                }
            }
            Button { editor = .add } label: {
                Label("Add a child", systemImage: "plus")
            }
            .frame(minHeight: NoorMetrics.minTapTarget)
        } header: {
            Text("Children")
        } footer: {
            Text("Each child has their own age, stars and listening choice. Tap a child to make them active, or open Progress to see their surahs, your notes and what they have recited to you.")
        }
    }

    private func requestDelete(_ profile: KidsProfile) {
        if roster.profiles.count > 1 {
            pendingDelete = profile
        } else {
            lastChildToRename = profile
        }
    }

    // MARK: Backup

    private var backupSection: some View {
        Section {
            ShareLink(item: KidsBackupFile(),
                      preview: SharePreview(Text("Noor kids backup"))) {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .frame(minHeight: NoorMetrics.minTapTarget)
            Button { showImporter = true } label: {
                Label("Import", systemImage: "square.and.arrow.down")
            }
            .frame(minHeight: NoorMetrics.minTapTarget)
        } header: {
            Text("Backup")
        } footer: {
            Text("Children and stars also follow your iCloud account. The export file is plain, unencrypted text, so keep it somewhere safe.")
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            importMessage = Text("This file could not be read.")
            return
        }
        switch KidsBackup.parse(data) {
        case .failure(.unsupportedVersion):
            importMessage = Text("This backup was made by a newer version of Noor.")
        case .failure:
            importMessage = Text("This file is not a Noor kids backup.")
        case .success(let backup):
            KidsMode.updateRoster { roster in
                roster = roster.mergingImported(
                    backup.profiles,
                    activeId: backup.activeProfile.isEmpty ? nil : backup.activeProfile)
            }
            importMessage = Text("Imported \(backup.profiles.count) children.")
            let current = KidsPin.storedHash()
            // Never replace (or add) a PIN silently: always ask first.
            if !backup.pinHash.isEmpty, backup.pinHash != current {
                pendingPinHash = backup.pinHash
            }
        }
    }
}

/// `noor-kids-<date>.json`, written when the share sheet asks for it.
struct KidsBackupFile: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .json) { _ in
            SentTransferredFile(try KidsBackup.writeTemporaryFile())
        }
    }
}

// MARK: - Child row

struct KidsChildRow: View {
    let profile: KidsProfile
    let isActive: Bool
    let isArabicUI: Bool
    let onActivate: () -> Void
    let onEdit: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onActivate) {
                HStack(spacing: 12) {
                    Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundStyle(isActive ? NoorColor.accentPrimary : NoorColor.inkSecondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: profile.name)
                            .font(.noorScaled(17, weight: isActive ? .semibold : .regular))
                            .foregroundStyle(NoorColor.inkPrimary)
                        HStack(spacing: 10) {
                            Text("Age \(profile.age)")
                            HStack(spacing: 4) {
                                EightPointStar()
                                    .fill(NoorColor.accentGold)
                                    .frame(width: 12, height: 12)
                                Text(verbatim: isArabicUI
                                     ? profile.totalStars.arabicIndic
                                     : String(profile.totalStars))
                            }
                        }
                        .font(NoorFont.caption)
                        .foregroundStyle(NoorColor.inkSecondary)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: NoorMetrics.minTapTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: profile.name))
            .accessibilityValue(Text("Age \(profile.age), \(profile.totalStars) stars"))
            .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)

            Button(action: onEdit) {
                Image(systemName: "pencil")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(NoorColor.accentPrimary)
                    .frame(width: NoorMetrics.minTapTarget, height: NoorMetrics.minTapTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("Edit"))
        }
    }
}

// MARK: - Progress link

/// "Progress" under each child, with the two numbers a parent looks for.
struct KidsProgressLinkLabel: View {
    let profile: KidsProfile
    let isArabicUI: Bool

    var body: some View {
        let summary = profile.progressSummary
        HStack(spacing: 10) {
            Image(systemName: "chart.bar.doc.horizontal")
                .foregroundStyle(NoorColor.accentPrimary)
                .accessibilityHidden(true)
            Text("Progress")
                .foregroundStyle(NoorColor.inkPrimary)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                Text("Memorized: \(number(summary.memorized.count))")
                if summary.openNotes > 0 {
                    Text("Open notes: \(number(summary.openNotes))")
                }
            }
            .font(NoorFont.caption)
            .foregroundStyle(NoorColor.inkSecondary)
        }
        .padding(.leading, 34)
        .frame(minHeight: NoorMetrics.minTapTarget)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Progress"))
        .accessibilityValue(Text(verbatim: profile.name) + Text(verbatim: ", ")
            + Text("Memorized: \(summary.memorized.count)") + Text(verbatim: ", ")
            + Text("Open notes: \(summary.openNotes)"))
    }

    private func number(_ value: Int) -> String {
        isArabicUI ? value.arabicIndic : String(value)
    }
}

// MARK: - Add / edit a child

struct KidsProfileEditor: View {
    enum Target: Identifiable, Hashable {
        case add
        case edit(String)
        var id: String {
            switch self {
            case .add: "add"
            case .edit(let id): id
            }
        }
    }

    let target: Target
    let onDone: () -> Void

    @State private var name: String
    @State private var age: Int
    @State private var showNotesToChild: Bool
    @State private var confirmDelete = false
    @Environment(\.locale) private var locale

    private var isArabicUI: Bool { locale.language.languageCode?.identifier == "ar" }
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 5)

    init(target: Target, onDone: @escaping () -> Void) {
        self.target = target
        self.onDone = onDone
        if case .edit(let id) = target, let profile = KidsMode.roster().profile(id: id) {
            _name = State(initialValue: profile.name)
            _age = State(initialValue: profile.age)
            _showNotesToChild = State(initialValue: profile.showNotesToChild)
        } else {
            _name = State(initialValue: "")
            _age = State(initialValue: KidsMode.defaultAge)
            _showNotesToChild = State(initialValue: false)
        }
    }

    private var canSave: Bool { KidsRoster.sanitizedName(name) != nil }
    private var canDelete: Bool {
        guard case .edit = target else { return false }
        return KidsMode.roster().profiles.count > 1
    }

    var body: some View {
        VStack(spacing: 20) {
            (target == .add ? Text("Add a child") : Text("Edit child"))
                .font(NoorFont.screenTitle)
                .foregroundStyle(NoorColor.inkPrimary)
                .padding(.top, 24)

            VStack(alignment: .leading, spacing: 8) {
                Text("Name")
                    .font(NoorFont.sectionHeader)
                    .foregroundStyle(NoorColor.accentPrimary)
                TextField(text: $name) { Text("Name") }
                    .textFieldStyle(.plain)
                    .font(.noorScaled(19))
                    .padding(.horizontal, 14)
                    .frame(minHeight: 50)
                    .background(RoundedRectangle(cornerRadius: 12).fill(NoorColor.bgElevated))
                    .onChange(of: name) { _, value in
                        if value.count > KidsRoster.maxNameLength {
                            name = String(value.prefix(KidsRoster.maxNameLength))
                        }
                    }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Age")
                    .font(NoorFont.sectionHeader)
                    .foregroundStyle(NoorColor.accentPrimary)
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(Array(KidsMode.ageRange), id: \.self) { value in
                        ageChip(value)
                    }
                }
            }

            Toggle(isOn: $showNotesToChild) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Show notes to child")
                        .font(.noorScaled(17))
                        .foregroundStyle(NoorColor.inkPrimary)
                    Text("A small dot marks ayat with an open note. The note itself stays with you.")
                        .font(NoorFont.caption)
                        .foregroundStyle(NoorColor.inkSecondary)
                }
            }
            .tint(NoorColor.accentPrimary)
            .frame(minHeight: NoorMetrics.minTapTarget)

            Spacer(minLength: 0)

            VStack(spacing: 10) {
                Button(action: save) {
                    Text("Save")
                        .font(.noorScaled(18, weight: .semibold))
                        .foregroundStyle(NoorColor.bgPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 54)
                        .background(Capsule().fill(NoorColor.accentPrimary.opacity(canSave ? 1 : 0.4)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!canSave)

                if case .edit = target {
                    if canDelete {
                        Button(role: .destructive) { confirmDelete = true } label: {
                            Text("Delete child")
                                .font(.noorScaled(17))
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: NoorMetrics.minTapTarget)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.red)
                    } else {
                        Text("The only child cannot be removed. You can rename them instead.")
                            .font(NoorFont.caption)
                            .foregroundStyle(NoorColor.inkSecondary)
                            .multilineTextAlignment(.center)
                    }
                }

                Button(action: onDone) {
                    Text("Cancel")
                        .font(.noorScaled(17))
                        .foregroundStyle(NoorColor.inkSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: NoorMetrics.minTapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.bottom, 20)
        }
        .padding(.horizontal, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NoorColor.bgPrimary)
        .confirmationDialog(Text("Delete this child?"), isPresented: $confirmDelete,
                            titleVisibility: .visible) {
            Button(role: .destructive) {
                if case .edit(let id) = target {
                    KidsMode.updateRoster { $0.delete(id: id) }
                }
                onDone()
            } label: { Text("Delete") }
            Button(role: .cancel) {} label: { Text("Cancel") }
        }
    }

    private func ageChip(_ value: Int) -> some View {
        let selected = value == age
        return Button { age = value } label: {
            Text(verbatim: isArabicUI ? value.arabicIndic : String(value))
                .font(.noorScaled(20, weight: .semibold).monospacedDigit())
                .foregroundStyle(selected ? NoorColor.bgPrimary : NoorColor.inkPrimary)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(RoundedRectangle(cornerRadius: 14)
                    .fill(selected ? NoorColor.accentPrimary : NoorColor.bgElevated))
                .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Age \(value)"))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private func save() {
        switch target {
        case .add:
            KidsMode.updateRoster { roster in
                guard let added = roster.add(name: name, age: age) else { return }
                roster.update(id: added.id) { $0.showNotesToChild = showNotesToChild }
            }
        case .edit(let id):
            KidsMode.updateRoster { roster in
                roster.rename(id: id, to: name)
                roster.setAge(id: id, age: age)
                roster.update(id: id) { $0.showNotesToChild = showNotesToChild }
            }
        }
        onDone()
    }
}

// MARK: - Child switcher (inside kids mode, no gate)

/// Siblings swap who is reading. Only switches — adding, renaming and
/// deleting stay on the grown-up side.
struct KidsChildSwitcher: View {
    /// True for the full-screen "Who is reading?" shown on ENTERING kids
    /// mode (RootView): no Done button — the child taps their own name,
    /// the active one included, to go in.
    var isEntry: Bool = false
    let onDone: () -> Void

    @AppStorage(KidsMode.profilesKey) private var profilesRaw = ""
    @AppStorage(KidsMode.activeProfileKey) private var activeRaw = ""
    @Environment(\.locale) private var locale

    private var roster: KidsRoster {
        _ = profilesRaw; _ = activeRaw
        return KidsMode.roster()
    }
    private var isArabicUI: Bool { locale.language.languageCode?.identifier == "ar" }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Who is reading?")
                    .font(NoorFont.screenTitle)
                    .foregroundStyle(NoorColor.inkPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if !isEntry {
                    Button(action: onDone) {
                        Text("Done")
                            .font(.noorScaled(17, weight: .semibold))
                            .foregroundStyle(NoorColor.accentPrimary)
                            .frame(minWidth: NoorMetrics.minTapTarget,
                                   minHeight: NoorMetrics.minTapTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, isEntry ? 40 : 18)
            if isEntry {
                Text("Tap your name to start.")
                    .font(NoorFont.body)
                    .foregroundStyle(NoorColor.inkSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
            }

            ScrollView {
                VStack(spacing: 12) {
                    ForEach(roster.profiles) { profile in
                        childCard(profile, active: profile.id == roster.activeId)
                    }
                }
                .padding(20)
            }
        }
        .background(NoorColor.bgPrimary)
    }

    private func childCard(_ profile: KidsProfile, active: Bool) -> some View {
        Button {
            KidsMode.updateRoster { $0.activate(id: profile.id) }
            onDone()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(active ? NoorColor.bgPrimary : NoorColor.accentPrimary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: profile.name)
                        .font(.noorScaled(21, weight: .semibold))
                        .foregroundStyle(active ? NoorColor.bgPrimary : NoorColor.inkPrimary)
                        .lineLimit(1)
                    Text("Age \(profile.age)")
                        .font(.noorScaled(15))
                        .foregroundStyle(active ? NoorColor.bgPrimary.opacity(0.85)
                                                : NoorColor.inkSecondary)
                }
                Spacer(minLength: 0)
                if active {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(NoorColor.bgPrimary)
                }
                HStack(spacing: 6) {
                    EightPointStar()
                        .fill(NoorColor.accentGold)
                        .frame(width: 18, height: 18)
                    Text(verbatim: isArabicUI ? profile.totalStars.arabicIndic : String(profile.totalStars))
                        .font(.noorScaled(18, weight: .semibold))
                        .foregroundStyle(active ? NoorColor.bgPrimary : NoorColor.inkPrimary)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            .frame(minHeight: isEntry ? 80 : 68)
            .background(RoundedRectangle(cornerRadius: 20)
                .fill(active ? NoorColor.accentPrimary : NoorColor.bgElevated))
            .contentShape(RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: profile.name))
        .accessibilityValue(Text("Age \(profile.age), \(profile.totalStars) stars"))
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
    }
}

#Preview("Children — EN LTR") {
    NavigationStack { KidsParentSettingsView() }
        .environment(\.locale, Locale(identifier: "en"))
        .environment(\.layoutDirection, .leftToRight)
}

#Preview("Children — AR RTL") {
    NavigationStack { KidsParentSettingsView() }
        .environment(\.locale, Locale(identifier: "ar"))
        .environment(\.layoutDirection, .rightToLeft)
}

#Preview("Child picker on entry — EN LTR") {
    KidsChildSwitcher(isEntry: true, onDone: {})
        .environment(\.locale, Locale(identifier: "en"))
        .environment(\.layoutDirection, .leftToRight)
}

#Preview("Child picker on entry — AR RTL") {
    KidsChildSwitcher(isEntry: true, onDone: {})
        .environment(\.locale, Locale(identifier: "ar"))
        .environment(\.layoutDirection, .rightToLeft)
}

#Preview("Child switcher — AR RTL") {
    KidsChildSwitcher(onDone: {})
        .environment(\.locale, Locale(identifier: "ar"))
        .environment(\.layoutDirection, .rightToLeft)
}
