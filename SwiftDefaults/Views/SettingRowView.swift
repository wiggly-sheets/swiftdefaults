import SwiftUI

struct SettingRowView: View {
    @EnvironmentObject private var viewModel: SettingsViewModel
    let setting: DefaultSetting
    @AppStorage("showDescriptions") private var showDescriptions = true
    @State private var draft: String?
    @FocusState private var textFocused: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(setting.title)
                        .font(.headline)
                    if viewModel.hasStaged(setting) {
                        Text("Pending")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                    }
                }
                if showDescriptions {
                    Text(setting.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let app = setting.appToRestart {
                        Text("Takes effect after \(app) relaunches.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if setting.requiresRelaunch == true {
                        Text("Takes effect after relaunch or logout.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
            if viewModel.canRevert(setting) {
                Button("Revert") {
                    Task { @MainActor in
                        if await viewModel.revert(setting) {
                            draft = nil
                        }
                    }
                }
                .disabled(viewModel.isApplying)
                .help("Restore the value from before the first change")
                .accessibilityLabel("Revert \(setting.title)")
            }
            settingControl
        }
        .padding(.vertical, 4)
        .contextMenu {
            if viewModel.canRevert(setting) {
                Button("Revert to Original") {
                    Task { @MainActor in
                        if await viewModel.revert(setting) {
                            draft = nil
                        }
                    }
                }
                .disabled(viewModel.isApplying)
            }
            if viewModel.hasStaged(setting) {
                Button("Discard Pending Edit") {
                    viewModel.discardPending(setting)
                    draft = nil
                }
                .disabled(viewModel.isApplying)
            }
        }
    }

    /// Folder options and numeric stepping live in `SettingControl`; the row only binds.
    private var control: SettingControl { SettingControl(setting: setting) }

    @ViewBuilder
    private var settingControl: some View {
        if setting.type == .boolean {
            Toggle("", isOn: Binding(
                get: { isEnabled },
                set: { viewModel.stage(setting, on: $0) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .accessibilityLabel(setting.title)
        } else if let options = setting.options {
            let tags = options.map(\.canonicalText)
            HStack(spacing: 8) {
                // Long option text overlaps in a segmented control, so those become a
                // menu; short choices stay one click away.
                let labels = tags.map { control.displayLabel(forCanonical: $0) }
                if tags.count <= 3 && labels.allSatisfy({ $0.count <= 12 }) {
                    optionPicker(tags: tags)
                        .pickerStyle(.segmented)
                } else {
                    optionPicker(tags: tags)
                        .pickerStyle(.menu)
                }
                if control.isFolderSetting {
                    chooseFolderButton
                }
            }
        } else if setting.type == .string {
            TextField("", text: Binding(
                get: { draft ?? currentString },
                set: { draft = $0 }
            ))
            .labelsHidden()
            .frame(maxWidth: 200)
            .accessibilityLabel(setting.title)
            .focused($textFocused)
            .onSubmit { commitText() }
            .onChange(of: textFocused) { _, focused in
                if !focused, draft != nil {
                    commitText()
                }
            }
            .onChange(of: currentString) { _, _ in
                draft = nil
            }
        } else {
            Stepper(
                value: Binding(
                    get: { Double(currentString) ?? control.numericRange.lowerBound },
                    set: { viewModel.stageOption(setting, stringValue: control.stepText($0)) }
                ),
                in: control.numericRange,
                step: setting.type == .integer ? 1 : 0.5
            ) {
                Text(control.stepValue(for: currentString).canonicalText)
                    .monospacedDigit()
                    .frame(minWidth: 44, alignment: .trailing)
            }
            .accessibilityLabel(setting.title)
        }
    }

    private func optionPicker(tags: [String]) -> some View {
        Picker("", selection: Binding(
            get: { currentString },
            set: { viewModel.stageOption(setting, stringValue: $0) }
        )) {
            ForEach(tags, id: \.self) { option in
                Text(control.displayLabel(forCanonical: option)).tag(option)
            }
            // Value set outside the app (or an older default) still shows.
            if !tags.contains(currentString) {
                Text(control.displayLabel(forCanonical: currentString)).tag(currentString)
            }
        }
        .labelsHidden()
        .frame(maxWidth: 220)
        .accessibilityLabel(setting.title)
    }

    private func commitText() {
        let text = draft ?? currentString
        viewModel.stageOption(setting, stringValue: text)
        draft = nil
    }

    private var chooseFolderButton: some View {
        Button("Choose…") { chooseFolder() }
            .help("Choose any folder, not just the listed options")
            .accessibilityLabel("Choose folder for \(setting.title)")
    }

    /// `begin` rather than `runModal`: it leaves the run loop free, so the rest of the
    /// window keeps drawing while the panel is up. The app is unsandboxed, so the plain
    /// path the panel returns goes straight to `defaults` — no bookmark, nothing persisted.
    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = "Choose Folder"
        panel.directoryURL = startingDirectory
        panel.begin { response in
            guard response == .OK, let chosen = panel.url?.path else { return }
            viewModel.stageOption(
                setting,
                stringValue: control.stagedFolderValue(chosenPath: chosen)
            )
        }
    }

    /// Panel start point: the staged value's folder when it exists on disk, else nil so
    /// the panel opens where it last was.
    private var startingDirectory: URL? {
        let expanded = (currentString as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/") else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDirectory),
              isDirectory.boolValue
        else { return nil }
        return URL(fileURLWithPath: expanded)
    }

    private var isEnabled: Bool {
        viewModel.stagedIsOn(setting)
    }

    private var currentString: String {
        viewModel.stagedString(setting)
    }
}
