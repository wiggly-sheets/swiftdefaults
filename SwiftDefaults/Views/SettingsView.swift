import SwiftUI

/// App settings by topic: profile transfer on its own tab, behavior toggles after.
/// Panels live in the view model so the File menu reaches the same code.
struct SettingsView: View {
    @EnvironmentObject private var viewModel: SettingsViewModel
    @AppStorage("showDescriptions") private var showDescriptions = true
    @AppStorage("confirmReset") private var confirmReset = true

    var body: some View {
        TabView {
            Form {
                Section("Profiles") {
                    HStack {
                        Button("Export…") { viewModel.exportProfile() }
                        Button("Import…") { viewModel.importProfile() }
                        Spacer()
                    }
                    .disabled(viewModel.isApplying || viewModel.isLoading)
                    Text("A profile holds the values this Mac has set, so another Mac running SwiftDefaults can import them. Importing stages the values; press Apply in the main window to write them.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .tabItem {
                Label("Profiles", systemImage: "person.crop.circle")
            }
            Form {
                Section("Display") {
                    Toggle("Show setting descriptions", isOn: $showDescriptions)
                }
                Section("Safety") {
                    Toggle("Ask before Reset reverts applied tweaks", isOn: $confirmReset)
                }
            }
            .formStyle(.grouped)
            .tabItem {
                Label("General", systemImage: "gearshape")
            }
        }
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .task {
            await viewModel.load()
        }
        .alert("Profile", isPresented: Binding(
            get: { viewModel.profileMessage != nil },
            set: { presented in
                if !presented {
                    viewModel.clearProfileMessage()
                }
            }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.profileMessage ?? "")
        }
    }
}
