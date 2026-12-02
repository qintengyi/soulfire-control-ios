import SwiftUI
import UIKit

// MARK: - Bot 详情控制台

struct BotDetailView: View {
    @Environment(AppViewModel.self) private var appVM
    @Environment(\.scenePhase) private var scenePhase
    let instanceId: String
    let bot: BotListEntry

    @State private var vm: BotDetailViewModel?
    @State private var showInventorySheet = false

    var body: some View {
        Group {
            if let vm {
                detailContent(vm)
            } else {
                ProgressView()
            }
        }
        .navigationTitle(bot.accountName ?? "Bot")
        .navigationBarTitleDisplayMode(.inline)
        .background(MCTheme.background.ignoresSafeArea())
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showInventorySheet = true
                    // 进入 sheet 时若背包未加载则自动拉一次
                    if let vm, vm.inventory == nil {
                        Task { await vm.loadInventory() }
                    }
                } label: {
                    Image(systemName: "backpack.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(MCTheme.diamond)
                }
            }
        }
        .sheet(isPresented: $showInventorySheet) {
            if let vm {
                InventorySheet(vm: vm)
            }
        }
        .task {
            if vm == nil {
                let newVM = BotDetailViewModel(instanceId: instanceId, botId: bot.profileId)
                vm = newVM
                await newVM.loadBot()
                newVM.startAutoRefresh()
            }
        }
        // App 进入后台/ inactive 时紧急停止方向移动, 防止松手事件丢失导致 Bot 自己跑
        .onChange(of: scenePhase) { _, phase in
            if phase != .active, let vm {
                vm.cleanup()
            }
        }
        // 离开页面时也停止方向移动
        .onDisappear {
            vm?.cleanup()
        }
    }

    @ViewBuilder
    private func detailContent(_ vm: BotDetailViewModel) -> some View {
        ScrollView {
            VStack(spacing: 14) {
                // 状态卡
                statusCard(vm)

                // 操作提示
                if let msg = vm.actionMessage {
                    Text(msg)
                        .font(.system(size: 12))
                        .foregroundStyle(MCTheme.diamond)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                // POV 实时画面 + 转头控制
                povCard(vm)

                // 控制板
                controlPad(vm)

                // 聊天 & 命令
                chatCard(vm)

                // 快捷操作
                quickActions(vm)

                // 背包入口 (大按钮, 点击弹出 sheet)
                inventoryEntryButton(vm)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 30)
        }
        .refreshable { await vm.loadBot() }
    }

    // MARK: POV 实时画面卡 (含拖拽视角 + 转头十字盘)

    @ViewBuilder
    private func povCard(_ vm: BotDetailViewModel) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("第一人称画面")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(MCTheme.textSecondary)
                Spacer()
                // 自动刷新开关
                Button {
                    vm.togglePOVAutoRefresh()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: vm.povAutoRefresh ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 13))
                        Text(vm.povAutoRefresh ? "暂停" : "自动")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(vm.povAutoRefresh ? MCTheme.emerald : MCTheme.textSecondary)
                }
                .buttonStyle(.plain)
                // 手动刷新
                Button {
                    Task { await vm.renderPOVOnce() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(MCTheme.diamond)
                }
                .buttonStyle(.plain)
                .disabled(vm.isRenderingPOV)
            }

            // 画面区域 (16:9) — 支持拖拽视角
            povViewport(vm)

            // 转头控制盘 (十字按键, 支持长按连续转头)
            lookPad(vm)
        }
        .mcCard()
    }

    /// 画面视口: 显示渲染图 + 拖拽手势改视角 + 加载/错误态
    private func povViewport(_ vm: BotDetailViewModel) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: MCTheme.cornerRadiusSmall, style: .continuous)
                .fill(Color.black)
                .aspectRatio(16.0/9.0, contentMode: .fit)
                .overlay(
                    RoundedRectangle(cornerRadius: MCTheme.cornerRadiusSmall, style: .continuous)
                        .strokeBorder(MCTheme.surfaceRaised.opacity(0.6), lineWidth: 0.5)
                )

            // 渲染图
            if let image = vm.povImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .aspectRatio(16.0/9.0, contentMode: .fill)
                    .clipShape(RoundedRectangle(cornerRadius: MCTheme.cornerRadiusSmall, style: .continuous))
                    .transition(.opacity)
            }

            // 加载态 (首次渲染 / 自动刷新中画面已有则不遮挡)
            if vm.isRenderingPOV && vm.povImage == nil {
                VStack(spacing: 10) {
                    ProgressView()
                        .tint(MCTheme.diamond)
                        .controlSize(.large)
                    Text("正在渲染画面…")
                        .font(.system(size: 12))
                        .foregroundStyle(MCTheme.textSecondary)
                }
            }

            // 错误态 (无画面时显示)
            if vm.povImage == nil, let err = vm.povError {
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 28))
                        .foregroundStyle(MCTheme.gold)
                    Text(err)
                        .font(.system(size: 11))
                        .foregroundStyle(MCTheme.textTertiary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
            }

            // 无画面占位提示
            if vm.povImage == nil && vm.povError == nil && !vm.isRenderingPOV {
                VStack(spacing: 8) {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 30))
                        .foregroundStyle(MCTheme.textTertiary)
                    Text("点击「自动」开始实时画面")
                        .font(.system(size: 12))
                        .foregroundStyle(MCTheme.textTertiary)
                }
            }

            // 自动刷新中右上角指示器
            if vm.povAutoRefresh && vm.povImage != nil {
                HStack(spacing: 4) {
                    Circle()
                        .fill(MCTheme.emerald)
                        .frame(width: 6, height: 6)
                        .opacity(0.8)
                    Text("LIVE")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(MCTheme.emerald)
                }
                .padding(6)
                .background(Capsule().fill(Color.black.opacity(0.4)))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(8)
            }

            // 当前朝向水印 (左下角)
            if let live = vm.liveState, live.yRot != nil {
                VStack(alignment: .leading, spacing: 1) {
                    Text(String(format: "yaw %.0f°", live.yRot ?? 0))
                    Text(String(format: "pitch %.0f°", live.xRot ?? 0))
                }
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.85))
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.4)))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(8)
            }
        }
        // 拖拽改视角 (画面内拖动 = 转头)
        // 水平拖动 → yaw (右拖=右转, yaw+)
        // 垂直拖动 → pitch (上拖=抬头, pitch-; Minecraft pitch 正值=向下看)
        .contentShape(RoundedRectangle(cornerRadius: MCTheme.cornerRadiusSmall))
        .gesture(
            DragGesture(minimumDistance: 6)
                .onChanged { value in
                    // 灵敏度: 每点 0.6°
                    let yawDelta = Double(value.translation.width) * 0.6
                    // 手指上滑 translation.height<0, 应抬头 pitch 减少 → 直接用 height (不取反)
                    let pitchDelta = Double(value.translation.height) * 0.6
                    vm.lookDelta(yawDelta: yawDelta, pitchDelta: pitchDelta)
                }
        )
        .onTapGesture(count: 2) {
            // 双击重置视角到正前
            vm.lookAbsolute(yaw: 0, pitch: 0)
        }
    }

    /// 转头十字控制盘 (左/右/上/下, 支持长按连续转头)
    /// Minecraft pitch: 正值=向下看, 负值=向上看
    /// 所以「上」按钮 pitch=-15 (抬头), 「下」按钮 pitch=+15 (低头)
    private func lookPad(_ vm: BotDetailViewModel) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Spacer()
                lookButton(vm, yaw: 0, pitch: -15, icon: "arrow.up", label: "上")
                Spacer()
            }
            HStack(spacing: 8) {
                lookButton(vm, yaw: -15, pitch: 0, icon: "arrow.left", label: "左")
                // 中间: 重置视角
                Button {
                    vm.lookAbsolute(yaw: 0, pitch: 0)
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "scope")
                            .font(.system(size: 19, weight: .bold))
                        Text("归位")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(MCTheme.textSecondary)
                    .frame(width: 72, height: 56)
                    .background(
                        RoundedRectangle(cornerRadius: MCTheme.cornerRadiusSmall, style: .continuous)
                            .fill(MCTheme.backgroundElevated)
                            .overlay(
                                RoundedRectangle(cornerRadius: MCTheme.cornerRadiusSmall, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
                            )
                    )
                }
                .buttonStyle(.plain)
                lookButton(vm, yaw: 15, pitch: 0, icon: "arrow.right", label: "右")
            }
            HStack(spacing: 8) {
                Spacer()
                lookButton(vm, yaw: 0, pitch: 15, icon: "arrow.down", label: "下")
                Spacer()
            }
        }
    }

    /// 转头按钮: 按下触发一次偏移, 长按则每隔节流间隔持续触发
    private func lookButton(_ vm: BotDetailViewModel, yaw: Double, pitch: Double, icon: String, label: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .bold))
            Text(label)
                .font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(MCTheme.lapis)
        .frame(width: 72, height: 56)
        .background(
            RoundedRectangle(cornerRadius: MCTheme.cornerRadiusSmall, style: .continuous)
                .fill(MCTheme.lapis.opacity(0.15))
                .overlay(
                    RoundedRectangle(cornerRadius: MCTheme.cornerRadiusSmall, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.15), Color.clear],
                                startPoint: .top, endPoint: .bottom
                            ),
                            lineWidth: 0.5
                        )
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: MCTheme.cornerRadiusSmall))
        .highPriorityGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    // 按下即触发一次转头 (lookDelta 内部有节流, 防重发)
                    vm.lookDelta(yawDelta: yaw, pitchDelta: pitch)
                }
                .onEnded { _ in
                    // 长按持续拖拽时 onChanged 会持续触发, 抬手自然停止
                }
        )
    }

    // MARK: 背包入口按钮 (醒目)

    private func inventoryEntryButton(_ vm: BotDetailViewModel) -> some View {
        Button {
            showInventorySheet = true
            if vm.inventory == nil {
                Task { await vm.loadInventory() }
            }
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: MCTheme.cornerRadiusSmall, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [MCTheme.diamond.opacity(0.25), MCTheme.diamond.opacity(0.08)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 48, height: 48)
                        .overlay(
                            RoundedRectangle(cornerRadius: MCTheme.cornerRadiusSmall, style: .continuous)
                                .strokeBorder(MCTheme.diamond.opacity(0.5), lineWidth: 0.5)
                        )
                    Image(systemName: "backpack.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(MCTheme.diamond)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("背包 / 物品栏")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(MCTheme.textPrimary)
                    Text(inventorySubtitle(vm))
                        .font(.system(size: 12))
                        .foregroundStyle(MCTheme.textSecondary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(MCTheme.textTertiary)
            }
            .mcCard(padding: 14)
            .contentShape(RoundedRectangle(cornerRadius: MCTheme.cornerRadius))
        }
        .buttonStyle(.plain)
    }

    private func inventorySubtitle(_ vm: BotDetailViewModel) -> String {
        if vm.isLoadingInventory { return "正在加载…" }
        if let inv = vm.inventory {
            let total = inv.slots.reduce(0) { $0 + $1.count }
            return "\(inv.slots.count) 种物品 · 共 \(total) 件"
        }
        return "点击查看 Bot 背包"
    }

    // MARK: 状态卡

    private func statusCard(_ vm: BotDetailViewModel) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("实时状态")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(MCTheme.textSecondary)
                Spacer()
                if let status = vm.status {
                    StatusBadge(status.runtimeStateDisplay, runtimeColor(status.runtimeState))
                }
            }

            if let live = vm.liveState {
                let cols: [(String, String)] = [
                    ("坐标", live.x.map { String(format: "%.0f, %.0f, %.0f", $0, live.y ?? 0, live.z ?? 0) } ?? "—"),
                    ("朝向", live.yRot != nil ? String(format: "yaw %.0f / pitch %.0f", live.yRot ?? 0, live.xRot ?? 0) : "—"),
                    ("生命", live.health.map { String(format: "%.1f / %.1f", $0, live.maxHealth ?? 20) } ?? "—"),
                    ("饥饿", live.foodLevel.map(String.init) ?? "—"),
                    ("经验", live.experienceLevel.map { "Lv.\($0)" } ?? "—"),
                    ("模式", gameModeDisplay(live.gameMode)),
                    ("维度", dimensionDisplay(live.dimension)),
                ]
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                    ForEach(0..<cols.count, id: \.self) { i in
                        GridRow {
                            Text(cols[i].0)
                                .font(.system(size: 12))
                                .foregroundStyle(MCTheme.textTertiary)
                                .frame(width: 42, alignment: .leading)
                            Text(cols[i].1)
                                .font(.system(size: 13, design: .monospaced))
                                .foregroundStyle(MCTheme.textPrimary)
                                .textSelection(.enabled)
                        }
                    }
                }
            } else {
                Text("Bot 离线或尚未出生，等待数据…")
                    .font(.system(size: 12))
                    .foregroundStyle(MCTheme.textTertiary)
            }

            if let err = vm.status?.lastError {
                Text("最近错误: \(err)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(MCTheme.failed)
                    .lineLimit(3)
            }
        }
        .mcCard()
    }

    private func runtimeColor(_ state: String) -> Color {
        switch state {
        case "BOT_RUNTIME_STATE_RUNNING": return MCTheme.online
        case "BOT_RUNTIME_STATE_STARTING", "BOT_RUNTIME_STATE_QUEUED": return MCTheme.connecting
        case "BOT_RUNTIME_STATE_RETRYING": return MCTheme.retrying
        case "BOT_RUNTIME_STATE_FAILED": return MCTheme.failed
        default: return MCTheme.stopped
        }
    }

    private func gameModeDisplay(_ raw: String?) -> String {
        switch raw {
        case "GAME_MODE_SURVIVAL": return "生存"
        case "GAME_MODE_CREATIVE": return "创造"
        case "GAME_MODE_ADVENTURE": return "冒险"
        case "GAME_MODE_SPECTATOR": return "观察"
        default: return "—"
        }
    }

    private func dimensionDisplay(_ raw: String?) -> String {
        switch raw {
        case "minecraft:overworld": return "主世界"
        case "minecraft:the_nether": return "下界"
        case "minecraft:the_end": return "末地"
        default: return raw ?? "—"
        }
    }

    // MARK: 十字移动控制板

    private func controlPad(_ vm: BotDetailViewModel) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("移动控制")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(MCTheme.textSecondary)
                Spacer()
                Button("重置") {
                    Task { await vm.resetMovement() }
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(MCTheme.gold)
                .buttonStyle(.plain)
            }

            // 十字方向键 (前后左右长按 + 跳点击)
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Spacer()
                    padButton(vm, .forward, "arrow.up", "前")
                    Spacer()
                }
                HStack(spacing: 8) {
                    padButton(vm, .left, "arrow.left", "左")
                    jumpButton(vm)
                    padButton(vm, .right, "arrow.right", "右")
                }
                HStack(spacing: 8) {
                    Spacer()
                    padButton(vm, .backward, "arrow.down", "后")
                    Spacer()
                }
            }

            // 修饰键 (toggle 式)
            HStack(spacing: 10) {
                modifierToggle(vm, .sneak, "潜行")
                modifierToggle(vm, .sprint, "疾跑")
                Spacer()
            }
        }
        .mcCard()
    }

    /// 跳跃按钮: 按住 = 持续跳跃 (空格键语义), 抬起停止
    /// SoulFire OpenAPI: "When held, the bot will jump repeatedly."
    ///
    /// 手势: 只用单个 DragGesture(minimumDistance: 0) —
    /// onChanged 在触摸瞬间触发 (按下立即生效, 无手势仲裁延迟),
    /// onEnded 在手指抬起时触发 (即使手指已滑出按钮范围也能停止)。
    /// 之前 onLongPressGesture + DragGesture 双手势叠加,
    /// SwiftUI 需在两个手势间仲裁, 按下回调被拖慢且时序不稳, 表现为操作延迟。
    private func jumpButton(_ vm: BotDetailViewModel) -> some View {
        let isActive = vm.movement.jumping
        return VStack(spacing: 3) {
            Image(systemName: "arrowtriangle.up")
                .font(.system(size: 19, weight: .bold))
            Text("跳")
                .font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(.white)
        .frame(width: 72, height: 56)
        .background(
            RoundedRectangle(cornerRadius: MCTheme.cornerRadiusSmall, style: .continuous)
                .fill(isActive ? MCTheme.emerald.opacity(0.95) : MCTheme.emerald.opacity(0.55))
                .overlay(
                    RoundedRectangle(cornerRadius: MCTheme.cornerRadiusSmall, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.2), Color.clear],
                                startPoint: .top, endPoint: .bottom
                            ),
                            lineWidth: 0.5
                        )
                )
                .shadow(color: MCTheme.emerald.opacity(0.3), radius: 6, y: 2)
        )
        .contentShape(RoundedRectangle(cornerRadius: MCTheme.cornerRadiusSmall))
        // highPriorityGesture: 手势完整归按钮所有, 不会被父级 ScrollView 抢走,
        // 保证 onEnded (抬起) 事件不丢失 — 从根源上杜绝"松手后 Bot 一直走"。
        // (代价: 从按钮上开始拖动不能滚动页面, 方向键本就应如此)
        .highPriorityGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    // 触摸按下: 只在未激活时发送 (onChanged 会连续触发, 防重发)
                    if !vm.movement.jumping {
                        vm.jump()
                    }
                }
                .onEnded { _ in
                    // 手指抬起: 停止跳跃
                    vm.forceStop(axis: .jump)
                }
        )
    }

    private func padButton(_ vm: BotDetailViewModel, _ axis: MovementAxis, _ icon: String, _ label: String) -> some View {
        let isActive: Bool = {
            switch axis {
            case .forward: return vm.movement.forward
            case .backward: return vm.movement.backward
            case .left: return vm.movement.left
            case .right: return vm.movement.right
            case .jump: return vm.movement.jumping
            case .sneak: return vm.movement.sneaking
            case .sprint: return vm.movement.sprinting
            }
        }()

        return VStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .bold))
            Text(label)
                .font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(isActive ? .white : MCTheme.textSecondary)
        .frame(width: 72, height: 56)
        .background(
            RoundedRectangle(cornerRadius: MCTheme.cornerRadiusSmall, style: .continuous)
                .fill(isActive ? MCTheme.redstone.opacity(0.9) : MCTheme.backgroundElevated)
                .overlay(
                    RoundedRectangle(cornerRadius: MCTheme.cornerRadiusSmall, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(isActive ? 0.2 : 0.08), Color.clear],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.5
                        )
                )
                .shadow(color: isActive ? MCTheme.redstone.opacity(0.3) : .clear, radius: 6, y: 2)
        )
        .contentShape(RoundedRectangle(cornerRadius: MCTheme.cornerRadiusSmall))
        // 单手势方案 + highPriorityGesture:
        // - onChanged 触摸瞬间触发 → 按下立即生效, 无双手势仲裁延迟
        // - onEnded 手指抬起必达 (手势不被 ScrollView 抢走, 滑出范围也有效)
        // - 兜底: scenePhase 变化 / 离开页面时 emergencyStop 仍生效
        .highPriorityGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    // 只在未激活时发送 (onChanged 会连续触发, 防重发)
                    let currentlyActive: Bool
                    switch axis {
                    case .forward: currentlyActive = vm.movement.forward
                    case .backward: currentlyActive = vm.movement.backward
                    case .left: currentlyActive = vm.movement.left
                    case .right: currentlyActive = vm.movement.right
                    case .jump: currentlyActive = vm.movement.jumping
                    case .sneak: currentlyActive = vm.movement.sneaking
                    case .sprint: currentlyActive = vm.movement.sprinting
                    }
                    if !currentlyActive {
                        vm.setMovement(axis: axis, active: true)
                    }
                }
                .onEnded { _ in
                    vm.forceStop(axis: axis)
                }
        )
    }

    private func modifierToggle(_ vm: BotDetailViewModel, _ axis: MovementAxis, _ label: String) -> some View {
        let isActive: Bool = {
            switch axis {
            case .sneak: return vm.movement.sneaking
            case .sprint: return vm.movement.sprinting
            default: return false
            }
        }()

        return Button {
            Task { @MainActor in
                switch axis {
                case .sneak:  vm.toggleSneak()
                case .sprint: vm.toggleSprint()
                default:      vm.setMovement(axis: axis, active: !isActive)
                }
            }
        } label: {
            Text(label)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isActive ? .white : MCTheme.textSecondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                    .background(
                        Capsule().fill(isActive ? MCTheme.gold.opacity(0.9) : MCTheme.backgroundElevated.opacity(0.6))
                            .overlay(Capsule().strokeBorder(Color.white.opacity(isActive ? 0.2 : 0.06), lineWidth: 0.5))
                            .shadow(color: isActive ? MCTheme.gold.opacity(0.3) : .clear, radius: 4, y: 1)
                    )
        }
        .buttonStyle(.plain)
    }

    // MARK: 聊天/命令

    @ViewBuilder
    private func chatCard(_ vm: BotDetailViewModel) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("聊天 / 命令")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(MCTheme.textSecondary)

            HStack(spacing: 8) {
                TextField("发送聊天消息…", text: Binding(
                    get: { vm.chatInput },
                    set: { vm.chatInput = $0 }
                ))
                    .textFieldStyle(MCTextFieldStyle())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button {
                    Task { await vm.sendChat() }
                } label: {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(MCTheme.diamond)
                }
                .buttonStyle(.plain)
                .disabled(vm.chatInput.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            HStack(spacing: 8) {
                TextField("执行 SoulFire 命令 (如 say hi)", text: Binding(
                    get: { vm.commandInput },
                    set: { vm.commandInput = $0 }
                ))
                    .textFieldStyle(MCTextFieldStyle())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button {
                    Task { await vm.executeCommand() }
                } label: {
                    Text("执行")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(MCTheme.mcButton(MCTheme.diamond))
                }
                .buttonStyle(.plain)
                .disabled(vm.commandInput.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .mcCard()
    }

    // MARK: 快捷操作

    private func quickActions(_ vm: BotDetailViewModel) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("快捷操作")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(MCTheme.textSecondary)

            HStack(spacing: 10) {
                quickAction("重生", "heart.circle.fill", MCTheme.redstone) {
                    Task { await vm.respawn() }
                }
                quickAction("飞行", vm.isFlying ? "checkmark.circle.fill" : "wing.raise", vm.isFlying ? MCTheme.emerald : MCTheme.diamond) {
                    Task { await vm.toggleFlying() }
                }
            }
            HStack(spacing: 10) {
                quickAction("停止 Bot", "stop.circle.fill", MCTheme.flame) {
                    Task { await vm.setDesiredState(running: false) }
                }
                quickAction("启动 Bot", "play.circle.fill", MCTheme.emerald) {
                    Task { await vm.setDesiredState(running: true) }
                }
            }
        }
        .mcCard()
    }

    private func quickAction(_ title: String, _ icon: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 15))
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 11)
            .background(MCTheme.mcButton(color.opacity(0.9)))
        }
        .buttonStyle(.plain)
    }

    // MARK: 背包入口与 Sheet 已移至下方独立实现
}

