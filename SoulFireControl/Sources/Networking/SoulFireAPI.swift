import Foundation

// MARK: - SoulFire API 门面
// 全部走 APIClient, 路径来自官方 OpenAPI 规范 (schema 2.11.0)

enum SoulFireAPI {
    private static let client = APIClient.shared

    // MARK: 服务器/客户端

    /// 获取当前用户信息和服务器版本 (用于"关于"页与连通性测试)
    static func getClientData() async throws -> ClientDataResponse {
        try await client.request("/v1/client", method: .get, as: ClientDataResponse.self)
    }

    // MARK: 实例

    static func listInstances() async throws -> [InstanceSummary] {
        let resp: InstanceListResponse = try await client.request(
            "/v1/instances", method: .get, as: InstanceListResponse.self
        )
        return resp.instances
    }

    static func createInstance(name: String) async throws -> String {
        struct CreateBody: Encodable { let friendlyName: String }
        let resp: InstanceCreateResponse = try await client.request(
            "/v1/instances", method: .post, body: CreateBody(friendlyName: name), as: InstanceCreateResponse.self
        )
        return resp.id
    }

    static func deleteInstance(id: String) async throws {
        try await client.requestEmpty("/v1/instances/\(id)", method: .delete)
    }

    static func getInstanceInfo(id: String) async throws -> InstanceInfo? {
        let resp: InstanceInfoResponse = try await client.request(
            "/v1/instances/\(id)", method: .get, as: InstanceInfoResponse.self
        )
        return resp.info
    }

    // MARK: Bot

    static func listBots(instanceId: String) async throws -> [BotListEntry] {
        let resp: BotListResponse = try await client.request(
            "/v1/instances/\(instanceId)/bots", method: .get, as: BotListResponse.self
        )
        return resp.bots
    }

    static func getBotInfo(instanceId: String, botId: String) async throws -> BotInfoResponse {
        try await client.request(
            "/v1/instances/\(instanceId)/bots/\(botId)", method: .get, as: BotInfoResponse.self
        )
    }

    /// 启动/停止 bot (desired state)
    static func setBotsDesiredState(instanceId: String, botIds: [String], running: Bool) async throws -> [BotStatus] {
        let state = running ? "BOT_DESIRED_STATE_RUNNING" : "BOT_DESIRED_STATE_STOPPED"
        struct Resp: Decodable { let bots: [BotStatus] }
        let resp: Resp = try await client.request(
            "/v1/instances/\(instanceId)/bots:setDesiredState",
            method: .post,
            body: SetBotsDesiredStateRequest(botIds: botIds, desiredState: state),
            as: Resp.self
        )
        return resp.bots
    }

    static func restartBots(instanceId: String, botIds: [String]) async throws {
        struct Resp: Decodable {}
        let _: Resp = try await client.request(
            "/v1/instances/\(instanceId)/bots:restart",
            method: .post,
            body: RestartBotsRequest(botIds: botIds),
            as: Resp.self
        )
    }

    static func sendChat(instanceId: String, botId: String, message: String) async throws {
        let _: SendChatResponse = try await client.request(
            "/v1/instances/\(instanceId)/bots/\(botId)/chat:send",
            method: .post,
            body: SendChatRequest(message: message),
            as: SendChatResponse.self
        )
    }

    static func setRotation(instanceId: String, botId: String, yaw: Double, pitch: Double) async throws {
        let _: EmptyObject = try await client.request(
            "/v1/instances/\(instanceId)/bots/\(botId)/rotation:set",
            method: .post,
            body: SetRotationRequest(yaw: yaw, pitch: pitch),
            as: EmptyObject.self
        )
    }

