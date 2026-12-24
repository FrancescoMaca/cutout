import SwiftUI
import AppKit

enum VaultFilter: String, CaseIterable, Identifiable {
    case all = "All Items"
    case logins = "Logins"
    case notes = "Secure Notes"

    var id: String { rawValue }

    var shortTitle: String {
        switch self {
        case .all: return "All"
        case .logins: return "Logins"
        case .notes: return "Notes"
        }
    }

    var symbol: String {
        switch self {
        case .all: return "square.stack.3d.up.fill"
        case .logins: return "key.fill"
        case .notes: return "note.text"
        }
    }

    func includes(_ item: VaultItem) -> Bool {
        switch self {
        case .all: return true
        case .logins: return item.kind == .login
        case .notes: return item.kind == .note
        }
    }
}

private enum VaultPage {
    case item, generator, access
}

/// The unlocked vault. Everything here is thrown away on locking, so nothing stays revealed or half-typed.
struct VaultBrowserPane: View {
    @ObservedObject var manager: VaultManager
    @ObservedObject var layout: VaultPageState
    @State private var query = ""
    @State private var filter = VaultFilter.all
    @State private var selection: VaultItem.ID?
    @State private var page = VaultPage.item
    /// The item being added or edited.
    @State private var draft: VaultItem?
    @State private var notice: (text: String, isError: Bool)?
    @FocusState private var searchFocused: Bool

    private var popped: Bool { layout.poppedOut }

    private var results: [VaultItem] {
        manager.items.filter { filter.includes($0) && $0.matches(query) }
    }

    private var shown: VaultItem? {
        manager.items.first { $0.id == selection } ?? results.first
    }

