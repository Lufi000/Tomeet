import SwiftUI
import SwiftData

/// AI 设置：内置 Tomeet AI 与用户自带 provider 二选一。
/// 配置里没有 key —— key 只进 Keychain，页面上从不回显。
struct ProviderSettingsView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var configs: [LLMProviderConfig] = []
    @State private var selectedID = LLMProviderConfig.builtIn.id
    @State private var editing: LLMProviderConfig?
    @State private var showsEditor = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section("AI provider") {
                    ForEach(configs) { config in
                        providerRow(config)
                    }
                    .onDelete(perform: delete)
                }

                Section {
                    Button {
                        editing = nil
                        showsEditor = true
                    } label: {
                        Label("Add your own provider", systemImage: "plus")
                    }
                    .tint(Theme.accent)
                } footer: {
                    Text("OpenAI-compatible endpoints only. Keys are stored in the iOS Keychain on this device — never in the library, preferences, or logs.")
                        .tText(.hint)
                }

                Section {
                    Text("AI answers can be wrong. Check important details against the book.")
                        .tText(.hint)
                }
            }
            .navigationTitle("AI Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showsEditor) {
                ProviderEditorSheet(config: editing) { load() }
            }
            .alert("Something went wrong", isPresented: errorBinding) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
            .task { load() }
        }
    }

    private func providerRow(_ config: LLMProviderConfig) -> some View {
        Button {
            selectedID = config.id
            ProviderSelection.setSelected(config.id)
        } label: {
            HStack(spacing: Spacing.sm) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(config.name)
                        .tText(.body)
                    Text(config.isBuiltIn ? "Included · key stays on the server" : config.model)
                        .tText(.meta)
                }
                Spacer()
                if selectedID == config.id {
                    Image(systemName: "checkmark.circle.fill")
                        .tIcon(IconRole.control)
                        .foregroundStyle(Theme.accent)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selectedID == config.id ? .isSelected : [])
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )
    }

    private func load() {
        do {
            configs = try ProviderRepository(context: context).providers()
            selectedID = ProviderSelection.selectedID() ?? LLMProviderConfig.builtIn.id
            if !configs.contains(where: { $0.id == selectedID }) {
                selectedID = LLMProviderConfig.builtIn.id
                ProviderSelection.setSelected(nil)
            }
        } catch {
            errorMessage = "Your AI settings couldn't be loaded."
        }
    }

    private func delete(at offsets: IndexSet) {
        let repository = ProviderRepository(context: context)
        for index in offsets where configs.indices.contains(index) {
            let config = configs[index]
            guard !config.isBuiltIn else { continue }
            do {
                try repository.deleteProvider(id: config.id)
                try? KeychainStore().deleteSecret(account: config.keychainAccount)
                if selectedID == config.id {
                    ProviderSelection.setSelected(nil)
                }
            } catch {
                errorMessage = "This provider couldn't be removed."
            }
        }
        load()
    }
}

/// 新建 / 编辑。编辑时 key 栏永远留空 —— 想换 key 就重新输一次。
private struct ProviderEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    let config: LLMProviderConfig?
    let onSaved: () -> Void

    @State private var name = ""
    @State private var baseURL = ""
    @State private var model = ""
    @State private var key = ""
    @State private var errorMessage: String?

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && !baseURL.trimmingCharacters(in: .whitespaces).isEmpty
            && !model.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("My provider", text: $name)
                }

                Section {
                    TextField("https://api.example.com/v1", text: $baseURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField("Model name", text: $model)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Endpoint")
                } footer: {
                    Text("A base URL is enough. We call its /chat/completions endpoint with your key.")
                        .tText(.hint)
                }

                Section {
                    SecureField("API key", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    Text(config == nil
                         ? "Stored in the iOS Keychain. Leave blank if your endpoint doesn't need a key."
                         : "Stored in the iOS Keychain. Leave blank to keep the existing key.")
                        .tText(.hint)
                }
            }
            .navigationTitle(config == nil ? "New Provider" : "Edit Provider")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(!canSave)
                }
            }
            .onAppear {
                guard let config else { return }
                name = config.name
                baseURL = config.baseURL
                model = config.model
            }
            .alert("Couldn't save", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func save() {
        let account = config?.keychainAccount ?? "provider-\(UUID().uuidString)"
        let updated = LLMProviderConfig(
            id: config?.id ?? UUID(),
            name: name.trimmingCharacters(in: .whitespaces),
            kind: .openAICompatible,
            baseURL: baseURL.trimmingCharacters(in: .whitespaces),
            model: model.trimmingCharacters(in: .whitespaces),
            keychainAccount: account
        )

        do {
            try ProviderRepository(context: context).saveProvider(updated)
            let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedKey.isEmpty {
                try KeychainStore().setSecret(trimmedKey, account: account)
            }
            ProviderSelection.setSelected(updated.id)
            onSaved()
            dismiss()
        } catch {
            errorMessage = "Your provider wasn't saved. Please try again."
        }
    }
}