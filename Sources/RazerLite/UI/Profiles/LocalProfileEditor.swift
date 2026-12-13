import SwiftUI
import RazerLiteCore

/// Shared by the standalone library and the current-device capture form.
enum ProfileNameValidation {
    static func message(for name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "请输入预设名称。" }
        guard name.rangeOfCharacter(from: .newlines) == nil else { return "名称不能包含换行。" }
        guard trimmed.count <= DeviceProfile.maximumNameLength else {
            return "名称最多 \(DeviceProfile.maximumNameLength) 个字符。"
        }
        return nil
    }
}

/// No DeviceManager is retained here. In particular the slider changes only
/// the local draft. Omitted fields remain absent when editing an existing preset.
@MainActor
private final class ProfileEditorDraft: ObservableObject {
    @Published var name: String
    @Published var target: ProfileDeviceTarget
    @Published var input: ViperDPIInput
    @Published var includePrimary: Bool
    @Published var includeEffect: Bool
    @Published var brightness: Int
    @Published var polling: Int?
    @Published var error: String?

    init(_ profile: DeviceProfile?, initialTarget: ProfileDeviceTarget, hasInitialEffect: Bool) {
        name = profile?.name ?? ""
        target = profile?.target ?? initialTarget
        input = ViperDPIInput(x: profile?.x ?? 1600, y: profile?.y ?? 1600)
        includePrimary = profile == nil ? !hasInitialEffect : profile?.x != nil || profile?.brightnessPercent != nil
        includeEffect = profile?.effect != nil || hasInitialEffect
        brightness = profile?.brightnessPercent ?? 50
        polling = profile?.pollingHertz
    }

    var isMouse: Bool { target == .viperV4ProDPI }
    var includesDPI: Bool { includePrimary && isMouse }
    var includesEffect: Bool { target == .huntsmanSignatureUSB && includeEffect }
    var validation: String? {
        if let message = ProfileNameValidation.message(for: name) { return message }
        if !includePrimary && !includesEffect && polling == nil { return "请至少选择一项设置。" }
        if includesDPI, input.target == nil { return input.validationMessage() ?? "请填写 X 和 Y 轴 DPI。" }
        if let polling, !target.supportedRates.contains(polling) { return "请选择此型号支持的回报率。" }
        return nil
    }

    func selectModel(_ model: ProfileDeviceTarget) {
        guard target != model else { return }
        target = model
        polling = nil
        includePrimary = true
        includeEffect = false
        if let range = target.brightnessRange, !range.contains(brightness) {
            brightness = range.lowerBound
        }
        error = nil
    }

    func makeProfile(editing existing: DeviceProfile?, effect: HuntsmanEffect?) throws -> DeviceProfile {
        if includesDPI, input.target == nil { throw ProfileLibraryError.invalidDPI }
        let axes = includesDPI ? input.target : nil
        return try DeviceProfile(id: existing?.id ?? UUID(), name: name, target: target, x: axes?.x, y: axes?.y,
                                 brightnessPercent: !isMouse && includePrimary ? brightness : nil, pollingHertz: polling,
                                 effect: includesEffect ? effect : nil,
                                 createdAt: existing?.createdAt ?? Date(), updatedAt: Date())
    }
}

