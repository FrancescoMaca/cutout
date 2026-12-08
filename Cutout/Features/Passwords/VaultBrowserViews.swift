import SwiftUI
import AppKit

private enum VaultFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case logins = "Logins"
    case notes = "Notes"

    var id: String { rawValue }

    func includes(_ item: VaultItem) -> Bool {
        switch self {
        case .all: return true
        case .logins: return item.kind == .login
        case .notes: return item.kind == .note
        }
    }
}

struct VaultBrowserView: View {
    @ObservedObject var manager: VaultManager
    @State private var query = ""
    @State private var filter = VaultFilter.all
    @State private var selection: VaultItem.ID?
    /// The item being added or edited. It exists only while the editor is open.
    @State private var draft: VaultItem?
    @State private var showsGenerator = false
    @State private var showsAccess = false
    @State private var errorText: String?

    init(manager: VaultManager) {
        self.manager = manager
    }

    private var results: [VaultItem] {
        manager.items.filter { filter.includes($0) && $0.matches(query) }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 250)
                .disabled(draft != nil)
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .sheet(isPresented: $showsAccess) {
            VaultAccessView(manager: manager)
        }
        .alert("Something went wrong", isPresented: Binding(get: { errorText != nil },
                                                            set: { if !$0 { errorText = nil } })) {
            Button("OK") {}
        } message: {
            Text(errorText ?? "")
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                SettingsSearchField(prompt: "Search", text: $query)
                    .frame(height: 28)
                Picker("Show", selection: $filter) {
                    ForEach(VaultFilter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .padding(10)

            List(results, selection: $selection) { item in
                HStack(spacing: 9) {
                    Image(systemName: item.kind == .login ? "key.fill" : "note.text")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background((item.kind == .login ? Color.teal : Color.orange).gradient,
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.displayTitle).lineLimit(1)
                        if item.kind == .login, !item.username.isEmpty {
                            Text(item.username)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .padding(.vertical, 2)
                .tag(item.id)
            }
            .listStyle(.inset)

            Divider()
            bottomBar
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 12) {
            Menu {
                Button("New Login") { draft = VaultItem(kind: .login) }
                Button("New Secure Note") { draft = VaultItem(kind: .note) }
            } label: {
                Image(systemName: "plus")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Add an item")
            .accessibilityLabel("Add an item")

            Button { showsGenerator.toggle() } label: {
                Image(systemName: "dice")
            }
            .buttonStyle(.borderless)
            .help("Password generator")
            .accessibilityLabel("Password generator")
            .popover(isPresented: $showsGenerator) {
                PasswordGeneratorView()
            }

            Spacer()

            Menu {
                Button("Ways to Unlock…") { showsAccess = true }
                Button("Export Encrypted Backup…", action: exportBackup)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Vault options")
            .accessibilityLabel("Vault options")

            Button { manager.lock() } label: {
                Label("Lock", systemImage: "lock.fill")
            }
            .help("Lock the vault")
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
    }

    @ViewBuilder
    private var detail: some View {
        if let editing = draft {
            VaultEditorView(original: editing, isNew: !manager.items.contains { $0.id == editing.id },
                            save: save, cancel: { draft = nil })
                .id(editing.id)
        } else if let item = manager.items.first(where: { $0.id == selection }) {
            VaultDetailView(manager: manager, item: item,
                            edit: { draft = item },
                            delete: { delete(item) })
                // A new identity per item, so nothing stays revealed from the last one.
                .id(item.id)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "lock.open")
                    .font(.system(size: 26))
                    .foregroundStyle(.tertiary)
                Text(manager.items.isEmpty ? "Your vault is empty" : "Select an item")
                    .foregroundStyle(.secondary)
                if manager.items.isEmpty {
                    Text("Add a login with the + button.")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    private func save(_ item: VaultItem) -> String? {
        do {
            try manager.save(item)
            draft = nil
            selection = item.id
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
            errorText = error.localizedDescription
        }
    }

    private func exportBackup() {
        guard let url = VaultPanels.chooseBackupDestination() else { return }
        do {
            try manager.exportBackup(to: url)
        } catch {
            errorText = error.localizedDescription
        }
    }
}
