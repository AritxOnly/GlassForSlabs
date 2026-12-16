import SwiftUI

// MARK: - 模块定义

enum ModuleKind: String, Hashable {
    case qq, wechat, x, jd, weibo, taobao, bili, dp, xhs, tiktok
}

enum ModuleAction {
    case inspect
    case enable
    case disable
    case restore
}

struct AppModule: Identifiable, Hashable {
    let id: String
    let kind: ModuleKind
    let title: String
    let subtitle: String
    let tag: String
    let detail: String
    let symbol: String
    let colors: [Color]
    let notes: [String]
    /// 固定的目标 App 包名（同一 App 的国内 / 国际版拆成两个模块时使用）；为空则按 option 选择。
    var bundleID: String? = nil

    static let allModules: [AppModule] = [
        AppModule(
            id: "qq", kind: .qq, title: "QQ",
            subtitle: "按 QQ 号写入偏好 · 兼容旧版 MMKV",
            tag: "让日常交流多一点通透",
            detail: "按 QQ 号改写偏好 plist 的 qq_liquid_glass_enabled_<uin>（QQ 9.3.95 的 NSUserDefaults 开关），并兼容双写旧版 MMKV 键；首次操作保存原始状态，还原时按账号恢复。",
            symbol: "bubble.left.and.bubble.right.fill",
            colors: [Color(red: 0.20, green: 0.72, blue: 0.98), Color(red: 0.10, green: 0.45, blue: 0.95)],
            notes: ["偏好文件：Library/Preferences/com.tencent.mqq.plist",
                    "开关键：qq_liquid_glass_enabled_<uin>（NSUserDefaults 布尔值）",
                    "兼容键：Documents/mmkv/<uin>_mmkv.UnitedConfig.storage 的 qq_liquid_glass_enabled_key_switch",
                    "QQ 9.3.95 需 iOS 27 及以上、非 SE 机型；请先完全退出 QQ 再操作。"]
        ),
        AppModule(
            id: "wechat", kind: .wechat, title: "微信",
            subtitle: "按账号缓存开启 · Duo 搜索样式",
            tag: "熟悉的聊天，轻盈的新样式",
            detail: "整合 WCLab 的微信实验缓存引擎，写入 clicfg_ios26_redesign_enabled（液态玻璃界面）；首次操作保存原始状态快照，关闭时解锁并还原。",
            symbol: "message.fill",
            colors: [Color(red: 0.18, green: 0.82, blue: 0.38), Color(red: 0.05, green: 0.58, blue: 0.28)],
            notes: ["数据位置：Library/Caches/<账号哈希>/mmexpt（exptappkey.cache / exptappitem.cache）",
                    "实验键：clicfg_ios26_redesign_enabled（液态玻璃界面）",
                    "写入后锁定缓存防微信回写；关闭时解锁并还原原始值",
                    "请先完全退出微信（上滑结束进程）后再操作。"]
        ),
        AppModule(
            id: "x", kind: .x, title: "X",
            subtitle: "12.52 灰度 override · 启动重算门控",
            tag: "让时间线多一点通透",
            detail: "按 X 12.52 的 TFSFeatureSwitches 读取链，改写 app.featureswitches.4.<accountID> 归档中的 overrideConfig.values.ios_liquid_glass_redesign_enabled = true（另写 dummy_test1 校验标记）。12.52 在启动与切换账号时由 T1LiquidGlassGateInstaller 读取该 feature switch 并重算 XAppearance 内存门控，overrideConfig 优先级高于服务端 config 与内嵌默认值；仅开启主开关，不启用 quick composer、post zoom 等子开关。偏好键 T1LiquidGlassRedesignPersistedGate 仅兼容旧版，12.52 不再读取。",
            symbol: "xmark",
            colors: [Color(red: 0.16, green: 0.17, blue: 0.20), Color(red: 0.02, green: 0.02, blue: 0.03)],
            notes: ["数据位置：Documents/com.twitter.TFSFeatureSwitches.config",
                    "归档 overrideConfig 键：ios_liquid_glass_redesign_enabled（最高优先级）、dummy_test1 校验标记",
                    "12.52 启动/切号时实时读取开关并只写内存门控；偏好文件 Library/Preferences/com.atebits.Tweetie2.plist 的 T1LiquidGlassRedesignPersistedGate 仅兼容 12.51 及更早版本",
                    "每个 X 账号独立判断，操作前请先完全退出 X，写入后重新打开生效。"]
        ),
        AppModule(
            id: "jd", kind: .jd, title: "京东",
            subtitle: "主题 + 灰度 + 偏好导航 · 锁定灰度文件",
            tag: "让熟悉的底栏轻盈悬浮",
            detail: "按京东 16.2.50 的玻璃判定与玻璃助手 1.5.6 的写入模型，同时写入三处配置：主题缓存 result 导航字段、灰度文件 GlassEffectAdapter.Switch.enable 与 JDTabBar.AINavStartVersion.value、偏好中的 JDTabBar_theme_nextNavType 导航字典。开启时只对灰度文件及其目录标记不可变，避免京东下次启动写回。作用于当前京东安装，不区分登录账号。",
            symbol: "cart.fill",
            colors: [Color(red: 0.95, green: 0.24, blue: 0.24), Color(red: 0.78, green: 0.08, blue: 0.10)],
            notes: ["主题文件：Library/Caches/JDUCTheme/JDThemeAssistant_currentCustomThemeInfo.plist（result.navType / navStyle / nextNavType / nextNavStyle）",
                    "灰度文件：Library/Caches/JDMobileConfig/JDMobileConfigFile.plist（GlassEffectAdapter.Switch.enable、JDTabBar.AINavStartVersion.value）",
                    "偏好文件：Library/Preferences/com.360buy.jdmobile.plist（JDTabBar_theme_nextNavType 字典）",
                    "版本号取自偏好 plist 的 com.jd.kll.appVersion 等键；开启时 JDTabBar.AINavStartVersion.value 写当前版本串，关闭写 0.0.0",
                    "关闭写入关闭值；还原恢复首次保存的原始字段，保留其他配置的后续变化",
                    "请先完全退出京东再操作，写入后重新打开生效。"]
        ),
        AppModule(
            id: "weibo", kind: .weibo, title: "微博",
            subtitle: "WBAB2 实验表 · 账号优先双字典",
            tag: "打开本地的液态玻璃实验",
            detail: "按微博 16.12.1（WBAB2 SDK）实际读取路径改写 Library/Preferences 下的实验配置：登录时只读 <uid>_WBAB2Configuration.plist（账号来自 com.sina.weibo.plist 的 WBLatestAccountUserID），未登录才读 WBAB2GlobalConfiguration.plist。把 server 字典（WBAB2ServerABDictionaryConfiguration）与 manual 字典（1612010_WBAB2DataManual，最高优先级）里的 p_current_liquidGlass_tab_enable 写成 \"true\"、feature_use_liquidGlass_tab_disable 写成 \"false\"，并从版本字典 WBAB2ServerValidVersionConfiguration 移除这两个键（值大于 \"GC1\" 会让实验读取失效）。当前账号配置不存在时会补建，首次操作保存逐文件快照，写入后冻结缓存文件。",
            symbol: "text.bubble.fill",
            colors: [Color(red: 1.00, green: 0.55, blue: 0.20), Color(red: 0.92, green: 0.26, blue: 0.16)],
            notes: ["主开关：p_current_liquidGlass_tab_enable（policy:2，写 \"true\" 开启）",
                    "禁用开关：feature_use_liquidGlass_tab_disable（policy:2，必须写 \"false\" 才启用玻璃）",
                    "生效配置：登录后只读 <uid>_WBAB2Configuration.plist；未登录读 WBAB2GlobalConfiguration.plist",
                    "合并优先级：server < push < rescue < manual；写入 WBAB2ServerABDictionaryConfiguration 与 1612010_WBAB2DataManual，并清理版本字典里的同键",
                    "适配微博 16.12.1（WBAB2 SDK）；旧版键 p_feed_detail_dyna_bottom_bar_glass_search_enable、p_enable_feed_detail_glass_height 仅在原文件已存在时更新",
                    "实验键与 AB 文件布局来自 WBDuoGlass（QQ1828848182，GPL-3.0）。"]
        ),
        AppModule(
            id: "taobao", kind: .taobao, title: "淘宝",
            subtitle: "改用系统的液态玻璃底栏",
            tag: "DeprecatedSystemTabV2 = false",
            detail: "改写 Documents/orange_storage 下的 TBUIKitConfig 与 launch 缓存：开启时把 DeprecatedSystemTabV2、enableIPadCustomTabBar、enableFoldableCustomTabBar 写成字符串 \"false\"，其余三个键写成 \"true\"；关闭时写入对应的默认值。不区分登录账号。",
            symbol: "bag.fill",
            colors: [Color(red: 1.00, green: 0.48, blue: 0.12), Color(red: 0.92, green: 0.20, blue: 0.06)],
            notes: ["配置位置：Documents/orange_storage/orange_config_<a>_<b>_TBUIKitConfig.json",
                    "启动缓存：orange_launch_configs_<a>_<b>.json（按配置文件名定位并替换对应对象）",
                    "开启值：DeprecatedSystemTabV2 / enableIPadCustomTabBar / enableFoldableCustomTabBar = \"false\"；enableLiquidGlassOverlayTouchPriority / enablePreserveSystemTabbarContainer / enableSystemTabBarStackedLayout = \"true\"",
                    "取值与改写流程参考玻璃助手 1.5.6；请先完全退出淘宝再操作。",
                    "首次写入前完整备份到 Documents/Backups/Taobao/manifest.plist。"]
        ),
        AppModule(
            id: "bili", kind: .bili, title: "哔哩哔哩",
            subtitle: "国内版 · 自适应布局底栏",
            tag: "让底栏更通透",
            detail: "改写 dd_core_data.plist 的 dd.adaptive_layout.enabled，并把当前机型（iPhone19,4 兼容项，999999）写入 adaptive_layout.ios_models；写入前校验结构，失败自动回滚。国内版与国际版各自独立，互不影响。",
            symbol: "play.tv.fill",
            colors: [Color(red: 0.10, green: 0.72, blue: 0.90), Color(red: 0.02, green: 0.48, blue: 0.78)],
            notes: ["包名：tv.danmaku.bilianime（国内版）",
                    "目标文件：Library/Preferences/dd_core_data.plist",
                    "备份文件：Library/Preferences/dd_core_data.glassbackup.plist",
                    "写入前校验结构，失败自动回滚；开启后请完全退出哔哩哔哩再重新打开。"],
            bundleID: "tv.danmaku.bilianime"
        ),
        AppModule(
            id: "biliIntl", kind: .bili, title: "bilibili",
            subtitle: "国际版 · 自适应布局底栏",
            tag: "海外版底栏也通透",
            detail: "改写 dd_core_data.plist 的 dd.adaptive_layout.enabled，并把当前机型（iPhone19,4 兼容项，999999）写入 adaptive_layout.ios_models；写入前校验结构，失败自动回滚。与国内版配置互相独立。",
            symbol: "globe.americas.fill",
            colors: [Color(red: 1.00, green: 0.47, blue: 0.66), Color(red: 0.95, green: 0.25, blue: 0.50)],
            notes: ["包名：com.bilibili.inter（国际版 6.10.1）",
                    "目标文件：Library/Preferences/dd_core_data.plist",
                    "备份文件：Library/Preferences/dd_core_data.glassbackup.plist",
                    "国际版 6.10.1 二进制已复核：dd.adaptive_layout.enabled、adaptive_layout.ios_models、dd_core_data 均存在。",
                    "写入前校验结构，失败自动回滚；开启后请完全退出 bilibili 再重新打开。"],
            bundleID: "com.bilibili.inter"
        ),
        AppModule(
            id: "dp", kind: .dp, title: "大众点评",
            subtitle: "Halo 配置补丁",
            tag: "为底栏打开液态玻璃",
            detail: "定位 dp_halo_config_storage 下的 Halo_cip_key_newparam，把 enable_home_liquid_tabbar 的布尔值从 false 改为 true；写入前备份原文件并冻结目标。",
            symbol: "fork.knife",
            colors: [Color(red: 1.00, green: 0.45, blue: 0.30), Color(red: 0.90, green: 0.16, blue: 0.16)],
            notes: ["目标文件：Documents/com.cipstorage.archiver/public/dp_halo_config_storage/com.tumblr.TMDiskCache./Halo_cip_key_newparam",
                    "备份位置：Documents/Backups/DP/Halo_backup_original.bplist",
                    "补丁后文件会被标记为不可改（UF_IMMUTABLE），还原时会自动解冻。",
                    "请先完全退出大众点评后再操作。"]
        ),
        AppModule(
            id: "xhs", kind: .xhs, title: "小红书",
            subtitle: "全局版 / 直板优化版",
            tag: "让浏览多一点轻盈",
            detail: "同时写入 representation JSON 与 MMKV v3：打开已识别的玻璃开关，并把当前直板机型（如 iPhone 17 Pro）写入折叠机型数组 ios_device_foldable_arr——9.59.1 里全局玻璃与原生底栏玻璃都要求 XYDevice.isFoldable 为真。全局版打开全部开关，直板优化版关闭笔记 / 搜索 / 视频等 Duo 布局开关。",
            symbol: "book.fill",
            colors: [Color(red: 1.00, green: 0.24, blue: 0.32), Color(red: 0.85, green: 0.08, blue: 0.20)],
            notes: ["配置 JSON：Documents/XYStorageCoreRoot/Infra/storage.infra.configCenter/Files/storage.infra.configCenter.representation",
                    "MMKV：.../KVPairs/specialCharacter/c79ecfc23ec6bfdefa17a0faa8d3e7aa（及 .crc）",
                    "折叠判定键：ios_device_foldable_arr（representation JSON 写原生字符串数组，MMKV 写 NSKeyedArchiver 归档）+ ios_device_foldable_use_once = true（默认 true，进程内只算一次）",
                    "写入前校验 JSON 与 MMKV 一致性、CRC 与序列号；失败自动回滚。",
                    "配置键与机型映射已按 9.59.1 / 9591806 二进制复核（88 项 identifierTransform）；请先完全退出小红书再写入，再重新打开。"]
        ),
        AppModule(
            id: "tiktok", kind: .tiktok, title: "TikTok",
            subtitle: "全开 / 仅底栏 · 48.2.0 配置键",
            tag: "让国际版底栏也悬浮通透",
            detail: "按 TikTok 48.2.0（com.zhiliaoapp.musically）MusicallyCore 二进制中 TTKTabBarLiquidGlassConfig / TUXLiquidGlass 读取的设置键写入液态玻璃配置：优先底栏主开关 ttk_tabbar_liquid_glass_enabled，全开模式再尝试 tux_liquid_glass_enabled 及其他界面玻璃开关。首次操作自动备份命中文件，可随时还原。",
            symbol: "music.note",
            colors: [Color(red: 0.16, green: 0.94, blue: 0.88), Color(red: 0.98, green: 0.15, blue: 0.32)],
            notes: ["包名：com.zhiliaoapp.musically（TikTok 国际版 48.2.0）",
                    "底栏主开关：ttk_tabbar_liquid_glass_enabled（TTKTabBarLiquidGlassConfig.liquidGlassABEnabled）",
                    "配套底栏键：ttk_tabbar_non_fullscreen_liquid_glass_enabled、ttk_tabbar_fold_screen_liquid_glass_enabled",
                    "全开追加：tux_liquid_glass_enabled 及 feed / inbox / story / studio 等界面玻璃键",
                    "启动 TikTok 后回到本页点“检查当前状态”，会扫描并定位真实配置存储位置。",
                    "请先完全退出 TikTok 再操作，写入后重新打开生效。"]
        ),
    ]