    var body: some View {
        VStack(spacing: 10) {
            topBar
            HStack(alignment: .top, spacing: 10) {
                if popped {
                    sidebar
                        .frame(width: 160)
                        .transition(.opacity)
                }
                if page == .item || draft != nil {
                    listColumn
                        .frame(width: popped ? 200 : 214)
                }
                detailPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity)
        }
        .onChange(of: searchFocused) { _, focused in
            if focused { layout.host.holdIslandOpen() }
        }
        .onChange(of: query) { _, _ in manager.noteActivity() }
        .onDisappear { layout.host.releaseIslandHold() }
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.white.opacity(0.45))
                TextField("Search", text: $query)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    .focused($searchFocused)
            }
            .font(.system(size: 12.5, weight: .medium))
            .padding(.horizontal, 11)
            .frame(height: 30)
            .background(.white.opacity(0.08), in: Capsule())

            if !popped {
                HStack(spacing: 4) {
                    ForEach(VaultFilter.allCases) { option in
                        PanelChip(title: option.shortTitle, isSelected: filter == option) {
                            filter = option
                            page = .item
                        }
                    }
                }
            }

            Menu {
                Button("New Login", systemImage: "key.fill") { startEditing(VaultItem(kind: .login)) }
                Button("New Secure Note", systemImage: "note.text") { startEditing(VaultItem(kind: .note)) }
            } label: {
                barIcon("plus")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Add an item")
            .accessibilityLabel("Add an item")

            barButton(popped ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                      popped ? "Fold back into the island" : "Pop out") {
                layout.setPoppedOut(!popped)
            }
            barButton("lock.fill", "Lock") { manager.lock() }
        }
    }

    private func barIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white.opacity(0.8))
            .frame(width: 30, height: 30)
            .background(.white.opacity(0.08), in: Circle())
    }

    private func barButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { barIcon(symbol) }
            .buttonStyle(IslandControlButtonStyle(hoverScale: 1.06, hoverBackgroundOpacity: 0))
            .help(label)
            .accessibilityLabel(label)
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(VaultFilter.allCases) { option in
                sidebarRow(option.symbol, option.rawValue,
                           count: manager.items.filter(option.includes).count,
                           selected: filter == option && page == .item && draft == nil) {
                    filter = option
                    page = .item
                    draft = nil
                }
            }
            Spacer(minLength: 6)
            Rectangle().fill(VaultStyle.line).frame(height: 1).padding(.horizontal, 4)
            sidebarRow("dice.fill", "Generator", selected: page == .generator && draft == nil) {
                page = .generator
                draft = nil
            }
            sidebarRow("touchid", "Ways to Unlock", selected: page == .access && draft == nil) {
                page = .access
                draft = nil
            }
            sidebarRow("square.and.arrow.up", "Export Backup…", selected: false, action: exportBackup)
        }
        .padding(7)
        .frame(maxHeight: .infinity)
        .background(VaultStyle.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func sidebarRow(_ symbol: String, _ title: String, count: Int? = nil, selected: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(selected ? .white : VaultStyle.accent)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 2)
                if let count {
                    Text("\(count)")
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(selected ? 0.8 : 0.4))
                }
            }
            .foregroundStyle(.white.opacity(selected ? 1 : 0.8))
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(selected ? VaultStyle.accent : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: List

    private var listColumn: some View {
        Group {
            if results.isEmpty {
                PanelEmptyState(symbolName: manager.items.isEmpty ? "key" : "magnifyingglass",
                                title: manager.items.isEmpty ? "Nothing saved yet" : "No matches",
                                detail: manager.items.isEmpty ? "Add a login with the + button." : "")
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 2) {
                        ForEach(results) { item in
                            listRow(item)
                        }
                    }
                    .padding(6)
                }
            }
        }
        .frame(maxHeight: .infinity)
        .background(VaultStyle.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .opacity(draft == nil ? 1 : 0.5)
        .allowsHitTesting(draft == nil)
    }

    private func listRow(_ item: VaultItem) -> some View {
        let selected = page == .item && shown?.id == item.id
        return Button {
            selection = item.id
            page = .item
            manager.noteActivity()
        } label: {
            HStack(spacing: 9) {
                VaultItemTile(item: item, size: 28, onAccent: selected)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.displayTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    Text(item.kind == .login ? item.username : "Secure Note")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(selected ? 0.8 : 0.45))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .frame(height: 42)
            .background(selected ? VaultStyle.accent : .clear,
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Details

    private var detailPane: some View {
        Group {
            if let editing = draft {
                VaultEditorPane(original: editing,
                                isNew: !manager.items.contains { $0.id == editing.id },
                                save: save, cancel: { draft = nil })
                    .id(editing.id)
            } else {
                switch page {
                case .generator:
                    pageScroll { PasswordGeneratorView() }
                case .access:
                    pageScroll {
                        VaultAccessView(manager: manager, done: { page = .item })
                    }
                case .item:
                    if let item = shown {
                        VaultItemDetail(manager: manager, item: item,
                                        edit: { startEditing(item) },
                                        delete: { delete(item) },
                                        notify: { notice = ($0, false) })
                            // A new identity per item, so nothing stays revealed from the last one.
                            .id(item.id)
                    } else {
                        PanelEmptyState(symbolName: "lock.open",
                                        title: manager.items.isEmpty ? "Your vault is empty" : "Select an item")
                    }
                }
            }
        }
        .background(VaultStyle.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(alignment: .bottom) {
            if let notice {
                Label(notice.text, systemImage: notice.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 26)
                    .background(notice.isError ? Color.red.opacity(0.85) : Color.green.opacity(0.75), in: Capsule())
                    .padding(.bottom, 10)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: notice.text) {
                        try? await Task.sleep(for: .seconds(2.2))
                        withAnimation { self.notice = nil }
                    }
            }
        }
        .animation(.easeOut(duration: 0.2), value: notice?.text)
    }

    private func pageScroll<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView(showsIndicators: false) {
            content()
                .frame(maxWidth: .infinity)
        }
    }

    // MARK: Actions

    private func startEditing(_ item: VaultItem) {
        page = .item
        layout.setPoppedOut(true)
        draft = item
    }

    private func save(_ item: VaultItem) -> String? {
        do {
            try manager.save(item)
            draft = nil
            selection = item.id
            filter = .all
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func delete(_ item: VaultItem) {
        do {
            try manager.delete(item.id)
            selection = nil
        } catch {
            notice = (error.localizedDescription, true)
        }
    }

    private func exportBackup() {
        guard let url = VaultPanels.chooseBackupDestination() else { return }
        do {
            try manager.exportBackup(to: url)
            notice = ("Backup saved", false)
        } catch {
            notice = (error.localizedDescription, true)
        }
    }
}

/// A square app-style icon: the first letter of a login, or a note.
struct VaultItemTile: View {
    let item: VaultItem
    var size: CGFloat = 28
    var onAccent = false

    private var letter: String? {
        guard item.kind == .login, let first = item.displayTitle.first, first.isLetter || first.isNumber else { return nil }
        return String(first).uppercased()
    }

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
            .fill(onAccent ? AnyShapeStyle(Color.white.opacity(0.25)) : AnyShapeStyle(tileFill))
            .frame(width: size, height: size)
            .overlay {
                if let letter {
                    Text(letter)
                        .font(.system(size: size * 0.48, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                } else {
                    Image(systemName: item.kind == .login ? "key.fill" : "note.text")
                        .font(.system(size: size * 0.42, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .accessibilityHidden(true)
    }

    private var tileFill: some ShapeStyle {
        // A steady hue per title, kept inside the warm family of the vault's accent.
        let hash = item.displayTitle.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        let hue = 0.02 + Double(hash % 100) / 100 * 0.13
        return Color(hue: hue, saturation: item.kind == .login ? 0.62 : 0.0, brightness: item.kind == .login ? 0.85 : 0.4).gradient
    }
}

// MARK: - Details

/// One saved item. Passwords and notes stay hidden until asked for.
private struct VaultItemDetail: View {
    let manager: VaultManager
    let item: VaultItem
    let edit: () -> Void
    let delete: () -> Void
    let notify: (String) -> Void
    @State private var showsPassword = false
    @State private var showsNotes = false
    @State private var armsDelete = false

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                header

                if item.kind == .login {
                    VStack(spacing: 0) {
                        if !item.username.isEmpty {
                            fieldRow("Username") {
                                Text(item.username).lineLimit(1).truncationMode(.middle)
                            } actions: {
                                iconButton("doc.on.doc", "Copy username") {
                                    manager.copyUsername(item.id)
                                    notify("Username copied")
                                }
                            }
                        }
                        if !item.password.isEmpty {
                            fieldRow("Password") {
                                Text(showsPassword ? item.password : String(repeating: "•", count: 12))
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .lineLimit(2)
                                    .accessibilityLabel(showsPassword ? item.password : "Hidden password")
                            } actions: {
                                iconButton(showsPassword ? "eye.slash" : "eye",
                                           showsPassword ? "Hide password" : "Show password") {
                                    showsPassword.toggle()
                                }
                                iconButton("doc.on.doc", "Copy password") {
                                    manager.copyPassword(item.id)
                                    notify("Password copied. It clears shortly.")
                                }
                            }
                        }
                        if !item.website.isEmpty {
                            fieldRow("Website") {
                                Text(item.website).lineLimit(1).truncationMode(.middle)
                            } actions: {
                                if let url = item.websiteURL {
                                    iconButton("arrow.up.right.square", "Open website") {
                                        manager.noteActivity()
                                        NSWorkspace.shared.open(url)
                                    }
                                }
                            }
                        }
                    }
                    .background(VaultStyle.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                if !item.notes.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(item.kind == .note ? "Note" : "Notes")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.5))
                            Spacer()
                            Button(showsNotes ? "Hide" : "Show") { showsNotes.toggle() }
                                .buttonStyle(.plain)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(VaultStyle.accent)
                        }
                        if showsNotes {
                            SecureNoteView(text: .constant(item.notes), isEditable: false, textColor: .white)
                                .frame(minHeight: 70, maxHeight: 140)
                        } else {
                            Text("Hidden until you show it.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.white.opacity(0.35))
                        }
                    }
                    .padding(11)
                    .background(VaultStyle.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                Text("Changed \(item.modified.formatted(date: .abbreviated, time: .shortened))")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.3))
                    .padding(.horizontal, 2)
            }
            .padding(14)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            VaultItemTile(item: item, size: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.displayTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                Text(item.kind == .login ? (item.website.isEmpty ? "Login" : item.website) : "Secure Note")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Button(action: edit) {
                Text("Edit")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 26)
                    .background(.white.opacity(0.12), in: Capsule())
            }
            .buttonStyle(IslandControlButtonStyle(hoverScale: 1.05, hoverBackgroundOpacity: 0))
            Button {
                if armsDelete {
                    delete()
                } else {
                    armsDelete = true
                    Task {
                        try? await Task.sleep(for: .seconds(3))
                        armsDelete = false
                    }
                }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(armsDelete ? .white : Color.red.opacity(0.9))
                    .padding(.horizontal, armsDelete ? 10 : 0)
                    .frame(minWidth: 26, minHeight: 26)
                    .background(armsDelete ? Color.red.opacity(0.85) : Color.white.opacity(0.08), in: Capsule())
                    .overlay {
                        if armsDelete {
                            Text("Delete?").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                        }
                    }
            }
            .buttonStyle(IslandControlButtonStyle(hoverScale: 1.05, hoverBackgroundOpacity: 0))
            .help("Delete")
            .accessibilityLabel("Delete")
        }
        .foregroundStyle(.white)
    }

    private func fieldRow<Value: View, Actions: View>(
        _ label: String,
        @ViewBuilder value: () -> Value,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.45))
                    value()
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white)
                }
                Spacer(minLength: 4)
                actions()
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            Rectangle().fill(VaultStyle.line).frame(height: 1).padding(.leading, 11)
                .opacity(label == lastLabel ? 0 : 1)
        }
    }

    private var lastLabel: String {
        if !item.website.isEmpty { return "Website" }
        if !item.password.isEmpty { return "Password" }
        return "Username"
    }

    private func iconButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(VaultStyle.accent)
                .frame(width: 26, height: 26)
        }
        .buttonStyle(IslandControlButtonStyle())
        .help(label)
        .accessibilityLabel(label)
    }
}