struct LocalProfileEditor: View {
    let profile: DeviceProfile?
    let onSave: (DeviceProfile) throws -> Void
    private let fixedTarget: Bool
    @StateObject private var draft: ProfileEditorDraft
    @StateObject private var selection: EffectSelection
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    init(profile: DeviceProfile?, initialTarget: ProfileDeviceTarget = .viperV4ProDPI, initialEffect: HuntsmanEffect? = nil,
         onSave: @escaping (DeviceProfile) throws -> Void) {
        self.profile = profile
        self.onSave = onSave
        let seed = profile == nil && initialTarget == .huntsmanSignatureUSB ? initialEffect : nil
        fixedTarget = profile != nil || seed != nil
        _draft = StateObject(wrappedValue: ProfileEditorDraft(profile, initialTarget: initialTarget, hasInitialEffect: seed != nil))
        _selection = StateObject(wrappedValue: EffectSelection(profile?.effect ?? seed ?? .solid(.init(red: 255, green: 255, blue: 255))))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(profile == nil ? "新建本地预设" : "编辑本地预设").font(.system(size: 22, weight: .semibold))
            HStack {
                Image(systemName: draft.target.localProfileIcon)
                    .font(.system(size: 20)).frame(width: 32).foregroundStyle(RazerTheme(scheme: scheme).accent)
                if fixedTarget {
                    Text(draft.target.displayName).fontWeight(.medium)
                } else {
                    Picker("设备型号", selection: Binding(get: { draft.target }, set: { draft.selectModel($0) })) {
                        ForEach(ProfileDeviceTarget.editorTargets, id: \.self) { model in
                            Text(model.displayName).tag(model)
                        }
                    }.labelsHidden().accessibilityLabel("设备型号")
                }
            }
            TextField("预设名称，例如办公或竞技", text: $draft.name)
                .textFieldStyle(.roundedBorder).controlSize(.large).accessibilityLabel("预设名称")
            SurfaceCard {
                VStack(alignment: .leading, spacing: 14) {
                    Toggle(draft.isMouse ? "当前档 DPI" : "灯光亮度", isOn: $draft.includePrimary)
                        .toggleStyle(.checkbox).fontWeight(.medium)
                    if draft.includePrimary {
                        if draft.isMouse { dpiFields }
                        else if let range = draft.target.brightnessRange { brightnessControl(range) }
                    }
                    Divider()
                    if draft.target == .huntsmanSignatureUSB { effectControl }
                    else { pollingControl }
                }
            }
            if let error = draft.error {
                Text(error).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            } else if let issue = draft.validation, !draft.name.isEmpty {
                Text(issue).font(.caption).foregroundStyle(.orange)
            } else {
                Text("仅保存到本机。应用到设备时需另行确认。").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("保存到本地") {
                    guard canSave else { return }
                    do { try onSave(draft.makeProfile(editing: profile, effect: selection.target)) }
                    catch { draft.error = error.localizedDescription }
                }.buttonStyle(.borderedProminent).disabled(!canSave).keyboardShortcut(.defaultAction)
            }
        }.padding(28).frame(width: 482)
        .onChange(of: draft.name) { _ in draft.error = nil }
        .onChange(of: draft.input) { _ in draft.error = nil }
        .onChange(of: draft.polling) { _ in draft.error = nil }
        .onChange(of: draft.includePrimary) { _ in draft.error = nil }
        .onChange(of: draft.brightness) { _ in draft.error = nil }
        .onChange(of: draft.includeEffect) { _ in draft.error = nil }
        .onChange(of: selection.target) { _ in draft.error = nil }
    }

    private var canSave: Bool {
        draft.validation == nil && (!draft.includesEffect || selection.target != nil)
    }

    private var dpiFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                dpiField("X 轴 DPI", text: Binding(get: { draft.input.x }, set: { draft.input.editX($0) }))
                dpiField("Y 轴 DPI", text: Binding(get: { draft.input.y }, set: { draft.input.editY($0) }))
            }
            HStack {
                Toggle("联动 X/Y", isOn: Binding(get: { draft.input.axesLinked }, set: { draft.input.setLinked($0) }))
                    .toggleStyle(.checkbox).help("开启时使用 X 轴值，之后编辑任一轴会同步另一轴")
                Spacer()
                Text("100–50,000 DPI · 步进 50").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func dpiField(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            TextField("目标 DPI", text: text).textFieldStyle(.roundedBorder).accessibilityLabel(title)
        }
    }

    private func brightnessControl(_ range: ClosedRange<Int>) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "sun.min").foregroundStyle(.secondary)
            Slider(value: Binding(get: { Double(draft.brightness) }, set: { draft.brightness = Int($0.rounded()) }),
                   in: Double(range.lowerBound)...Double(range.upperBound))
                .tint(RazerTheme(scheme: scheme).accent)
                .accessibilityLabel("预设亮度").accessibilityValue("\(draft.brightness)%")
            Text("\(draft.brightness)%").monospacedDigit().frame(width: 44, alignment: .trailing)
            Stepper("微调亮度", value: $draft.brightness, in: range)
                .labelsHidden().accessibilityLabel("微调预设亮度")
        }
    }

    private var pollingControl: some View {
        HStack {
            Label("回报率", systemImage: "waveform.path").fontWeight(.medium)
            Spacer()
            Picker("回报率", selection: $draft.polling) {
                Text("不改变").tag(Int?.none)
                ForEach(draft.target.supportedRates, id: \.self) { hertz in
                    Text("\(hertz) Hz").tag(Optional(hertz))
                }
            }.labelsHidden().frame(width: 146).accessibilityLabel("预设回报率")
        }
    }

    @ViewBuilder private var effectControl: some View {
        Toggle("背光灯效", isOn: $draft.includeEffect).toggleStyle(.checkbox).fontWeight(.medium)
        if draft.includeEffect {
            EffectModePicker(selection: selection, choices: [1, 2, 3, 4])
            EffectParameters(selection: selection)
        }
    }
}