    /// 当前界面启用的模块：哔哩哔哩（国内版）、bilibili（国际版）、大众点评、微信、QQ、小红书、淘宝、TikTok、微博、京东，以及按 X 12.52 反汇编结果适配的 X。
    static let all: [AppModule] = allModules.filter { $0.kind == .bili || $0.kind == .dp || $0.kind == .wechat || $0.kind == .qq || $0.kind == .xhs || $0.kind == .taobao || $0.kind == .tiktok || $0.kind == .weibo || $0.kind == .jd || $0.kind == .x }

    /// 暂时移除、后续逐个恢复适配的模块（当前全部已启用）。
    static let pausedModules: [AppModule] = allModules.filter { $0.kind != .bili && $0.kind != .dp && $0.kind != .wechat && $0.kind != .qq && $0.kind != .xhs && $0.kind != .taobao && $0.kind != .tiktok && $0.kind != .weibo && $0.kind != .jd && $0.kind != .x }
}

// MARK: - 结果与状态

struct OperationOutcome: Identifiable, Equatable {
    let id = UUID()
    let ok: Bool
    let message: String
    let date: Date
}

@MainActor
final class AppState: ObservableObject {
    @Published var outcomes: [String: OperationOutcome] = [:]
    @Published var logs: [String: String] = [:]
    @Published var running: Set<String> = []
    @Published var enabledStates: [String: Bool] = [:]
    @Published var showStartupNotice: Bool = !UserDefaults.standard.bool(forKey: "ZBStartupNoticeAcknowledged")