// MARK: - 背包 Sheet (完整背包界面)

struct InventorySheet: View {
    let vm: BotDetailViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var showDropAllConfirm = false
    @State private var slotActionTarget: Int? = nil
    @State private var showSlotActions = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if vm.isLoadingInventory && vm.inventory == nil {
                        VStack(spacing: 12) {
                            ProgressView()
                                .tint(MCTheme.diamond)
                                .controlSize(.large)
                            Text("正在加载背包…")
                                .font(.system(size: 13))
                                .foregroundStyle(MCTheme.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 60)
                    } else if let inventory = vm.inventory {
                        // 手持物品栏 (carriedItem) — 如果有, 显示并提供放下/丢弃
                        if let carried = inventory.carriedItem {
                            carriedItemBar(carried)
                        }

                        // 操作栏: 丢弃全部
                        if !inventory.slots.isEmpty {
                            HStack(spacing: 10) {
                                Image(systemName: "exclamationmark.triangle")
                                    .font(.system(size: 13))
                                    .foregroundStyle(MCTheme.gold)
                                Text("共 \(inventory.slots.count) 种物品")
                                    .font(.system(size: 13))
                                    .foregroundStyle(MCTheme.textSecondary)
                                Spacer()
                                Button(role: .destructive) {
                                    showDropAllConfirm = true
                                } label: {
                                    HStack(spacing: 5) {
                                        if vm.isDroppingAll {
                                            ProgressView()
                                                .tint(.white)
                                                .controlSize(.small)
                                        } else {
                                            Image(systemName: "trash.fill")
                                                .font(.system(size: 12))
                                        }
                                        Text(vm.isDroppingAll ? "丢弃中…" : "丢弃所有物品")
                                            .font(.system(size: 13, weight: .bold))
                                    }
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(MCTheme.mcButton(MCTheme.redstone.opacity(0.9)))
                                }
                                .buttonStyle(.plain)
                                .disabled(vm.isDroppingAll)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: MCTheme.cornerRadiusSmall, style: .continuous)
                                    .fill(MCTheme.redstone.opacity(0.08))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: MCTheme.cornerRadiusSmall, style: .continuous)
                                            .strokeBorder(MCTheme.redstone.opacity(0.2), lineWidth: 0.5)
                                    )
                            )
                            // 一键丢弃进度实时反馈
                            if vm.isDroppingAll, let msg = vm.actionMessage {
                                Text(msg)
                                    .font(.system(size: 11))
                                    .foregroundStyle(MCTheme.textTertiary)
                                    .padding(.horizontal, 16)
                            }
                        }

                        // 背包网格 — 点击=LEFT_CLICK, 长按=操作菜单
                        InventoryGrid(
                            inventory: inventory,
                            onSlotClick: { slot in Task { await vm.clickSlot(slot) } },
                            onSlotDrop: { slot in Task { await vm.dropSlot(slot) } },
                            onSlotLongPress: { slot in
                                slotActionTarget = slot
                                showSlotActions = true
                            }
                        )
                    } else {
                        VStack(spacing: 12) {
                            Image(systemName: "backpack")
                                .font(.system(size: 44))
                                .foregroundStyle(MCTheme.textTertiary)
                            Text("暂无背包数据")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(MCTheme.textSecondary)
                            Text("Bot 需在线才能读取背包")
                                .font(.system(size: 12))
                                .foregroundStyle(MCTheme.textTertiary)
                            Button {
                                Task { await vm.loadInventory() }
                            } label: {
                                Label("重新加载", systemImage: "arrow.clockwise")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(MCTheme.diamond)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 8)
                                    .background(
                                        Capsule().fill(MCTheme.diamond.opacity(0.12))
                                            .overlay(Capsule().strokeBorder(MCTheme.diamond.opacity(0.4), lineWidth: 0.5))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 60)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 30)
            }
            .background(MCTheme.background.ignoresSafeArea())
            .navigationTitle("背包")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(MCTheme.textSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await vm.loadInventory() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(MCTheme.diamond)
                    }
                    .disabled(vm.isLoadingInventory)
                }
            }
        }
        .presentationDetents([.large])
        .presentationBackground(MCTheme.background)
        .alert("丢弃所有物品", isPresented: $showDropAllConfirm) {
            Button("丢弃全部", role: .destructive) {
                Task { await vm.dropAllItems() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将从背包中丢弃所有槽位的全部物品，此操作不可撤销。")
        }
        // 槽位操作菜单 (长按槽位触发)
        .confirmationDialog(
            slotActionTarget.map { "槽位 \($0) 操作" } ?? "操作",
            isPresented: $showSlotActions,
            titleVisibility: .visible
        ) {
            if let slot = slotActionTarget {
                Button("左键点击 (拿起/放下)") { Task { await vm.clickSlotWithType(slot, clickType: "LEFT_CLICK") } }
                Button("右键点击 (分一半)") { Task { await vm.clickSlotWithType(slot, clickType: "RIGHT_CLICK") } }
                Button("Shift+左键 (快速移动/穿戴装备)") { Task { await vm.clickSlotWithType(slot, clickType: "SHIFT_LEFT_CLICK") } }
                Button("中键点击 (复制创造模式)") { Task { await vm.clickSlotWithType(slot, clickType: "MIDDLE_CLICK") } }
                Button("丢弃一个 (DROP_ONE)") { Task { await vm.clickSlotWithType(slot, clickType: "DROP_ONE") } }
                Button("丢弃全部 (DROP_ALL)", role: .destructive) { Task { await vm.dropSlot(slot) } }
                Button("取消", role: .cancel) {}
            }
        }
    }

    /// 手持物品栏 (carriedItem) — 显示当前拿在手里的物品, 提供放下/丢弃
    @ViewBuilder
    private func carriedItemBar(_ carried: InventorySlot) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "hand.point.up.fill")
                .font(.system(size: 14))
                .foregroundStyle(MCTheme.gold)
            Text("手持")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(MCTheme.textSecondary)

            // 物品图标
            ZStack {
                RoundedRectangle(cornerRadius: MCTheme.cornerRadiusTiny, style: .continuous)
                    .fill(MCTheme.gold.opacity(0.15))
                    .frame(width: 32, height: 32)
                if let iconData = carried.iconBase64,
                   let uiImage = UIImage(data: Data(base64Encoded: iconData) ?? Data()) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 24, height: 24)
                } else {
                    Text(String(carried.shortItemName.prefix(3)))
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(MCTheme.textSecondary)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: MCTheme.cornerRadiusTiny, style: .continuous)
                    .strokeBorder(MCTheme.gold.opacity(0.5), lineWidth: 0.5)
            )

            Text("\(carried.shortItemName) x\(carried.count)")
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(MCTheme.textPrimary)

            Spacer()

            // 放下按钮
            Button {
                Task { await vm.putDownCarriedItem() }
            } label: {
                Text("放下")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(MCTheme.mcButton(MCTheme.emerald.opacity(0.85)))
            }
            .buttonStyle(.plain)

            // 丢弃按钮
            Button(role: .destructive) {
                Task { await vm.dropCarriedItem() }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12))
                    .foregroundStyle(.white)
                    .padding(6)
                    .background(MCTheme.mcButton(MCTheme.redstone.opacity(0.85)))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: MCTheme.cornerRadiusSmall, style: .continuous)
                .fill(MCTheme.gold.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: MCTheme.cornerRadiusSmall, style: .continuous)
                        .strokeBorder(MCTheme.gold.opacity(0.3), lineWidth: 0.5)
                )
        )
    }
}