    // MARK: POV 渲染 (Bot 第一人称画面)
    // GET /v1/instances/{id}/bots/{botId}/pov:render
    // 服务端用 headless Vulkan 渲染 bot 第一视角为 PNG, 返回 base64 编码图像。
    // 可选参数:
    //   width/height: 像素尺寸 (默认 854x480, 最大 1920x1080)
    //   fov: 垂直视场角 (度, 默认服务端 FOV, 范围 1.0~179.0)
    //   camera_x/y/z: 相机坐标 (默认 bot 眼睛位置)
    //   y_rot/x_rot: 相机朝向 (默认 bot 当前朝向)
    //   include_hud: 是否渲染 HUD (默认 true)
    //   include_hands: 是否渲染第一人称手和手持物品 (默认 true)
    //
    // 用法: 实时画面用默认参数 (跟随 bot 视角); 转头时不需要单独渲染,
    //       setRotation 改变 bot 朝向后下一帧 POV 自动反映新视角。
    static func renderBotPov(
        instanceId: String,
        botId: String,
        width: Int = 640,
        height: Int = 360,
        includeHud: Bool = false,
        includeHands: Bool = true
    ) async throws -> BotRenderPovResponse {
        // 手动构造 query string (APIClient.request 走相对路径, 支持 ?query)
        var queryItems: [String] = []
        queryItems.append("width=\(width)")
        queryItems.append("height=\(height)")
        if !includeHud { queryItems.append("include_hud=false") }
        if !includeHands { queryItems.append("include_hands=false") }
        let query = queryItems.joined(separator: "&")
        let path = "/v1/instances/\(instanceId)/bots/\(botId)/pov:render?\(query)"
        return try await client.request(path, method: .get, as: BotRenderPovResponse.self)
    }

    static func setMovement(instanceId: String, botId: String, state: MovementState) async throws {
        let _: EmptyObject = try await client.request(
            "/v1/instances/\(instanceId)/bots/\(botId)/movement:set",
            method: .post,
            body: state.toRequest,
            as: EmptyObject.self
        )
    }

    /// 部分更新 (只发送非 nil 字段, 其他保持不变)
    static func setMovement(instanceId: String, botId: String, request: SetMovementStateRequest) async throws {
        let _: EmptyObject = try await client.request(
            "/v1/instances/\(instanceId)/bots/\(botId)/movement:set",
            method: .post,
            body: request,
            as: EmptyObject.self
        )
    }

    static func resetMovement(instanceId: String, botId: String) async throws {
        let _: EmptyObject = try await client.request(
            "/v1/instances/\(instanceId)/bots/\(botId)/movement:reset",
            method: .post, as: EmptyObject.self
        )
    }

    static func setFlying(instanceId: String, botId: String, flying: Bool) async throws {
        let _: EmptyObject = try await client.request(
            "/v1/instances/\(instanceId)/bots/\(botId):setFlying",
            method: .post,
            body: SetFlyingRequest(flying: flying),
            as: EmptyObject.self
        )
    }

    static func respawn(instanceId: String, botId: String) async throws {
        let _: EmptyObject = try await client.request(
            "/v1/instances/\(instanceId)/bots/\(botId)/actions:respawn",
            method: .post, as: EmptyObject.self
        )
    }

    static func selectHotbarSlot(instanceId: String, botId: String, slot: Int) async throws {
        let _: EmptyObject = try await client.request(
            "/v1/instances/\(instanceId)/bots/\(botId)/hotbar/\(slot):select",
            method: .post, as: EmptyObject.self
        )
    }

    // MARK: 背包

    static func getInventory(instanceId: String, botId: String) async throws -> BotInventoryStateResponse {
        try await client.request(
            "/v1/instances/\(instanceId)/bots/\(botId)/inventory",
            method: .get, as: BotInventoryStateResponse.self
        )
    }

    static func clickInventorySlot(instanceId: String, botId: String, slot: Int, clickType: String) async throws -> BotInventoryClickResponse {
        // OpenAPI: hotbarSlot 是 required 字段 (用于 SWAP_HOTBAR), 其他 clickType 传 0 忽略
        struct ClickBody: Encodable {
            let clickType: String
            let hotbarSlot: Int
        }
        return try await client.request(
            "/v1/instances/\(instanceId)/bots/\(botId)/inventory/slots/\(slot):click",
            method: .post,
            body: ClickBody(clickType: clickType, hotbarSlot: 0),
            as: BotInventoryClickResponse.self
        )
    }

