import SwiftUI
import UIKit
import Observation

// MARK: - 单个 Bot 详情 VM (控制台)

@Observable
final class BotDetailViewModel {
    let instanceId: String
    let botId: String

    // Bot 数据
    var botInfo: BotInfoResponse?
    var liveState: BotLiveState?
    var status: BotStatus?

    // 控制面板
    var movement = MovementState()
    var chatInput = ""
    var commandInput = ""
    var isSendingChat = false

    // 背包
    var inventory: BotInventoryStateResponse?
    var isLoadingInventory = false
    /// 一键丢弃进行中 (用于 UI 显示进度)
    var isDroppingAll = false
    /// 待执行的后台背包刷新任务 (防抖用)
    @ObservationIgnored private var pendingInventoryRefresh: Task<Void, Never>?

    var isLoading = false
    var errorMessage: String?
    var actionMessage: String?

    // POV 实时画面
    /// 当前渲染的 PNG 图像 (UIImage), nil 表示未渲染/无画面
    var povImage: UIImage?
    /// 是否正在请求渲染 (防并发 + UI loading)
    var isRenderingPOV = false
    /// 是否开启自动刷新 (轮询渲染)
    var povAutoRefresh = false
    /// 渲染错误信息 (用于 UI 提示, 例如 Bot 离线无法渲染)
    var povError: String?
    /// POV 渲染轮询任务
    @ObservationIgnored private var povRefreshTask: Task<Void, Never>?
    /// 渲染间隔 (纳秒)。目标 10fps = 100ms/帧。
    /// fetchPOV 完成后立即拉下一帧 (渲染本身有网络+Vulkan 耗时, 自然节流),
    /// 仅在连续两帧之间补一个短 sleep 防止服务器过载。
    private let povRefreshInterval: UInt64 = 100_000_000
    /// 转头节流: 上一次 setRotation 发送时间, 防止拖拽时高频请求把服务器打爆
    @ObservationIgnored private var lastRotationSent: Date = .distantPast
    /// 转头节流间隔 (秒)
    private let rotationThrottleInterval: TimeInterval = 0.12

    init(instanceId: String, botId: String) {
        self.instanceId = instanceId
        self.botId = botId
    }

