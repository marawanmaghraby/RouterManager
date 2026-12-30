import SwiftUI

struct AppSettingsSheet: View {
    @EnvironmentObject private var appSettings: AppSettingsStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                // Language Section
                Section {
                    Picker("Language", selection: Binding(
                        get: { appSettings.language },
                        set: { appSettings.language = $0 }
                    )) {
                        ForEach(AppLanguage.allCases) { option in
                            Text(option.displayLabel).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                } header: {
                    Label("Language", systemImage: "globe")
                } footer: {
                    Text("Switch instantly between System, English, and Arabic (RTL). IP addresses, MACs, and Wi-Fi SSIDs remain Left-to-Right.")
                }

                // Appearance Section
                Section {
                    Picker("Appearance", selection: Binding(
                        get: { appSettings.appearance },
                        set: { appSettings.appearance = $0 }
                    )) {
                        ForEach(AppAppearance.allCases) { option in
                            Label(option.displayLabel, systemImage: option.systemImage).tag(option)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Label("Appearance", systemImage: "paintbrush.fill")
                } footer: {
                    Text("Choose System to follow your iPhone Dark/Light schedule, or lock the app to Dark or Light Mode.")
                }

                // About Section
                Section {
                    LabeledContent("Router Model") {
                        Text("Huawei HG630 V2")
                            .ltrTechnical()
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("Default Gateway") {
                        Text("192.168.1.1")
                            .font(.subheadline.monospaced())
                            .ltrTechnical()
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("About")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
        .environment(\.locale, appSettings.resolvedLocale)
        .environment(\.layoutDirection, appSettings.layoutDirection)
        .preferredColorScheme(appSettings.preferredColorScheme)
    }
}