    /// 语义化批量丢弃 (InventoryService TossItems, schema 2.11.0)
    /// 服务端在单个控制任务内一次丢完所有匹配物品, 客户端只需一次往返;
    /// 相比逐槽 DROP_ALL 点击 (每个点击都是独立控制任务, 会被其他任务顶掉且仍返回 success),
    /// 原子 toss 彻底解决"只丢得部分物品"的问题。
    /// 注意: 光标有手持物品时服务端会拒绝, 需先点击 slot=-999 丢出手持物品。
    static func tossItems(instanceId: String, botId: String, count: Int) async throws {
        let _: TossItemsResponse = try await client.request(
            "/v1/inventory:toss",
            method: .post,
            body: TossItemsBody(
                scope: InventoryScopeBody(instanceId: instanceId, botId: botId),
                selector: TossItemSelectorBody(),
                count: count,
                expectedRevision: "0"
            ),
            as: TossItemsResponse.self
        )
    }

    // MARK: 账号

    static func addAccount(instanceId: String, account: MinecraftAccount) async throws {
        struct Resp: Decodable {}
        let _: Resp = try await client.request(
            "/v1/instances/\(instanceId)/accounts",
            method: .post,
            body: AddAccountRequest(account: account),
            as: Resp.self
        )
    }

    static func batchAddAccounts(instanceId: String, accounts: [MinecraftAccount]) async throws {
        struct Resp: Decodable {}
        let _: Resp = try await client.request(
            "/v1/instances/\(instanceId)/accounts:batchAdd",
            method: .post,
            body: BatchAddAccountsRequest(accounts: accounts),
            as: Resp.self
        )
    }

    static func removeAccount(instanceId: String, profileId: String) async throws {
        try await client.requestEmpty("/v1/instances/\(instanceId)/accounts/\(profileId)", method: .delete)
    }

    static func batchRemoveAccounts(instanceId: String, profileIds: [String]) async throws {
        struct Resp: Decodable {}
        let _: Resp = try await client.request(
            "/v1/instances/\(instanceId)/accounts:batchRemove",
            method: .post,
            body: BatchRemoveAccountsRequest(profileIds: profileIds),
            as: Resp.self
        )
    }

    // MARK: 代理

    static func addProxy(instanceId: String, proxy: Proxy) async throws {
        struct Resp: Decodable {}
        let _: Resp = try await client.request(
            "/v1/instances/\(instanceId)/proxies",
            method: .post,
            body: AddProxyRequest(proxy: proxy),
            as: Resp.self
        )
    }

    static func batchAddProxies(instanceId: String, proxies: [Proxy]) async throws {
        struct Resp: Decodable {}
        let _: Resp = try await client.request(
            "/v1/instances/\(instanceId)/proxies:batchAdd",
            method: .post,
            body: BatchAddProxiesRequest(proxies: proxies),
            as: Resp.self
        )
    }

    static func removeProxy(instanceId: String, index: Int) async throws {
        try await client.requestEmpty("/v1/instances/\(instanceId)/proxies/\(index)", method: .delete)
    }

    static func updateProxy(instanceId: String, index: Int, proxy: Proxy) async throws {
        struct Resp: Decodable {}
        let _: Resp = try await client.request(
            "/v1/instances/\(instanceId)/proxies/\(index)",
            method: .put,
            body: UpdateProxyRequest(proxy: proxy),
            as: Resp.self
        )
    }

    // MARK: 指令

    static func executeCommand(scope: CommandScope, command: String) async throws -> Int {
        let resp: CommandResponse = try await client.request(
            "/v1/commands:execute",
            method: .post,
            body: ExecuteCommandRequest(scope: scope, command: command),
            as: CommandResponse.self
        )
        return resp.code
    }

    // MARK: 日志

    static func getLogHistory(scope: LogScope, count: Int = 300) async throws -> [LogEntry] {
        let resp: PreviousLogResponse = try await client.request(
            "/v1/logs:history",
            method: .post,
            body: GetPreviousLogsRequest(scope: scope, count: count),
            as: PreviousLogResponse.self
        )
        return resp.messages
    }

    // MARK: 指标

    static func getInstanceMetrics(instanceId: String) async throws -> GetInstanceMetricsResponse {
        try await client.request(
            "/v1/instances/\(instanceId)/metrics",
            method: .get, as: GetInstanceMetricsResponse.self
        )
    }

    static func getServerMetrics() async throws -> [ServerMetricsSnapshot] {
        let resp: GetServerMetricsResponse = try await client.request(
            "/v1/server/metrics", method: .get, as: GetServerMetricsResponse.self
        )
        return resp.snapshots
    }
}
