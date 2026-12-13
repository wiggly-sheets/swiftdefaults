import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var viewModel: SettingsViewModel
    @SceneStorage("sd.selection") private var selectionKey = "all"

    var body: some View {
        NavigationSplitView {
            SidebarView()
        } detail: {
            ZStack {
                if viewModel.filteredSettings.isEmpty && !viewModel.isLoading {
                    ContentUnavailableView.search(text: viewModel.searchText)
                } else {
                    List {
                        if !viewModel.searchText.isEmpty {
                            Section {
                                ForEach(viewModel.filteredSettings) { setting in
                                    SettingRowView(setting: setting)
                                }
                            } header: {
                                Text("\(viewModel.filteredSettings.count) results in \(viewModel.selectedTitle)")
                            }
                        } else {
                            ForEach(viewModel.filteredSettings) { setting in
                                SettingRowView(setting: setting)
                            }
                        }
                    }
                    .disabled(viewModel.isApplying)
                }
                if viewModel.isLoading || viewModel.isApplying {
                    VStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.large)
                        Text(viewModel.isApplying ? "Applying changes…" : "Loading settings…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityLabel(viewModel.isApplying ? "Applying changes" : "Loading settings")
                }
            }
            .navigationTitle(viewModel.selectedTitle)
            .searchable(text: $viewModel.searchText, prompt: "Search \(viewModel.selectedTitle)")
            .task {
                await viewModel.load()
            }
            .onAppear {
                if let restored = SidebarModel.selection(forStorageKey: selectionKey) {
                    viewModel.selection = restored
                }
            }
            .onChange(of: viewModel.selection) { _, selection in
                selectionKey = SidebarModel.storageKey(for: selection)
            }
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    if viewModel.hasPending {
                        pendingLabel
                    }
                    discardButton
                    resetButton
                }
                if #available(macOS 26.0, *) {
                    ToolbarSpacer(.fixed)
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    applyButton
                }
            }
            .alert("Reset applied tweaks?", isPresented: $viewModel.isConfirmingReset) {
                Button("Reset", role: .destructive) {
                    Task { await viewModel.resetAll() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Discard pending edits and restore every tweak this session applied.")
            }
            .alert(
                "Something went wrong",
                isPresented: Binding(
                    get: { viewModel.errorMessage != nil },
                    set: { presented in
                        if !presented {
                            viewModel.clearError()
                        }
                    }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(viewModel.errorMessage ?? "")
            }
        }
        .alert("Relaunch to finish", isPresented: Binding(
            get: { !viewModel.relaunchApps.isEmpty || viewModel.relaunchNeedsLogout },
            set: { presented in
                if !presented {
                    viewModel.dismissRelaunchPrompt()
                }
            }
        )) {
            Button("Relaunch Now") {
                Task { await viewModel.relaunchAppsNow() }
            }
            Button("Later", role: .cancel) {}
        } message: {
            Text(viewModel.relaunchMessage)
        }
    }

    private var discardButton: some View {
        Button("Discard") {
            viewModel.discardPending()
        }
        .disabled(!viewModel.hasPending || viewModel.isApplying)
        .help("Discard pending edits without writing them")
    }

    private var pendingLabel: some View {
        Text("\(viewModel.pendingCount) pending")
            .font(.caption)
            .monospacedDigit()
            .contentTransition(.numericText())
            .foregroundStyle(.secondary)
    }

    private var resetButton: some View {
        Button("Reset") {
            viewModel.requestReset()
        }
        .disabled(viewModel.isResetDisabled || viewModel.isApplying)
        .help("Discard pending edits and restore originals")
    }

    private var applyButton: some View {
        Button("Apply") {
            Task { await viewModel.applyPending() }
        }
        .buttonStyle(.borderedProminent)
        .disabled(!viewModel.hasPending || viewModel.isApplying)
        .help("Write all pending edits (Return)")
    }
}
