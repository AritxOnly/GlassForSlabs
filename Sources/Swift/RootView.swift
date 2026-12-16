import SwiftUI

// MARK: - 通用组件

struct ModuleIcon: View {
    let module: AppModule
    var size: CGFloat = 52

    var body: some View {
        let assetName = "ModuleIcon_\(module.id)"
        Group {
            if let ui = UIImage(named: assetName) {
                Image(uiImage: ui)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
            } else {
                // 资源缺失时的兜底（正常打包下不会走到）
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                        .fill(Color.primary.opacity(0.12))
                    Image(systemName: module.symbol)
                        .font(.system(size: size * 0.42, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
        .accessibilityHidden(true)
    }
}

struct RootView: View {
    @EnvironmentObject private var state: AppState
    @State private var showSources = false
    @State private var selecting = false
    @State private var selectedIDs: Set<String> = []

    private func moduleRow(_ module: AppModule) -> some View {
        HStack(spacing: 14) {
            ModuleIcon(module: module, size: 40)
            Text(module.title)
            Spacer(minLength: 0)
            if let result = state.outcomes[module.id] {
                Label(result.ok ? "成功" : "失败",
                      systemImage: result.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(result.ok ? Color.green : Color.orange)
                    .accessibilityLabel(result.ok ? "最近操作成功" : "最近操作失败")
            }
        }
        .padding(.vertical, 3)
    }

    /// 批量操作：按列表顺序对已选应用依次执行现有的开关逻辑。
    private func applyBatch(on: Bool) {
        let modules = AppModule.all.filter { selectedIDs.contains($0.id) }
        guard !modules.isEmpty else { return }
        state.setToggleBatch(modules, on: on)
    }

    var body: some View {
        NavigationStack {
            List(selection: selecting ? $selectedIDs : nil) {
                Section {
                    ForEach(AppModule.all) { module in
                        if selecting {
                            moduleRow(module)
                                .contentShape(Rectangle())
                                .tag(module.id)
                        } else {
                            NavigationLink(value: module) {
                                moduleRow(module)
                            }
                        }
                    }
                } header: {
                    Label("操作前，请先完全退出目标应用", systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline.bold())
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("警告，操作前请先完全退出目标应用")
                }
            }
            .scrollEdgeEffectStyle(.soft, for: .vertical)
            .listStyle(.insetGrouped)
            .safeAreaBar(edge: .bottom) {
                if selecting {
                    VStack(spacing: 8) {
                        Text("将按列表顺序依次对已选应用执行开关，请先完全退出目标应用。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        HStack(spacing: 12) {
                            Button { applyBatch(on: true) } label: {
                                Text("批量启用").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.glassProminent)
                            Button { applyBatch(on: false) } label: {
                                Text("批量关闭").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.glass)
                        }
                        .controlSize(.large)
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                }
            }
            .environment(\.editMode, .constant(selecting ? .active : .inactive))
            .navigationTitle(selecting ? "已选 \(selectedIDs.count) 个应用" : "直板也要玻璃")
            .toolbar {
                if selecting {
                    ToolbarItem(placement: .topBarLeading) {
                        let allSelected = selectedIDs.count == AppModule.all.count
                        Button(allSelected ? "取消全选" : "全选") {
                            selectedIDs = allSelected ? [] : Set(AppModule.all.map(\.id))
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") {
                            withAnimation { selecting = false }
                        }
                    }
                } else {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            withAnimation { selecting = true }
                        } label: {
                            Label("批量操作", systemImage: "checkmark.circle")
                                .labelStyle(.iconOnly)
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showSources = true
                        } label: {
                            Label("来源与致谢", systemImage: "info.circle")
                        }
                    }
                }
            }
            .navigationDestination(for: AppModule.self) { module in
                ModuleDetailView(module: module)
            }
            .navigationDestination(isPresented: $showSources) {
                SourcesView()
            }
            .fullScreenCover(isPresented: $state.showStartupNotice) {
                StartupNoticeView()
                    .interactiveDismissDisabled()
            }
        }
    }

}

struct StartupNoticeView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                VStack(spacing: 14) {
                    Image("AppLogo")
                        .resizable()
                        .frame(width: 96, height: 96)
                        .shadow(color: .black.opacity(0.1), radius: 12, y: 5)
                        .accessibilityHidden(true)
                    Text("欢迎使用\n直板也要玻璃")
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("为每个应用单独设置液态玻璃效果。")
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                VStack(alignment: .leading, spacing: 24) {
                    notice("exclamationmark.triangle.fill", "先退出目标应用", "在多任务界面上滑关闭目标应用，设置完成后再打开，以免旧配置被写回。", tint: .orange)
                    notice("lock.shield.fill", "本机备份与恢复", "首次修改前会备份原始设置。关闭开关可尝试恢复，配置数据不会上传。")
                    notice("doc.text.fill", "开源许可", "本工具以 GPL-3.0-or-later 发布，仅供个人学习研究，请勿倒卖。")
                }
            }
            .frame(maxWidth: 520)
            .padding(28)
            .padding(.top, 16)
            .frame(maxWidth: .infinity)
        }
        .scrollEdgeEffectStyle(.soft, for: .vertical)
        .safeAreaBar(edge: .bottom) {
            Button {
                state.acknowledgeNotice()
            } label: {
                Text("开始使用").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .frame(maxWidth: 520)
            .padding()
        }
    }

    private func notice(_ icon: String, _ title: String, _ message: String, tint: Color = .accentColor) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(tint)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline)
                Text(message).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
