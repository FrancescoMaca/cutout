import SwiftUI
import AppKit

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
        .frame(minWidth: 270, idealWidth: 320, maxWidth: 320)
        .onChange(of: recipe) { _, changed in
            password = PasswordGenerator.generate(changed)
        }
    }
}
