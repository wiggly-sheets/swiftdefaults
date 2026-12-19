import SwiftUI

struct SettingRowView: View {
    @EnvironmentObject private var viewModel: SettingsViewModel
    let setting: DefaultSetting
    @AppStorage("showDescriptions") private var showDescriptions = true
    @State private var draft: String?
    @FocusState private var textFocused: Bool
    @State private var didCopyCommand = false
    @State private var copyReset: Task<Void, Never>?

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
                    if let badge = viewModel.availabilityBadge(setting) {
                        Text(badge)
                            .font(.caption2)
                            .foregroundStyle(viewModel.isAvailable(setting) ? Color.secondary : Color.orange)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                            .help(Text(viewModel.availabilityMessage(setting) ?? ""))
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
            .help(Text(cliCommand))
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
            copyCommandButton
            settingControl
                .disabled(!viewModel.isAvailable(setting))
                .help(Text(cliCommand))
        }
        .padding(.vertical, 4)
        .onDisappear {
            copyReset?.cancel()
        }
        .contextMenu {
            Button("Copy Terminal Command", systemImage: "doc.on.doc") {
                copyCLICommand()
            }
            .disabled(cliCommand.isEmpty)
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
        } else if setting.allowsCustomValue == true {
            customValueControl(options: setting.options ?? [])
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
            textEntry
                .frame(maxWidth: 200)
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

    /// Editable value paired with the preset list when the entry declares one.
    private func customValueControl(options: [SettingValue]) -> some View {
        let tags = options.map(\.canonicalText)
        return HStack(spacing: 8) {
            textEntry
                .frame(maxWidth: setting.type == .string ? 200 : 90)
            if !tags.isEmpty {
                Menu("Presets") {
                    ForEach(tags, id: \.self) { option in
                        Button(control.displayLabel(forCanonical: option)) {
                            draft = nil
                            viewModel.stageOption(setting, stringValue: option)
                        }
                    }
                }
                .fixedSize()
                .accessibilityLabel("Preset values for \(setting.title)")
                .help("Choose a preset value")
            }
        }
    }

    private var textEntry: some View {
        TextField("", text: Binding(
            get: { draft ?? currentString },
            set: { draft = $0 }
        ))
        .labelsHidden()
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

    /// Copy the current value's `defaults write` command to the clipboard. Native
    /// tooltips cannot receive clicks, so this button shows the command and copies it.
    private var copyCommandButton: some View {
        Button {
            copyCLICommand()
        } label: {
            Label(
                didCopyCommand ? "Copied" : "Copy Terminal Command",
                systemImage: didCopyCommand ? "checkmark" : "doc.on.doc"
            )
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .controlSize(.small)
        .disabled(cliCommand.isEmpty)
        .help(copiedCommandHelp)
        .accessibilityLabel(
            didCopyCommand ? "Copied terminal command for \(setting.title)"
                : "Copy terminal command for \(setting.title)"
        )
    }

    private var copiedCommandHelp: String {
        didCopyCommand ? "Copied to clipboard" : "Copy terminal command: \(cliCommand)"
    }

    private func copyCLICommand() {
        let command = cliCommand
        guard !command.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.setString(command, forType: .string) else { return }
        didCopyCommand = true
        copyReset?.cancel()
        copyReset = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            didCopyCommand = false
        }
    }

    /// Equivalent CLI write for the current (staged or disk) value, shown as the row's
    /// tooltip so scripts can reproduce the setting without opening the app.
    private var cliCommand: String {
        guard let value = SettingValue.parse(currentString, as: setting.type) else { return "" }
        return setting.cliWriteCommand(for: value) ?? ""
    }
}