// MARK: - Editor

private struct VaultEditorPane: View {
    let isNew: Bool
    /// Returns a message if the item couldn't be saved.
    let save: (VaultItem) -> String?
    let cancel: () -> Void
    @State private var item: VaultItem
    @State private var showsPassword = false
    @State private var showsGenerator = false
    @State private var errorText: String?

    init(original: VaultItem, isNew: Bool, save: @escaping (VaultItem) -> String?, cancel: @escaping () -> Void) {
        self.isNew = isNew
        self.save = save
        self.cancel = cancel
        _item = State(initialValue: original)
    }

    private var isEmpty: Bool {
        [item.title, item.username, item.password, item.website, item.notes].allSatisfy(\.isEmpty)
    }

    private var heading: String {
        let kind = item.kind == .login ? "Login" : "Secure Note"
        return isNew ? "New \(kind)" : "Edit \(kind)"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Cancel", action: cancel)
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(VaultStyle.accent)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Text(heading)
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button { errorText = save(item) } label: {
                    Text("Save")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 24)
                        .background(VaultStyle.accent.opacity(isEmpty ? 0.35 : 1), in: Capsule())
                }
                .buttonStyle(.plain)
                .keyboardShortcut("s", modifiers: .command)
                .disabled(isEmpty)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(height: 44)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    input("Title") { TextField("Title", text: $item.title) }

