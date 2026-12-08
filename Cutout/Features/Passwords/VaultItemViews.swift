import SwiftUI
import AppKit

/// One saved item. Passwords and notes stay hidden until asked for.
struct VaultDetailView: View {
    let manager: VaultManager
    let item: VaultItem
    let edit: () -> Void
    let delete: () -> Void
    @State private var showsPassword = false
    @State private var showsNotes = false
    @State private var copied: String?
    @State private var confirmsDelete = false

    init(manager: VaultManager, item: VaultItem, edit: @escaping () -> Void, delete: @escaping () -> Void) {
        self.manager = manager
        self.item = item
        self.edit = edit
        self.delete = delete
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.displayTitle)
                    .font(.system(size: 20, weight: .semibold))
                    .lineLimit(2)
                Spacer()
                Button("Edit", action: edit)
                Button("Delete…", role: .destructive) { confirmsDelete = true }
            }

            if item.kind == .login {
                if !item.username.isEmpty {
                    row("Username") {
                        Text(item.username).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        iconButton("doc.on.doc", "Copy username") {
                            manager.copyUsername(item.id)
                            confirm("Username copied")
                        }
                    }
                }
                if !item.password.isEmpty {
                    row("Password") {
                        Text(showsPassword ? item.password : String(repeating: "•", count: 12))
                            .font(.system(size: 13, design: .monospaced))
                            .lineLimit(3)
                            .accessibilityLabel(showsPassword ? item.password : "Hidden password")
                        Spacer()
                        iconButton(showsPassword ? "eye.slash" : "eye",
                                   showsPassword ? "Hide password" : "Show password") {
                            showsPassword.toggle()
                        }
                        iconButton("doc.on.doc", "Copy password") {
                            manager.copyPassword(item.id)
                            confirm("Password copied. The clipboard clears shortly.")
                        }
                    }
                }
                if !item.website.isEmpty {
                    row("Website") {
                        Text(item.website).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if let url = item.websiteURL {
                            iconButton("arrow.up.right.square", "Open website") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
            }

            if !item.notes.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Notes")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(showsNotes ? "Hide" : "Show") { showsNotes.toggle() }
                            .buttonStyle(.link)
                    }
                    if showsNotes {
                        SecureNoteView(text: .constant(item.notes), isEditable: false)
                            .background(Color.primary.opacity(0.05),
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }

            if let copied {
                Label(copied, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.green)
            }

            Spacer(minLength: 0)

            Text("Changed \(item.modified.formatted(date: .abbreviated, time: .shortened))")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .padding(22)
        .confirmationDialog("Delete “\(item.displayTitle)”?", isPresented: $confirmsDelete) {
            Button("Delete", role: .destructive, action: delete)
        } message: {
            Text("The vault keeps one older encrypted copy until your next change.")
        }
    }

    private func row<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 10) { content() }
                .padding(.horizontal, 11)
                .frame(minHeight: 36)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func iconButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
        }
        .buttonStyle(.borderless)
        .help(label)
        .accessibilityLabel(label)
    }

    private func confirm(_ message: String) {
        copied = message
        Task {
            try? await Task.sleep(for: .seconds(3))
            if copied == message { copied = nil }
        }
    }
}

struct VaultEditorView: View {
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
        VStack(alignment: .leading, spacing: 12) {
            Text(heading)
                .font(.system(size: 18, weight: .semibold))

            field("Title") {
                TextField("Title", text: $item.title)
            }

            if item.kind == .login {
                field("Username or email") {
                    TextField("Username or email", text: $item.username)
                }
                field("Password") {
                    HStack {
                        if showsPassword {
                            TextField("Password", text: $item.password)
                                .font(.system(size: 13, design: .monospaced))
                        } else {
                            SecureField("Password", text: $item.password)
                        }
                        Button { showsPassword.toggle() } label: {
                            Image(systemName: showsPassword ? "eye.slash" : "eye")
                        }
                        .help(showsPassword ? "Hide password" : "Show password")
                        .accessibilityLabel(showsPassword ? "Hide password" : "Show password")
                        Button("Generate…") { showsGenerator = true }
                            .popover(isPresented: $showsGenerator) {
                                PasswordGeneratorView { generated in
                                    item.password = generated
                                    showsGenerator = false
                                }
                            }
                    }
                }
                field("Website") {
                    TextField("example.com", text: $item.website)
                }
            }

            field("Notes") {
                SecureNoteView(text: $item.notes)
                    .frame(minHeight: 80)
                    .background(Color(nsColor: .textBackgroundColor),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color(nsColor: .separatorColor)))
            }

            if let errorText {
                Text(errorText)
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel", action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button("Save") { errorText = save(item) }
                    .keyboardShortcut("s", modifiers: .command)
                    .mainSettingsButton()
                    .disabled(isEmpty)
            }
        }
        .textFieldStyle(.roundedBorder)
        .autocorrectionDisabled()
        .padding(22)
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            content()
        }
    }
}

struct PasswordGeneratorView: View {
    /// Set when there's a password field to fill.
    var use: ((String) -> Void)?
    @State private var recipe = PasswordRecipe()
    @State private var password = PasswordGenerator.generate(PasswordRecipe())

    init(use: ((String) -> Void)? = nil) {
        self.use = use
    }

    private var length: Binding<Double> {
        Binding(get: { Double(recipe.length) }, set: { recipe.length = Int($0.rounded()) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(password)
                .font(.system(size: 13, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .topLeading)

            HStack {
                Text("Length: \(recipe.length)")
                    .monospacedDigit()
                    .frame(width: 80, alignment: .leading)
                Slider(value: length, in: Double(PasswordRecipe.lengthRange.lowerBound)...Double(PasswordRecipe.lengthRange.upperBound))
                    .accessibilityLabel("Length")
            }
            Toggle("Capital letters", isOn: $recipe.uppercase)
            Toggle("Small letters", isOn: $recipe.lowercase)
            Toggle("Numbers", isOn: $recipe.digits)
            Toggle("Symbols", isOn: $recipe.symbols)
            Toggle("Avoid look-alike characters", isOn: $recipe.avoidLookAlikes)

            Text("About \(PasswordGenerator.entropy(recipe)) bits of randomness")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            HStack {
                Button("New One") { password = PasswordGenerator.generate(recipe) }
                Spacer()
                Button("Copy") { SecureClipboard.shared.copy(password) }
                if let use {
                    Button("Use") { use(password) }
                        .mainSettingsButton()
                }
            }
        }
        .font(.system(size: 12.5))
        .padding(16)
        .frame(width: 320)
        .onChange(of: recipe) { _, changed in
            password = PasswordGenerator.generate(changed)
        }
    }
}