    init() {
        // 更换 Bundle ID 后，把旧 App 容器里的原始备份迁到新容器。
        DispatchQueue.global(qos: .utility).sync {
            ZBMigrateLegacyBackups()
        }
        // 调试自检：`-zb-selftest <模块序号>` 启动后自动检查该模块（仅用于排障）。
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-zb-selftest") {
            let idx = (i + 1 < args.count) ? (Int(args[i + 1]) ?? 0) : 0
            let module = AppModule.all[min(max(idx, 0), AppModule.all.count - 1)]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.run(module, action: .inspect)
            }
        }
        if let i = args.firstIndex(of: "-zb-off") {
            let idx = (i + 1 < args.count) ? (Int(args[i + 1]) ?? 0) : 0
            let module = AppModule.all[min(max(idx, 0), AppModule.all.count - 1)]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                guard let self else { return }
                self.run(module, action: .restore) { [weak self] ok in
                    print("selftest-off \(module.id) ok=\(ok)")
                    self?.enabledStates[module.id] = !ok
                }
            }
        }
    }

    func acknowledgeNotice() {
        UserDefaults.standard.set(true, forKey: "ZBStartupNoticeAcknowledged")
        showStartupNotice = false
    }

    func isRunning(_ module: AppModule) -> Bool { running.contains(module.id) }

    func run(_ module: AppModule, action: ModuleAction, option: Int = 0, completion: ((Bool) -> Void)? = nil) {
        guard !running.contains(module.id) else { return }
        running.insert(module.id)
        DispatchQueue.global(qos: .userInitiated).async {
            let log = NSMutableString()
            let result: ZBResult
            switch module.kind {
            case .qq:
                switch action {
                case .inspect: result = ZBQQStore.inspect(withLog: log)
                case .enable: result = ZBQQStore.setEnabled(true, log: log)
                case .disable: result = ZBQQStore.setEnabled(false, log: log)
                case .restore: result = ZBQQStore.restoreLog(log)
                }
            case .wechat:
                switch action {
                case .inspect: result = ZBWeChatStore.inspect(withLog: log)
                case .enable: result = ZBWeChatStore.setEnabled(true, log: log)
                case .disable: result = ZBWeChatStore.setEnabled(false, log: log)
                case .restore: result = ZBWeChatStore.restoreLog(log)
                }
            case .x:
                switch action {
                case .inspect: result = ZBXStore.inspect(withLog: log)
                case .enable: result = ZBXStore.setEnabled(true, log: log)
                case .disable: result = ZBXStore.setEnabled(false, log: log)
                case .restore: result = ZBXStore.restoreLog(log)
                }
            case .jd:
                switch action {
                case .inspect: result = ZBJDStore.inspect(withLog: log)
                case .enable: result = ZBJDStore.setEnabled(true, log: log)
                case .disable: result = ZBJDStore.setEnabled(false, log: log)
                case .restore: result = ZBJDStore.restoreLog(log)
                }
            case .weibo:
                switch action {
                case .inspect: result = ZBWeiboStore.inspect(withLog: log)
                case .enable: result = ZBWeiboStore.setEnabled(true, log: log)
                case .disable: result = ZBWeiboStore.setEnabled(false, log: log)
                case .restore: result = ZBWeiboStore.restoreLog(log)
                }
            case .taobao:
                switch action {
                case .inspect: result = ZBTaobaoStore.inspect(withLog: log)
                case .enable: result = ZBTaobaoStore.setEnabled(true, log: log)
                case .disable: result = ZBTaobaoStore.setEnabled(false, log: log)
                case .restore: result = ZBTaobaoStore.restoreLog(log)
                }
            case .bili:
                let bundle = module.bundleID ?? (option == 1 ? "com.bilibili.inter" : "tv.danmaku.bilianime")
                switch action {
                case .inspect: result = ZBBiliStore.inspectBundle(bundle, log: log)
                case .enable: result = ZBBiliStore.performBundle(bundle, restore: false, log: log)
                case .disable, .restore: result = ZBBiliStore.performBundle(bundle, restore: true, log: log)
                }
            case .dp:
                switch action {
                case .inspect: result = ZBDPStore.inspectLog(log)
                case .enable: result = ZBDPStore.applyLog(log)
                case .disable, .restore: result = ZBDPStore.restoreLog(log)
                }
            case .xhs:
                switch action {
                case .inspect: result = ZBXHSStore.inspect(withLog: log)
                case .enable: result = ZBXHSStore.applyMode(option, log: log)
                case .restore: result = ZBXHSStore.restoreLog(log)
                default: result = ZBXHSStore.inspect(withLog: log)
                }
            case .tiktok:
                switch action {
                case .inspect: result = ZBTikTokStore.inspect(withLog: log)
                case .enable: result = ZBTikTokStore.applyMode(option, log: log)
                case .disable, .restore: result = ZBTikTokStore.restoreLog(log)
                }
            }
            let outcome = OperationOutcome(ok: result.ok, message: result.message, date: Date())
            let logText = result.log
            let enabledInfo = (result.info["enabled"] as? NSNumber)?.boolValue
            DispatchQueue.main.async {
                self.outcomes[module.id] = outcome
                self.logs[module.id] = logText
                if let enabledInfo {
                    self.enabledStates[module.id] = enabledInfo
                    UserDefaults.standard.set(enabledInfo, forKey: "ZBEnabled_\(module.id)")
                }
                self.running.remove(module.id)
                UINotificationFeedbackGenerator().notificationOccurred(result.ok ? .success : .error)
                completion?(result.ok)
            }
        }
    }

    /// 开关：打开 → 开启液态玻璃；关闭 → 恢复旧版（优先还原原始备份，无备份时退回关闭灰度写入）。
    func setToggle(_ module: AppModule, on: Bool, option: Int, completion: @escaping (Bool) -> Void) {
        guard !running.contains(module.id) else { return }
        if on {
            run(module, action: .enable, option: option, completion: completion)
            return
        }
        run(module, action: .restore, option: option) { [weak self] ok in
            guard let self else { completion(ok); return }
            if ok {
                self.enabledStates[module.id] = on
                UserDefaults.standard.set(on, forKey: "ZBEnabled_\(module.id)")
                completion(true)
                return
            }
            let canDisable: Bool
            switch module.kind {
            case .qq, .wechat, .x, .jd, .weibo, .taobao: canDisable = true
            default: canDisable = false
            }
            if canDisable {
                self.run(module, action: .disable, option: option) { [weak self] ok2 in
                    if ok2 {
                        self?.enabledStates[module.id] = on
                        UserDefaults.standard.set(on, forKey: "ZBEnabled_\(module.id)")
                    }
                    completion(ok2)
                }
            } else {
                completion(false)
            }
        }
    }

    // MARK: - 批量操作

    /// 批量开关进行中，避免重复触发。
    private var batchRunning = false

    /// 批量操作使用的模式参数，与各应用详情页的默认值保持一致。
    private func batchOption(for module: AppModule, on: Bool) -> Int {
        switch module.kind {
        case .xhs: return on ? 1 : 0   // 1 = 直板优化版
        case .tiktok: return 0          // 0 = 全开
        default: return 0
        }
    }

    /// 批量开关：按列表顺序对选中的应用依次调用现有的开关逻辑（setToggle），单个失败不中断后续。
    func setToggleBatch(_ modules: [AppModule], on: Bool) {
        guard !batchRunning else { return }
        let queue = modules.filter { !running.contains($0.id) }
        guard !queue.isEmpty else { return }
        batchRunning = true
        runBatchStep(queue, index: 0, on: on)
    }

    private func runBatchStep(_ queue: [AppModule], index: Int, on: Bool) {
        guard index < queue.count else {
            batchRunning = false
            return
        }
        let module = queue[index]
        guard !running.contains(module.id) else {
            // 该应用正在操作中，本次批量直接跳过，避免与现有操作冲突。
            runBatchStep(queue, index: index + 1, on: on)
            return
        }
        setToggle(module, on: on, option: batchOption(for: module, on: on)) { [weak self] ok in
            guard let self else { return }
            self.recordBatchResult(module, ok: ok, on: on)
            self.runBatchStep(queue, index: index + 1, on: on)
        }
    }

    /// 批量结果记录：与详情页开关保持一致，成功后同步「ZBEnabled_<id>」偏好。
    private func recordBatchResult(_ module: AppModule, ok: Bool, on: Bool) {
        guard ok else { return }
        UserDefaults.standard.set(on, forKey: "ZBEnabled_\(module.id)")
    }

}