                    if item.kind == .login {
                        input("Username or Email") { TextField("Username or email", text: $item.username) }
                        input("Password") {
                            HStack(spacing: 6) {
                                if showsPassword {
                                    TextField("Password", text: $item.password)
                                        .font(.system(size: 12.5, design: .monospaced))
                                } else {
                                    SecureField("Password", text: $item.password)
                                }
                                smallButton(showsPassword ? "eye.slash" : "eye",
                                            showsPassword ? "Hide password" : "Show password") {
                                    showsPassword.toggle()
                                }
                                smallButton("dice.fill", "Generate a password") { showsGenerator = true }
                                    .popover(isPresented: $showsGenerator) {
                                        PasswordGeneratorView { generated in
                                            item.password = generated
                                            showsGenerator = false
                                        }
                                    }
                            }
                        }
                        input("Website") { TextField("example.com", text: $item.website) }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        caption("Notes")
                        SecureNoteView(text: $item.notes, textColor: .white)
                            .frame(minHeight: item.kind == .note ? 110 : 56)
                            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }

                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.red)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
            }
        }
        .textFieldStyle(.plain)
        .autocorrectionDisabled()
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white.opacity(0.45))
    }

    private func input<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            caption(label)
            content()
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
    }

    private func smallButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(VaultStyle.accent)
                .frame(width: 22, height: 22)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}
