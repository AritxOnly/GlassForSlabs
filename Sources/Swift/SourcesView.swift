import SwiftUI
import UIKit

struct SourcesView: View {
    private var noticeText: String {
        guard let path = Bundle.main.path(forResource: "OpenSourceNotice", ofType: "txt"),
              let s = try? String(contentsOfFile: path, encoding: .utf8) else {
            return "开源许可全文见应用包内 OpenSourceNotice.txt 与 LICENSE。"
        }
        return s
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    Group {
                        if let path = Bundle.main.path(forResource: "AppLogo", ofType: "png"),
                           let logo = UIImage(contentsOfFile: path) {
                            Image(uiImage: logo).resizable().scaledToFit()
                        } else {
                            Image(systemName: "switch.2").font(.title).foregroundStyle(.tint)
                        }
                    }
                    .frame(width: 60, height: 60)
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(.primary.opacity(0.12))
                    }
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("直板也要玻璃").font(.headline)
                        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                            Text("版本 \(version)").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
            } footer: {
                Text("配置仅在本机修改，不联网、不上传数据。")
            }
            Section("上游项目与资料") {
                creditRow(icon: "bubble.left.and.bubble.right.fill", title: "WCLab", by: "huami1314 · GPL-3.0-only",
                          desc: "微信液态玻璃模块整合自 WCLab：使用其 ExptStore / WCLabExptEngine 读写 exptappkey.cache / exptappitem.cache，写入 clicfg_ios26_redesign_enabled，写入后锁定缓存、关闭时还原原始状态。",
                          url: "https://github.com/huami1314/WCLab")
                creditRow(icon: "square.stack.3d.up.fill", title: "WCDuoGlass", by: "PIE-xu · GPL-3.0-or-later",
                          desc: "QQ 等模块的访问授权与实验键读写参考实现；本工具的混合沙盒访问后端参考了其思路。",
                          url: "https://github.com/PIE-xu/WCDuoGlass")
                creditRow(icon: "magnifyingglass", title: "worse_query", by: "Taj C · GPL-3.0-or-later",
                          desc: "旧版沙盒扩展查询实现，本工具原样保留其 worse_query.h/.m 作为回退访问通道。",
                          url: nil)
                creditRow(icon: "key.fill", title: "hotd0g", by: "Simon Münch · GPL-3.0-or-later",
                          desc: "基于系统服务取得数据容器与相册路径访问权限的访问层；本工具以 hotd0g 为主路由，并保留原样接口。",
                          url: nil)
                creditRow(icon: "text.bubble.fill", title: "WBDuoGlass", by: "QQ1828848182 · GPL-3.0",
                          desc: "微博实验键（p_current_liquidGlass_tab_enable 等）与 AB 文件布局来自该作者仓库（提交 bf63d63），本工具微博模块复用其 WBABStore。",
                          url: "https://github.com/QQ1828848182/WBDuoGlass")
                creditRow(icon: "slider.horizontal.3", title: "玻璃助手 1.5.6", by: "界面参考 · 基于 WCDuoGlass",
                          desc: "本工具的整体交互与信息架构参考玻璃助手；QQ / X / 京东 / 淘宝模块的行为依据其公开可观测的配置读写流程重新实现。",
                          url: nil)
                creditRow(icon: "switch.2", title: "RedGlassSwitch 公开配置资料", by: "9.58 profile + 9.59.1 二进制复核",
                          desc: "小红书模块的配置键与 MMKV v3 存储格式来自 RedGlassSwitch 的 activation-profile / phone-profile；9.59.1（9591806）已复核：34 个布尔键全部存在，identifierTransform 机型映射 88 项（iPhone19,4 → iPhone Duo），并确认 XYLiquidGlass.enable 与 XYTabbarController.useLiquidGlass 都依赖 XYDevice.isFoldable。",
                          url: nil)
                creditRow(icon: "square.grid.2x2.fill", title: "Bilibili-GlassHelper / DP-GlassHelper", by: "本地既有模块",
                          desc: "B 站 dd_core_data 补丁逻辑与大众点评 Halo 补丁逻辑从本地既有模块源码移植而来。",
                          url: nil)
            }
            Section {
                DisclosureGroup {
                    Text("目标应用的名称、标识与界面样式归各自权利人所有；本工具仅修改本机已安装应用的本地配置。")
                    Text("App 图标使用各应用在 App Store 的官方商品图（仅用于标识对应应用）；QQ 动画资源清单沿用玻璃助手内置资源（来源 QQ 9.3.90.610），相关权利属于各自权利人。")
                    Text("本工具不包含任何第三方广告、统计或联网 SDK。")
                } label: {
                    Label("数据与资源来源", systemImage: "externaldrive.fill")
                }
                DisclosureGroup {
                    Text("直板也要玻璃 以 GPL-3.0-or-later 发布。完整许可证文本见应用包内 LICENSE；本应用的修改源码、OpenSourceNotice.txt 与 IPA 一同提供。上游访问授权模块（hotd0g、worse_query）保持原样。")
                    Text("上游 WCLab 为 GPL-3.0-only；WCDuoGlass 为 GPL-3.0-or-later；worse_query 为 GPL-3.0-or-later；WBDuoGlass 为 GPL-3.0。再分发时请保留原有许可证、版权声明与 App Groups 权限。")
                } label: {
                    Label("开源许可", systemImage: "checkmark.seal")
                }
                DisclosureGroup {
                    Text(noticeText).font(.footnote.monospaced()).textSelection(.enabled)
                } label: {
                    Label("开源声明原文", systemImage: "doc.text")
                }
            }
        }
        .scrollEdgeEffectStyle(.soft, for: .vertical)
        .navigationTitle("来源与致谢")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func creditRow(icon: String, title: String, by: String, desc: String, url: String?) -> some View {
        DisclosureGroup {
            Text(desc).font(.subheadline)
            if let url, let link = URL(string: url) {
                Link(destination: link) {
                    Label("查看项目", systemImage: "arrow.up.right.square")
                }
            }
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                    Text(by).font(.footnote).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: icon).foregroundStyle(.tint)
            }
        }
    }
}
