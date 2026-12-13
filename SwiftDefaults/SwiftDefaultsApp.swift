import SwiftUI

@main
struct SwiftDefaultsApp: App {
    @StateObject private var viewModel = SettingsViewModel()
    @AppStorage("showDescriptions") private var showDescriptions = true

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(viewModel)
                .frame(minWidth: 720, minHeight: 480)
        }
        .defaultSize(width: 880, height: 640)
        Settings {
            SettingsView()
                .environmentObject(viewModel)
        }
        .commands {
            SidebarCommands()
            ToolbarCommands()
            CommandGroup(after: .newItem) {
                Button("Export Profile…") {
                    viewModel.exportProfile()
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(viewModel.isApplying || viewModel.isLoading)
                Button("Import Profile…") {
                    viewModel.importProfile()
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(viewModel.isApplying || viewModel.isLoading)
            }
            CommandGroup(after: .textEditing) {
                Divider()
                Button("Apply Pending Changes") {
                    Task { await viewModel.applyPending() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!viewModel.hasPending || viewModel.isApplying)
                Button("Discard Pending Changes") {
                    viewModel.discardPending()
                }
                .disabled(!viewModel.hasPending || viewModel.isApplying)
                Button("Reset Applied Tweaks…") {
                    viewModel.requestReset()
                }
                .disabled(viewModel.isResetDisabled || viewModel.isApplying)
            }
            CommandGroup(after: .toolbar) {
                Toggle("Show Setting Descriptions", isOn: $showDescriptions)
            }
        }
    }
}
