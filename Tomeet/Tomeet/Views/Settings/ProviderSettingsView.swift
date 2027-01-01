import SwiftUI
import SwiftData

/// AI 设置：内置 Tomeet AI 与用户自带 provider 二选一。
/// 配置里没有 key —— key 只进 Keychain，页面上从不回显。
///
/// 没有自己的 `NavigationStack`：作为设置页的 push 目标使用。
struct ProviderSettingsView: View {
    @Environment(\.modelContext) private var context

    @State private var configs: [LLMProviderConfig] = []
    @State private var selectedID = LLMProviderConfig.builtIn.id
    @State private var editing: LLMProviderConfig?
    @State private var showsEditor = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section("AI provider") {
                ForEach(configs) { config in
                    providerRow(config)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if !config.isBuiltIn {
                                Button {
                                    editing = config
                                    showsEditor = true
                                } label: {
                                    Label("Edit", systemImage: "pencil")
                                }
                                .tint(Theme.accent)

                                Button(role: .destructive) {
                                    if let index = configs.firstIndex(where: { $0.id == config.id }) {
                                        delete(at: IndexSet(integer: index))
                                    }
                                } label: {
                                    Label("Remove", systemImage: "trash")
                                }
                            }
                        }
                }
            }

            Section {
                Button {
                    editing = nil
                    showsEditor = true
                } label: {
                    Label("Add Provider", systemImage: "plus")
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
        .navigationTitle("AI Provider")
        .navigationBarTitleDisplayMode(.inline)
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

    private func providerRow(_ config: LLMProviderConfig) -> some View {
        Button {
            selectedID = config.id
            ProviderSelection.setSelected(config.isBuiltIn ? nil : config.id)
        } label: {
            HStack(spacing: Spacing.sm) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(config.name)
                        .tText(.body)
                    Text(config.isBuiltIn ? String(localized: "Included · key stays on the server") : config.model)
                        .tText(.meta)
                }
                Spacer()
                if selectedID == config.id {
                    Image(systemName: "checkmark.circle.fill")
                        .tIcon(IconRole.control)
                        .foregroundStyle(Theme.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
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
            configs = [LLMProviderConfig.builtIn]
                + (try ProviderRepository(context: context).providers())
            selectedID = ProviderSelection.selectedID() ?? LLMProviderConfig.builtIn.id
            if !configs.contains(where: { $0.id == selectedID }) {
                selectedID = LLMProviderConfig.builtIn.id
                ProviderSelection.setSelected(nil)
            }
        } catch {
            errorMessage = String(localized: "Your AI settings couldn't be loaded.")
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
                errorMessage = String(localized: "This provider couldn't be removed.")
            }
        }
        load()
    }
}

/// 新建 / 编辑。非 Custom 预设只露 Model 和 key —— 端点替用户填好。
/// 编辑时 key 栏永远留空 —— 想换 key 就重新输一次。
private struct ProviderEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    let config: LLMProviderConfig?
    let onSaved: () -> Void

    @State private var presetID = ProviderPreset.all[0].id
    @State private var name = ""
    @State private var baseURL = ""
    @State private var model = ""
    @State private var key = ""
    @State private var errorMessage: String?

    private var isCustom: Bool { presetID == ProviderPreset.customID }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && !baseURL.trimmingCharacters(in: .whitespaces).isEmpty
            && !model.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Provider", selection: Binding(
                        get: { presetID },
                        set: {
                            presetID = $0
                            applyPreset($0)
                        }
                    )) {
                        ForEach(ProviderPreset.all) { preset in
                            Text(preset.displayName).tag(preset.id)
                        }
                    }
                } footer: {
                    Text("Just paste your API key — everything else is preset.")
                        .tText(.hint)
                }

                if isCustom {
                    Section("Name") {
                        TextField("My provider", text: $name)
                    }

                    Section {
                        TextField("https://api.example.com/v1", text: $baseURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                    } header: {
                        Text("Endpoint")
                    } footer: {
                        Text("A base URL is enough. We call its /chat/completions endpoint with your key.")
                            .tText(.hint)
                    }
                }

                Section {
                    TextField("Model name", text: $model)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Model")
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
                let matched = ProviderPreset.matching(baseURL: config.baseURL)
                if matched.id != presetID {
                    presetID = matched.id
                }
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

    /// 切预设 = 端点、名字、默认模型一键到位；Custom 不动已有字段。
    private func applyPreset(_ id: String) {
        guard let preset = ProviderPreset.named(id), preset.id != ProviderPreset.customID else { return }
        name = preset.name
        baseURL = preset.baseURL
        model = preset.defaultModel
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
            errorMessage = String(localized: "Your provider wasn't saved. Please try again.")
        }
    }
}
