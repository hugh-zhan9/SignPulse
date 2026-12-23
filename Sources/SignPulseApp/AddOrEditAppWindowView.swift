import AppKit
import SignPulseCore
import SwiftUI
import UniformTypeIdentifiers

struct AddOrEditAppWindowView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var displayName = ""
    @State private var projectPath = ""
    @State private var scheme = ""
    @State private var bundleID = ""
    @State private var teamID = ""
    @State private var configuration = "Debug"
    @State private var selectedDeviceUDID = ""
    @State private var sourcePackagesDir = ""
    @State private var enabled = true
    @State private var validationError: String?

    private var existingApp: ManagedAppConfig? {
        guard let id = model.editingAppID else { return nil }
        return model.config.apps.first(where: { $0.id == id })
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(existingApp == nil ? "添加 iOS 项目" : "编辑项目配置")
                        .font(.system(size: 15, weight: .semibold))
                    Text("选择 .xcodeproj 后将自动识别 Scheme、Bundle ID 与 Team ID")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    pickXcodeProject()
                } label: {
                    Label("选择 .xcodeproj…", systemImage: "folder.badge.plus")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
            }
            .padding(16)

            Divider()

            Form {
                Section("基本工程信息") {
                    TextField("显示名称", text: $displayName, prompt: Text("例如：MyApp"))
                    TextField("Xcode 工程路径", text: $projectPath, prompt: Text("/Users/.../App.xcodeproj"))
                        .font(.system(.body, design: .monospaced))
                    TextField("Scheme", text: $scheme, prompt: Text("例如：MyApp"))
                    TextField("Bundle ID", text: $bundleID, prompt: Text("例如：com.example.myapp"))
                        .font(.system(.body, design: .monospaced))
                    TextField("Apple Team ID", text: $teamID, prompt: Text("10 位个人团队 ID，如 A1B2C3D4E5"))
                        .font(.system(.body, design: .monospaced))
                }

                Section("构建与目标设备") {
                    Picker("构建配置", selection: $configuration) {
                        Text("Debug（增量最快，推荐）").tag("Debug")
                        Text("Release").tag("Release")
                    }

                    Picker("目标设备", selection: $selectedDeviceUDID) {
                        Text("跟随默认设备（\(model.primaryDevice?.name ?? "自动")）").tag("")
                        ForEach(model.pairedDevices.filter(\.isPhysicalPairedIOS)) { dev in
                            Text("\(dev.name)（\(dev.model)）").tag(dev.udid)
                        }
                    }

                    TextField(
                        "SPM 包缓存目录（可选）",
                        text: $sourcePackagesDir,
                        prompt: Text("留空则自动隔离存放在 Application Support")
                    )
                    .font(.system(.body, design: .monospaced))

                    Toggle("启用后台自动续签", isOn: $enabled)
                }
            }
            .formStyle(.grouped)

            if let validationError {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(validationError)
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }

            Divider()

            HStack {
                if let existingApp {
                    Button("移除项目", role: .destructive) {
                        model.removeApp(id: existingApp.id)
                        dismiss()
                    }
                }
                Spacer()
                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(existingApp == nil ? "添加并托管" : "保存更改") {
                    save()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
        .frame(width: 520, height: 500)
        .onAppear(perform: populateFields)
        .onChange(of: model.editingAppID) { _, _ in populateFields() }
    }

    private func populateFields() {
        validationError = nil
        if let app = existingApp {
            displayName = app.displayName
            projectPath = app.projectPath
            scheme = app.scheme
            bundleID = app.bundleID
            teamID = app.teamID
            configuration = app.configuration
            selectedDeviceUDID = app.deviceUDID ?? ""
            sourcePackagesDir = app.sourcePackagesDir ?? ""
            enabled = app.enabled
        } else {
            displayName = ""
            projectPath = ""
            scheme = ""
            bundleID = ""
            teamID = ProfileInspector.detectDefaultTeamID() ?? ""
            configuration = "Debug"
            selectedDeviceUDID = ""
            sourcePackagesDir = ""
            enabled = true
        }
    }

    private func pickXcodeProject() {
        let panel = NSOpenPanel()
        panel.title = "选择 iOS 项目的 .xcodeproj 文件"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        if let xcodeprojType = UTType(filenameExtension: "xcodeproj") {
            panel.allowedContentTypes = [xcodeprojType]
        }
        if panel.runModal() == .OK, let url = panel.url {
            let detected = XcodeProjectParser.inspect(
                projectURL: url,
                fallbackTeamID: teamID.isEmpty ? nil : teamID
            )
            projectPath = detected.projectPath
            displayName = detected.displayName
            scheme = detected.scheme
            if !detected.bundleID.isEmpty { bundleID = detected.bundleID }
            if !detected.teamID.isEmpty { teamID = detected.teamID }
            if let spmDir = detected.sourcePackagesDir { sourcePackagesDir = spmDir }
            validationError = nil
        }
    }

    private func save() {
        let trimmedPath = projectPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedScheme = scheme.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBundle = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTeam = teamID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedPath.isEmpty, FileManager.default.fileExists(atPath: (trimmedPath as NSString).expandingTildeInPath) else {
            validationError = "请选择有效的 .xcodeproj 工程路径"
            return
        }
        guard !trimmedScheme.isEmpty else {
            validationError = "请填写 Scheme 名称"
            return
        }
        guard !trimmedBundle.isEmpty else {
            validationError = "请填写 Bundle ID"
            return
        }
        guard !trimmedTeam.isEmpty else {
            validationError = "请填写 Apple Development Team ID（10 位字母数字）"
            return
        }

        let app = ManagedAppConfig(
            id: existingApp?.id ?? UUID(),
            displayName: trimmedName.isEmpty ? trimmedScheme : trimmedName,
            projectPath: trimmedPath,
            scheme: trimmedScheme,
            bundleID: trimmedBundle,
            teamID: trimmedTeam,
            configuration: configuration,
            deviceUDID: selectedDeviceUDID.isEmpty ? nil : selectedDeviceUDID,
            sourcePackagesDir: sourcePackagesDir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? nil
                : sourcePackagesDir.trimmingCharacters(in: .whitespacesAndNewlines),
            enabled: enabled
        )
        model.upsertApp(app)
        dismiss()
    }
}