    @MainActor
    func loadBot() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let info = try await SoulFireAPI.getBotInfo(instanceId: instanceId, botId: botId)
            botInfo = info
            liveState = info.liveState
            status = info.status
            errorMessage = nil
            // Bot 在线且背包未加载时自动加载; Bot 离线时清理陈旧背包
            if info.liveState != nil {
                if inventory == nil {
                    await loadInventory()
                }
            } else {
                inventory = nil
            }
        } catch {
            errorMessage = (error as? APIError)?.localizedDescription ?? error.localizedDescription
        }
    }

    func startAutoRefresh() {
        Task { [weak self] in
            while let self, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { break }
                await self.loadBot()
            }
        }
    }

    // MARK: 聊天/命令

    @MainActor
    func sendChat() async {
        let msg = chatInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !msg.isEmpty else { return }
        isSendingChat = true
        defer { isSendingChat = false }
        do {
            try await SoulFireAPI.sendChat(instanceId: instanceId, botId: botId, message: msg)
            chatInput = ""
            actionMessage = "已发送"
        } catch {
            actionMessage = "发送失败：\((error as? APIError)?.localizedDescription ?? error.localizedDescription)"
        }
    }

    @MainActor
    func executeCommand() async {
        let cmd = commandInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return }
        do {
            let code = try await SoulFireAPI.executeCommand(
                scope: .botScope(instanceId: instanceId, botId: botId),
                command: cmd
            )
            commandInput = ""
            actionMessage = code == 1 ? "命令执行成功" : "命令返回码: \(code)"
        } catch {
            actionMessage = "命令失败：\((error as? APIError)?.localizedDescription ?? error.localizedDescription)"
        }
    }

    // MARK: 移动控制

    /// 方向键按下/松开 — 只发送该字段, 不覆盖其他状态 (如潜行/疾跑)
    /// SoulFire movement:set 是部分更新: 只发送非 nil 字段, 其他字段保持原值
    @MainActor
    func setMovement(axis: MovementAxis, active: Bool) {
        // 同步本地状态
        switch axis {
        case .forward: movement.forward = active
        case .backward: movement.backward = active
        case .left: movement.left = active
        case .right: movement.right = active
        case .jump: movement.jumping = active
        case .sneak: movement.sneaking = active
        case .sprint: movement.sprinting = active
        }
        // 只发送被改变的字段 (其他字段为 nil, 服务端保持原值)
        sendAxisMovement(axis, value: active)
    }

    /// 发送单个轴的字段更新 (其他字段为 nil, 不影响已有状态)
    /// value=false (停止) 时标记 isStop 触发重试 + reset 兜底
    @MainActor
    private func sendAxisMovement(_ axis: MovementAxis, value: Bool) {
        let req: SetMovementStateRequest
        switch axis {
        case .forward:  req = SetMovementStateRequest(forward: value)
        case .backward: req = SetMovementStateRequest(backward: value)
        case .left:     req = SetMovementStateRequest(left: value)
        case .right:    req = SetMovementStateRequest(right: value)
        case .jump:     req = SetMovementStateRequest(jumping: value)
        case .sneak:    req = SetMovementStateRequest(sneaking: value)
        case .sprint:   req = SetMovementStateRequest(sprinting: value)
        }
        sendMovementRequest(req, isStop: !value)
    }

    /// 跳跃: 支持长按 (按住空格 = 持续跳跃), 点击瞬时也发送 jumping=true
    /// SoulFire OpenAPI: "When held, the bot will jump repeatedly."
    @MainActor
    func jump() {
        movement.jumping = true
        sendAxisMovement(.jump, value: true)
    }

    /// 跳跃松开 (长按松手时调用)
    @MainActor
    func endJump() {
        movement.jumping = false
        sendAxisMovement(.jump, value: false)
    }

    /// 切换潜行状态 (只发 sneaking 字段)
    @MainActor
    func toggleSneak() {
        movement.sneaking.toggle()
        sendAxisMovement(.sneak, value: movement.sneaking)
    }

    /// 切换疾跑状态 (只发 sprinting 字段)
    /// 注意: 疾跑需要 forward 移动 + 饥饿值 >= 6, 否则服务端会忽略
    @MainActor
    func toggleSprint() {
        movement.sprinting.toggle()
        sendAxisMovement(.sprint, value: movement.sprinting)
    }

    /// 统一发送部分更新请求
    /// 停止移动 (value=false) 时加重试, 避免松手请求失败导致 Bot 一直走
    @MainActor
    private func sendMovementRequest(_ request: SetMovementStateRequest, isStop: Bool = false) {
        let instanceId = self.instanceId
        let botId = self.botId
        Task {
            var attempts = isStop ? 3 : 1
            while attempts > 0 {
                attempts -= 1
                do {
                    _ = try await SoulFireAPI.setMovement(instanceId: instanceId, botId: botId, request: request)
                    return // 成功就退出
                } catch {
                    if attempts > 0 {
                        try? await Task.sleep(for: .milliseconds(200))
                    }
                }
            }
            // 停止请求全部失败, 兜底直接 reset 整个移动状态
            if isStop {
                try? await SoulFireAPI.resetMovement(instanceId: instanceId, botId: botId)
            }
        }
    }

    /// 强制停止某个轴的移动 (用于松手保障, 带重试 + reset 兜底)
    @MainActor
    func forceStop(axis: MovementAxis) {
        switch axis {
        case .forward: movement.forward = false
        case .backward: movement.backward = false
        case .left: movement.left = false
        case .right: movement.right = false
        case .jump: movement.jumping = false
        case .sneak: movement.sneaking = false
        case .sprint: movement.sprinting = false
        }
        // 停止请求标记 isStop=true, 触发重试 + reset 兜底
        let req: SetMovementStateRequest
        switch axis {
        case .forward:  req = SetMovementStateRequest(forward: false)
        case .backward: req = SetMovementStateRequest(backward: false)
        case .left:     req = SetMovementStateRequest(left: false)
        case .right:    req = SetMovementStateRequest(right: false)
        case .jump:     req = SetMovementStateRequest(jumping: false)
        case .sneak:    req = SetMovementStateRequest(sneaking: false)
        case .sprint:   req = SetMovementStateRequest(sprinting: false)
        }
        sendMovementRequest(req, isStop: true)
    }

    /// App 进入后台 / 页面消失时调用: 强制停止所有方向移动 (防 Bot 自己跑)
    /// 潜行/疾跑是 toggle 状态, 不重置 (用户可能想保持)
    @MainActor
    func emergencyStopDirectionalMovement() {
        let wasMoving = movement.forward || movement.backward || movement.left || movement.right || movement.jumping
        guard wasMoving else { return }
        movement.forward = false
        movement.backward = false
        movement.left = false
        movement.right = false
        movement.jumping = false
        // 直接 reset 服务端全部移动状态 (最可靠)
        let instanceId = self.instanceId
        let botId = self.botId
        Task {
            try? await SoulFireAPI.resetMovement(instanceId: instanceId, botId: botId)
            // reset 会清掉潜行/疾跑, 如果用户之前开着, 重新发回去
            if movement.sneaking {
                try? await SoulFireAPI.setMovement(
                    instanceId: instanceId, botId: botId,
                    request: SetMovementStateRequest(sneaking: true)
                )
            }
            if movement.sprinting {
                try? await SoulFireAPI.setMovement(
                    instanceId: instanceId, botId: botId,
                    request: SetMovementStateRequest(sprinting: true)
                )
            }
        }
        actionMessage = "已紧急停止移动"
    }

    /// 页面消失 / App 进入后台时统一清理: 停止 POV 轮询 + 紧急停止移动
    @MainActor
    func cleanup() {
        stopPOVAutoRefresh()
        emergencyStopDirectionalMovement()
    }

    @MainActor
    func resetMovement() async {
        movement = MovementState()
        do {
            try await SoulFireAPI.resetMovement(instanceId: instanceId, botId: botId)
            actionMessage = "已重置移动"
        } catch {
            actionMessage = "重置失败：\((error as? APIError)?.localizedDescription ?? "")"
        }
    }

    // MARK: 视角

    @MainActor
    func setRotation(yaw: Double, pitch: Double) async {
        do {
            try await SoulFireAPI.setRotation(instanceId: instanceId, botId: botId, yaw: yaw, pitch: pitch)
        } catch {
            // 静默
        }
    }

    // MARK: POV 实时画面

    /// 手动触发一次 POV 渲染 (用于"刷新"按钮)
    @MainActor
    func renderPOVOnce() async {
        guard !isRenderingPOV else { return }
        await fetchPOV()
    }

    /// 拉取一帧 POV 渲染图
    /// 320x180: 较小分辨率换取更高帧率 (10fps+), base64 传输量约 15-30KB/帧
    /// base64 解码 + UIImage 创建放到后台 Task, 避免阻塞主线程导致 UI 卡顿
    @MainActor
    private func fetchPOV() async {
        isRenderingPOV = true
        defer { isRenderingPOV = false }
        do {
            let resp = try await SoulFireAPI.renderBotPov(
                instanceId: instanceId, botId: botId,
                width: 320, height: 180,
                includeHud: false, includeHands: true
            )
            // base64 → Data → UIImage 在后台线程解码, 避免主线程卡顿
            let image: UIImage? = await Task.detached(priority: .userInitiated) {
                guard let data = Data(base64Encoded: resp.imageBase64) else { return nil }
                return UIImage(data: data)
            }.value
            if let image {
                povImage = image
                povError = nil
            } else {
                povError = "图像解码失败"
            }
        } catch let e as APIError {
            // Bot 离线 / 未加载 level / 服务器不支持 POV 渲染
            povError = e.localizedDescription
        } catch {
            povError = error.localizedDescription
        }
    }

    /// 开启 POV 自动刷新 (轮询渲染)
    /// 目标 10fps: fetchPOV 完成后立即拉下一帧 (渲染本身有网络+Vulkan 耗时自然节流),
    /// 仅在出错时短睡 500ms 避免疯狂重试。
    @MainActor
    func startPOVAutoRefresh() {
        guard povRefreshTask == nil else { return }
        povAutoRefresh = true
        povRefreshTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                let hadErrorBefore = self.povError != nil
                await self.fetchPOV()
                guard !Task.isCancelled else { break }
                // 出错时短睡避免疯狂重试拖垮服务器; 成功时渲染耗时已节流, 直接拉下一帧
                if hadErrorBefore || self.povError != nil {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
            }
        }
    }

    /// 停止 POV 自动刷新
    @MainActor
    func stopPOVAutoRefresh() {
        povRefreshTask?.cancel()
        povRefreshTask = nil
        povAutoRefresh = false
    }

    /// 切换 POV 自动刷新开关
    @MainActor
    func togglePOVAutoRefresh() {
        if povAutoRefresh { stopPOVAutoRefresh() } else { startPOVAutoRefresh() }
    }

    // MARK: 转头控制 (基于 setRotation, 改变 bot 朝向后下一帧 POV 自动反映)

    /// 归一化 yaw 到 [-180, 180]
    private func normalizeYaw(_ yaw: Double) -> Double {
        var y = yaw.truncatingRemainder(dividingBy: 360)
        if y > 180 { y -= 360 }
        if y < -180 { y += 360 }
        return y
    }

    /// 归一化 pitch 到 [-90, 90]
    private func clampPitch(_ pitch: Double) -> Double {
        max(-90, min(90, pitch))
    }

    /// 转头: 相对当前朝向偏移 (用于拖拽 / 十字按键)
    /// 节流: 两次发送间隔不少于 rotationThrottleInterval, 避免高频请求
    @MainActor
    func lookDelta(yawDelta: Double, pitchDelta: Double) {
        let now = Date()
        guard now.timeIntervalSince(lastRotationSent) >= rotationThrottleInterval else { return }
        lastRotationSent = now

        let currentYaw = liveState?.yRot ?? 0
        let currentPitch = liveState?.xRot ?? 0
        let newYaw = normalizeYaw(currentYaw + yawDelta)
        let newPitch = clampPitch(currentPitch + pitchDelta)

        // 乐观更新本地 liveState (UI 立即反映, 不等服务端回包)
        if var live = liveState {
            live.yRot = newYaw
            live.xRot = newPitch
            liveState = live
        }

        let instanceId = self.instanceId
        let botId = self.botId
        Task {
            try? await SoulFireAPI.setRotation(instanceId: instanceId, botId: botId, yaw: newYaw, pitch: newPitch)
        }
    }

    /// 转头到绝对角度 (用于重置视角等)
    @MainActor
    func lookAbsolute(yaw: Double, pitch: Double) {
        let newYaw = normalizeYaw(yaw)
        let newPitch = clampPitch(pitch)
        if var live = liveState {
            live.yRot = newYaw
            live.xRot = newPitch
            liveState = live
        }
        let instanceId = self.instanceId
        let botId = self.botId
        Task {
            try? await SoulFireAPI.setRotation(instanceId: instanceId, botId: botId, yaw: newYaw, pitch: newPitch)
        }
    }

    // MARK: 其他操作

    @MainActor
    func respawn() async {
        do {
            try await SoulFireAPI.respawn(instanceId: instanceId, botId: botId)
            actionMessage = "已重生"
            await loadBot()
        } catch {
            actionMessage = "重生失败：\((error as? APIError)?.localizedDescription ?? "")"
        }
    }

    // 视角/飞行状态 (服务端 liveState 不返回 flying, 本地记忆上次请求)
    var isFlying = false

    @MainActor
    func toggleFlying() async {
        let wantFly = !isFlying
        do {
            try await SoulFireAPI.setFlying(instanceId: instanceId, botId: botId, flying: wantFly)
            isFlying = wantFly
            actionMessage = wantFly ? "已请求开启飞行" : "已请求关闭飞行"
        } catch {
            actionMessage = "飞行切换失败：\((error as? APIError)?.localizedDescription ?? "")"
        }
    }

    @MainActor
    func selectHotbar(_ slot: Int) async {
        do {
            try await SoulFireAPI.selectHotbarSlot(instanceId: instanceId, botId: botId, slot: slot)
            // 乐观更新: 本地立即更新选中槽位
            if var inv = inventory {
                inv.selectedHotbarSlot = slot
                inventory = inv
            }
            actionMessage = "已切换到快捷栏 \(slot + 1)"
            // 后台静默刷新 (不阻塞 UI)
            refreshInventorySilently()
        } catch {
            actionMessage = "切换失败：\((error as? APIError)?.localizedDescription ?? "")"
        }
    }

    @MainActor
    func setDesiredState(running: Bool) async {
        do {
            try await SoulFireAPI.setBotsDesiredState(
                instanceId: instanceId, botIds: [botId], running: running
            )
            actionMessage = running ? "已请求启动" : "已请求停止"
            await loadBot()
        } catch {
            actionMessage = "操作失败：\((error as? APIError)?.localizedDescription ?? "")"
        }
    }

    // MARK: 背包

    @MainActor
    func loadInventory() async {
        isLoadingInventory = true
        defer { isLoadingInventory = false }
        do {
            inventory = try await SoulFireAPI.getInventory(instanceId: instanceId, botId: botId)
        } catch {
            errorMessage = (error as? APIError)?.localizedDescription ?? error.localizedDescription
        }
    }

    /// 后台静默刷新背包 (不阻塞 UI, 不显示 loading, 用于操作后同步状态)
    ///
    /// 关键: GET /inventory 的响应带 base64 渲染图标 (50~150KB/次)。
    /// 若每次点击都立即拉全量, 快速连点时多个大响应并发挤占带宽,
    /// 后续操作反而变慢 —— 这正是"点了有延迟"的来源之一。
    /// 因此做 500ms 防抖: 连续操作期间只保留最后一次刷新,
    /// 并取消尚未发出的前序刷新, 保证任意时刻最多一个在途。
    @MainActor
    private func refreshInventorySilently() {
        pendingInventoryRefresh?.cancel()
        pendingInventoryRefresh = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            guard let self else { return }
            let instanceId = self.instanceId
            let botId = self.botId
            do {
                let inv = try await SoulFireAPI.getInventory(instanceId: instanceId, botId: botId)
                guard !Task.isCancelled else { return }
                self.inventory = inv
            } catch {
                // 静默
            }
        }
    }

    /// 点击槽位 — 先反馈 UI, 后台刷新背包
    @MainActor
    func clickSlot(_ slot: Int, clickType: String = "LEFT_CLICK") async {
        do {
            let resp = try await SoulFireAPI.clickInventorySlot(
                instanceId: instanceId, botId: botId, slot: slot, clickType: clickType
            )
            if !resp.success {
                actionMessage = resp.error ?? "点击失败"
            } else {
                actionMessage = "已点击槽位 \(slot)"
                // 本地乐观更新 (立即反馈, 后台刷新纠正偏差):
                // DROP_ALL 清空该槽位; LEFT_CLICK 模拟拿起/放下/交换
                if var inv = inventory {
                    if clickType == "DROP_ALL" {
                        inv.slots.removeAll { $0.slot == slot }
                    } else if clickType == "LEFT_CLICK" {
                        applyLeftClickOptimistic(slot: slot, to: &inv)
                    }
                    inventory = inv
                }
            }
            // 后台静默刷新完整背包 (不阻塞 UI)
            refreshInventorySilently()
        } catch {
            actionMessage = "点击失败：\((error as? APIError)?.localizedDescription ?? "")"
        }
    }

    /// LEFT_CLICK 乐观模拟: 光标拿起 / 放下 / 与槽位交换
    /// carriedItem 的槽位约定为 -1 (服务端 schema: "For carried items: -1 is used")
    private func applyLeftClickOptimistic(slot: Int, to inv: inout BotInventoryStateResponse) {
        func reslot(_ item: InventorySlot, _ newSlot: Int) -> InventorySlot {
            InventorySlot(
                slot: newSlot, itemId: item.itemId, count: item.count,
                displayName: item.displayName, iconBase64: item.iconBase64, iconMimeType: item.iconMimeType
            )
        }
        let idx = inv.slots.firstIndex(where: { $0.slot == slot })
        if let carried = inv.carriedItem {
            if let idx {
                // 交换: 光标 <-> 槽位
                let old = inv.slots[idx]
                inv.slots[idx] = reslot(carried, slot)
                inv.carriedItem = reslot(old, -1)
            } else {
                // 放下到空槽位
                inv.slots.append(reslot(carried, slot))
                inv.carriedItem = nil
            }
        } else if let idx {
            // 从槽位拿起
            inv.carriedItem = reslot(inv.slots[idx], -1)
            inv.slots.remove(at: idx)
        }
    }

    /// 丢弃指定槽位的全部物品 (DROP_ALL) — 乐观更新 + 后台刷新
    /// 注意: 有 carriedItem 时 DROP_ALL 无效, 需先放下手持物品
    @MainActor
    func dropSlot(_ slot: Int) async {
        // 如果有 carriedItem, 先放下到空槽位
        if inventory?.carriedItem != nil {
            let inv = inventory!
            let occupiedSlots = Set(inv.slots.map { $0.slot })
            let emptySlot = (Array(9...44)).first { !occupiedSlots.contains($0) } ?? 9
            do {
                let resp = try await SoulFireAPI.clickInventorySlot(
                    instanceId: instanceId, botId: botId, slot: emptySlot, clickType: "LEFT_CLICK"
                )
                if !resp.success {
                    actionMessage = "需先放下手持物品"
                    refreshInventorySilently()
                    return
                }
                // 乐观更新: 清掉 carriedItem
                if var inv2 = self.inventory { inv2.carriedItem = nil; self.inventory = inv2 }
            } catch {
                actionMessage = "放下手持物品失败"
                refreshInventorySilently()
                return
            }
        }
        do {
            let resp = try await SoulFireAPI.clickInventorySlot(
                instanceId: instanceId, botId: botId, slot: slot, clickType: "DROP_ALL"
            )
            if !resp.success {
                actionMessage = resp.error ?? "丢弃失败"
            } else {
                actionMessage = "已丢弃槽位 \(slot)"
                // 本地乐观更新: 立即移除该槽位
                if var inv = inventory {
                    inv.slots.removeAll { $0.slot == slot }
                    inventory = inv
                }
            }
            refreshInventorySilently()
        } catch {
            actionMessage = "丢弃失败：\((error as? APIError)?.localizedDescription ?? "")"
        }
    }

    /// 通用点击槽位 (支持任意 clickType, 用于穿戴装备等高级操作)
    /// 乐观反馈: 操作成功后不阻塞 UI 等待 loadInventory, 后台静默刷新
    @MainActor
    func clickSlotWithType(_ slot: Int, clickType: String) async {
        // 如果有 carriedItem 且要执行非 LEFT_CLICK 操作, 先放下 (除非操作本身就是放下)
        if inventory?.carriedItem != nil && clickType != "LEFT_CLICK" && clickType != "DROP_ALL" && clickType != "DROP_ONE" {
            let inv = inventory!
            let occupiedSlots = Set(inv.slots.map { $0.slot })
            let emptySlot = (Array(9...44)).first { !occupiedSlots.contains($0) } ?? 9
            do {
                let resp = try await SoulFireAPI.clickInventorySlot(
                    instanceId: instanceId, botId: botId, slot: emptySlot, clickType: "LEFT_CLICK"
                )
                if !resp.success {
                    actionMessage = "需先放下手持物品"
                    await loadInventory()
                    return
                }
            } catch {
                actionMessage = "放下手持物品失败"
                return
            }
        }
        do {
            let resp = try await SoulFireAPI.clickInventorySlot(
                instanceId: instanceId, botId: botId, slot: slot, clickType: clickType
            )
            if resp.success {
                actionMessage = "已执行 \(clickType) @ 槽位 \(slot)"
            } else {
                actionMessage = resp.error ?? "操作失败"
            }
            // 后台静默刷新, 不阻塞 UI
            refreshInventorySilently()
        } catch {
            actionMessage = "操作失败：\((error as? APIError)?.localizedDescription ?? "")"
        }
    }

    /// 一键丢弃背包内所有物品 — 原子 toss 方案
    ///
    /// 根因: 逐槽串行 DROP_ALL 时, 每次点击都是独立控制任务 (服务端 replace 语义),
    /// 排队中的点击会被其他控制任务顶掉且服务端仍返回 success, 导致"只丢得部分物品";
    /// 同时 N 次网络往返造成秒级延迟, 期间丢出的物品还可能被 Bot 重新捡回。
    ///
    /// 修复: 改用 InventoryService 的 /v1/inventory:toss —
    /// 1. 抬头再丢 (物品沿视线飞远, 防止落回脚下被捡回, 丢完恢复视角)
    /// 2. 先丢出光标手持物品 (toss 要求空光标)
    /// 3. 服务端单个控制任务内原子丢完全部物品, 只花一次往返
    /// 4. 丢完自动校验, 有残留 (被捡回/计数竞争) 再来一轮, 最多 4 轮
    /// 5. 旧版服务器无此接口 (404) 时自动回退逐槽丢弃
    @MainActor
    func dropAllItems() async {
        guard inventory != nil else {
            actionMessage = "背包未加载"
            return
        }

        isDroppingAll = true
        defer { isDroppingAll = false }

        // 步骤 1: 抬头 (pitch=-50, 物品沿视线抛出可飞出捡拾范围), 记住原视角用于恢复
        let originalYaw = liveState?.yRot
        let originalPitch = liveState?.xRot
        if let yaw = originalYaw, let pitch = originalPitch {
            try? await SoulFireAPI.setRotation(instanceId: instanceId, botId: botId, yaw: yaw, pitch: -50)
        }

        // 步骤 2: 丢出光标手持物品 (toss 要求空光标)
        if inventory?.carriedItem != nil {
            _ = await dropCarriedItemInternal()
        }

        // 步骤 3: 原子 toss + 校验重试 (最多 4 轮)
        var tossedSuccess = false
        var serverHasToss = true
        for _ in 0..<4 {
            // 每轮重新拉背包统计物品总数 (toss 要求 count 与服务端可用数一致)
            guard let inv = try? await SoulFireAPI.getInventory(instanceId: instanceId, botId: botId) else {
                actionMessage = "读取背包失败, 丢弃中止"
                await restoreRotation(yaw: originalYaw, pitch: originalPitch)
                return
            }
            inventory = inv
            let total = inv.slots.reduce(0) { $0 + $1.count }
            if total == 0 { break }

            actionMessage = "正在丢弃 \(total) 件物品…"
            do {
                try await SoulFireAPI.tossItems(instanceId: instanceId, botId: botId, count: total)
                tossedSuccess = true
                // 本轮成功, 进入下一轮校验 (被 Bot 捡回的物品会再次出现, 再丢一轮)
            } catch let e as APIError {
                if case .httpError(404, _) = e {
                    // 旧版服务器没有 /v1/inventory:toss
                    serverHasToss = false
                    break
                }
                if e.localizedDescription.contains("empty cursor") {
                    // 光标又被占用了 (并发操作竞争) → 再清一次, 下轮重试
                    _ = await dropCarriedItemInternal()
                }
                // count 竞争 ("Only N available") / 其他错误 → 下轮用新状态重试
            } catch {
                // 网络错误 → 下轮重试
            }
        }

        // 步骤 4: 旧服务器回退 — 逐槽串行 DROP_ALL
        if !serverHasToss {
            actionMessage = "服务器不支持批量丢弃接口, 改用逐槽丢弃…"
            await dropAllItemsLegacy()
            await restoreRotation(yaw: originalYaw, pitch: originalPitch)
            return
        }

        // 步骤 5: 最终同步背包 + 汇报结果
        await loadInventory()
        let remaining = inventory?.slots.reduce(0) { $0 + $1.count } ?? 0
        if remaining == 0 {
            actionMessage = "已丢弃全部物品"
        } else if tossedSuccess {
            actionMessage = "丢弃完成, 剩余 \(remaining) 件 (部分物品可能被 Bot 重新捡回)"
        } else {
            actionMessage = "丢弃失败, 物品未变化, 请重试"
        }
        await restoreRotation(yaw: originalYaw, pitch: originalPitch)
    }

    /// 恢复丢弃前的视角 (丢弃时会先抬头防止物品被捡回)
    @MainActor
    private func restoreRotation(yaw: Double?, pitch: Double?) async {
        guard let yaw, let pitch else { return }
        try? await SoulFireAPI.setRotation(instanceId: instanceId, botId: botId, yaw: yaw, pitch: pitch)
    }

    /// 兼容旧版服务器的逐槽串行丢弃 (无 /v1/inventory:toss 时使用)
    @MainActor
    private func dropAllItemsLegacy() async {
        guard let inv = inventory else { return }
        let slotsToDrop = inv.slots.filter { $0.count > 0 }.map { $0.slot }
        guard !slotsToDrop.isEmpty else {
            actionMessage = "背包为空, 无可丢弃物品"
            return
        }

        // 乐观更新: 本地立即清空所有有物品的槽位 (UI 立即反馈)
        if var inv = self.inventory {
            inv.slots.removeAll { $0.count > 0 }
            self.inventory = inv
        }

        var failed = 0
        for slot in slotsToDrop {
            do {
                let resp = try await SoulFireAPI.clickInventorySlot(
                    instanceId: instanceId, botId: botId, slot: slot, clickType: "DROP_ALL"
                )
                if !resp.success {
                    failed += 1
                }
            } catch {
                failed += 1
            }
        }

        await loadInventory()
        actionMessage = failed == 0
            ? "已丢弃 \(slotsToDrop.count) 个槽位物品"
            : "丢弃完成, \(failed)/\(slotsToDrop.count) 个失败"
    }

    /// 放下当前手持物品 (carriedItem) 到指定空槽位
    @MainActor
    func putDownCarriedItem() async {
        guard let inv = inventory, inv.carriedItem != nil else {
            actionMessage = "没有手持物品"
            return
        }
        let occupiedSlots = Set(inv.slots.map { $0.slot })
        let emptySlot = (Array(9...44)).first { !occupiedSlots.contains($0) } ?? 9
        do {
            let resp = try await SoulFireAPI.clickInventorySlot(
                instanceId: instanceId, botId: botId, slot: emptySlot, clickType: "LEFT_CLICK"
            )
            if resp.success {
                actionMessage = "已放下 \(inv.carriedItem?.shortItemName ?? "手持物品")"
                // 乐观更新: 本地立即把 carriedItem 移到空槽位
                if var inv2 = self.inventory, let carried = inv2.carriedItem {
                    var movedItem = carried
                    movedItem.slot = emptySlot
                    inv2.slots.append(movedItem)
                    inv2.carriedItem = nil
                    self.inventory = inv2
                }
            } else {
                actionMessage = resp.error ?? "放下失败"
            }
            refreshInventorySilently()
        } catch {
            actionMessage = "放下失败：\((error as? APIError)?.localizedDescription ?? "")"
        }
    }

    /// 丢弃当前手持物品 (carriedItem) 直接扔出
    @MainActor
    func dropCarriedItem() async {
        guard inventory?.carriedItem != nil else {
            actionMessage = "没有手持物品"
            return
        }
        let name = inventory?.carriedItem?.shortItemName ?? "手持物品"
        if await dropCarriedItemInternal() {
            actionMessage = "已丢弃 \(name)"
        } else {
            actionMessage = "丢弃手持物品失败"
        }
        refreshInventorySilently()
    }

    /// 丢出光标手持物品的内部实现 — 优先点击背包外 (slot=-999) 一步丢出整组;
    /// 失败时回退到旧版两步 (放下到空槽位再 DROP_ALL)。
    /// 一键丢弃流程也会调用 (toss 接口要求空光标)。
    @MainActor
    private func dropCarriedItemInternal() async -> Bool {
        guard let inv = inventory, inv.carriedItem != nil else { return true }

        // 首选: 点击背包外 (slot=-999) = 丢出整组手持物品, 一次往返
        // (OpenAPI 明确支持: "Special value: -999 for clicking outside the inventory (dropping items)")
        do {
            let resp = try await SoulFireAPI.clickInventorySlot(
                instanceId: instanceId, botId: botId, slot: -999, clickType: "LEFT_CLICK"
            )
            if resp.success {
                // 乐观更新: 本地立即清掉 carriedItem
                if var inv2 = self.inventory { inv2.carriedItem = nil; self.inventory = inv2 }
                return true
            }
        } catch {
            // 走旧版回退
        }

        // 回退: 先放下到空槽位, 再 DROP_ALL 那个槽位 (旧版语义, 两次往返)
        let occupiedSlots = Set(inv.slots.map { $0.slot })
        let emptySlot = (Array(9...44)).first { !occupiedSlots.contains($0) } ?? 9
        do {
            let resp1 = try await SoulFireAPI.clickInventorySlot(
                instanceId: instanceId, botId: botId, slot: emptySlot, clickType: "LEFT_CLICK"
            )
            guard resp1.success else { return false }
            let resp2 = try await SoulFireAPI.clickInventorySlot(
                instanceId: instanceId, botId: botId, slot: emptySlot, clickType: "DROP_ALL"
            )
            if resp2.success {
                if var inv2 = self.inventory { inv2.carriedItem = nil; self.inventory = inv2 }
                return true
            }
        } catch {
            return false
        }
        return false
    }
}

enum MovementAxis: CaseIterable {
    case forward, backward, left, right, jump, sneak, sprint
}