// MARK: - 背包网格

struct InventoryGrid: View {
    let inventory: BotInventoryStateResponse
    var onSlotClick: (Int) -> Void
    var onSlotDrop: ((Int) -> Void)?
    var onSlotLongPress: ((Int) -> Void)?

    /// 按 region 渲染每个区域
    var body: some View {
        VStack(spacing: 12) {
            ForEach(inventory.layout.regions ?? [], id: \.id) { region in
                VStack(alignment: .leading, spacing: 6) {
                    Text(region.label ?? region.id ?? "—")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(MCTheme.textTertiary)
                    slotGrid(region)
                }
            }
            // 手持物品
            if let carried = inventory.carriedItem {
                HStack(spacing: 8) {
                    Text("手持")
                        .font(.system(size: 11))
                        .foregroundStyle(MCTheme.textTertiary)
                    slotView(carried, clickable: false)
                    Text("\(carried.count)x \(carried.shortItemName)")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(MCTheme.textPrimary)
                    Spacer()
                }
                .padding(.top, 2)
            }
            // 物品列表 (带丢弃按钮)
            if !inventory.slots.isEmpty {
                Divider().background(MCTheme.surfaceRaised.opacity(0.5))
                VStack(alignment: .leading, spacing: 4) {
                    Text("物品清单 (点垃圾桶丢弃整组)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(MCTheme.textTertiary)
                    ForEach(inventory.slots, id: \.slot) { slot in
                        HStack(spacing: 8) {
                            slotView(slot, clickable: false)
                                .frame(width: 28, height: 28)
                            Text(slot.shortItemName)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(MCTheme.textPrimary)
                            Spacer()
                            Text("x\(slot.count)")
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .foregroundStyle(MCTheme.diamond)
                            if onSlotDrop != nil {
                                Button {
                                    onSlotDrop?(slot.slot)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 12))
                                        .foregroundStyle(MCTheme.redstone)
                                        .padding(6)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
    }

    private func slotGrid(_ region: SlotRegion) -> some View {
        let columns = max(region.columns ?? 1, 1)
        let slotCount = region.slotCount ?? 0
        let rows = slotCount > 0 ? (slotCount + columns - 1) / columns : 0
        let itemMap = Dictionary(uniqueKeysWithValues: inventory.slots.map { ($0.slot, $0) })
        let start = region.startIndex ?? 0

        return VStack(spacing: 4) {
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: 4) {
                    ForEach(0..<columns, id: \.self) { col in
                        let slotIndex = start + row * columns + col
                        if slotIndex < start + slotCount {
                            slotView(itemMap[slotIndex], clickable: true)
                        }
                    }
                }
            }
        }
    }

    private func slotView(_ item: InventorySlot?, clickable: Bool) -> some View {
        Group {
            if let item {
                ZStack {
                    RoundedRectangle(cornerRadius: MCTheme.cornerRadiusTiny, style: .continuous)
                        .fill(slotFill(for: item))
                        .frame(width: 36, height: 36)
                    // 物品图标 (如果有 base64 图标)
                    if let iconData = item.iconBase64,
                       let uiImage = UIImage(data: Data(base64Encoded: iconData) ?? Data()) {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 28, height: 28)
                    } else {
                        // 无图标时显示物品名首字母
                        Text(String(item.shortItemName.prefix(3)))
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(MCTheme.textSecondary)
                            .lineLimit(1)
                    }
                    // 数量 (右下角)
                    if item.count > 1 {
                        Text("\(item.count)")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white)
                            .padding(2)
                            .shadow(color: .black, radius: 1)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: MCTheme.cornerRadiusTiny, style: .continuous)
                        .strokeBorder(MCTheme.surfaceRaised.opacity(0.6), lineWidth: 0.5)
                )
            } else {
                RoundedRectangle(cornerRadius: MCTheme.cornerRadiusTiny, style: .continuous)
                    .fill(MCTheme.backgroundElevated.opacity(0.5))
                    .frame(width: 36, height: 36)
                    .overlay(
                        RoundedRectangle(cornerRadius: MCTheme.cornerRadiusTiny, style: .continuous)
                            .strokeBorder(MCTheme.surfaceRaised.opacity(0.4), lineWidth: 0.5)
                    )
            }
        }
        .onTapGesture {
            if clickable, let item { onSlotClick(item.slot) }
        }
        // 长按槽位 = 操作菜单 (穿戴装备/右键/丢弃等)
        .onLongPressGesture {
            if clickable, let item { onSlotLongPress?(item.slot) }
        }
    }

    private func slotFill(for item: InventorySlot) -> Color {
        if item.iconBase64 != nil {
            return MCTheme.surfaceRaised.opacity(0.8)
        }
        return MCTheme.surface
    }
}
