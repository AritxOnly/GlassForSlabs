import SwiftUI

struct ModuleDetailView: View {
    @EnvironmentObject private var state: AppState
    let module: AppModule
    @State private var option = 0
    @State private var showFullLog = false
    @State private var isOn = false
    @State private var xhsMode = 1

    private var stateKey: String { "ZBEnabled_\(module.id)" }

    private var outcome: OperationOutcome? { state.outcomes[module.id] }
    private var running: Bool { state.isRunning(module) }
    private var logText: String { state.logs[module.id] ?? "" }

    var body: some View {
        Form {
            if module.kind == .tiktok {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("暂时不生效", systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline.bold())
                            .foregroundStyle(.orange)
                            .accessibilityLabel("提示：TikTok 液态玻璃暂时不生效")
                        Text("TikTok 的液态玻璃暂时无法生效，入口保留，等待修复。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }
            Section {
                HStack(spacing: 14) {
                    ModuleIcon(module: module, size: 48)
                    Text("请先完全退出\(module.title)，设置后再重新打开。")
                        .font(.subheadline)
                }
                optionCard
                Toggle("液态玻璃", isOn: Binding(
                    get: { isOn },
                    set: { newValue in setSwitch(newValue) }
                ))
                .disabled(running)
                Button {
                    state.run(module, action: .inspect, option: option)
                } label: {
                    Label("检查当前状态", systemImage: "magnifyingglass")
                }
                .disabled(running)
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("关闭时优先恢复原始设置。")
                    switch module.kind {
                    case .xhs:
                        Text(xhsMode == 1
                            ? "直板优化版保留首页、底栏、消息、我的和直播的玻璃效果，笔记、搜索和视频使用直板布局。"
                            : "全局版开启所有已识别的玻璃效果。")
                        if isOn { Text("更改模式后，关闭再开启才会生效。") }
                    case .qq: Text("QQ 9.3.95 需要 iOS 27 或更高版本，不支持 SE 机型。")
                    case .dp: Text("开启后会锁定配置文件，还原时解锁。")
                    case .wechat: Text("开启后会锁定当前账号的缓存，还原时解锁。")
                    case .jd: Text("开启后会锁定灰度配置文件。")
                    case .x: Text("各账号单独设置，切换账号后请重新检查。")
                    case .tiktok: Text("如未找到配置，请先启动 TikTok，再退出并检查当前状态。")
                    default: EmptyView()
                    }
                }
            }

            if let outcome {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label {
                            Text(outcome.ok ? "操作成功" : "操作未完成").font(.headline)
                        } icon: {
                            Image(systemName: outcome.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(outcome.ok ? Color.green : Color.orange)
                        }
                        Text(outcome.message).font(.subheadline).textSelection(.enabled)
                        Text(outcome.date, style: .time).font(.footnote).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            }

            Section {
                DisclosureGroup("配置说明") {
                    Text(module.detail)
                    ForEach(Array(module.notes.enumerated()), id: \.offset) { _, note in
                        Text(note).foregroundStyle(.secondary)
                    }
                }
                if !logText.isEmpty || outcome != nil {
                    DisclosureGroup("操作日志") {
                        if logText.count > 600 {
                            Button(showFullLog ? "收起" : "展开全部") {
                                withAnimation(.easeInOut(duration: 0.2)) { showFullLog.toggle() }
                            }
                        }
                        let shown = (showFullLog || logText.count <= 1800) ? logText : String(logText.suffix(1800))
                        Text(shown.isEmpty ? "（无日志）" : shown)
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
                    }
                }
            }
        }
        .scrollEdgeEffectStyle(.soft, for: .vertical)
        .navigationTitle(module.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            isOn = state.enabledStates[module.id] ?? UserDefaults.standard.bool(forKey: stateKey)
            state.run(module, action: .inspect, option: option)
        }
        .onChange(of: state.enabledStates[module.id]) { _, newValue in
            if let newValue { isOn = newValue }
        }
        .onChange(of: option) { _, _ in
            state.run(module, action: .inspect, option: option)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if running {
                    ProgressView()
                }
            }
        }
    }

    @ViewBuilder
    private var optionCard: some View {
        if module.kind == .xhs {
            Picker(isOn ? "下次开启模式" : "开启模式", selection: $xhsMode) {
                Text("直板优化版（推荐）").tag(1)
                Text("全局版").tag(0)
            }
            .pickerStyle(.menu)
            .disabled(running)
        } else if module.kind == .tiktok {
            optionPicker(title: "开启模式", options: ["全开", "仅底栏"])
        }
    }

    private func optionPicker(title: String, options: [String]) -> some View {
        Picker(title, selection: $option) {
            ForEach(Array(options.enumerated()), id: \.offset) { idx, text in
                Text(text).tag(idx)
            }
        }
        .pickerStyle(.menu)
        .disabled(running)
    }

    private func setSwitch(_ on: Bool) {
        guard !running else { return }
        let selectedOption = module.kind == .xhs && on ? xhsMode : option
        let prev = isOn
        isOn = on
        state.setToggle(module, on: on, option: selectedOption) { ok in
            if ok {
                UserDefaults.standard.set(on, forKey: stateKey)
            } else {
                isOn = prev
            }
        }
    }
}
