import Foundation

// MARK: - 客户端数据 (当前用户 + 服务器版本信息)

struct ClientDataResponse: Codable, Sendable {
    let id: String
    let username: String
    /// SoulFire 2.10+ 不再返回 role, 改用 serverPermissions 数组; 保留为可选兼容旧版
    let role: String?
    let email: String?
    let serverInfo: ServerInfo
    let serverPermissions: [ServerPermission]?
}

/// 服务端权限项 (granted + 可选的 globalPermission 名称)
struct ServerPermission: Codable, Sendable {
    let globalPermission: String?
    let granted: Bool
}

// MARK: - 服务器信息

struct ServerInfo: Codable, Sendable {
    let version: String
    let commitHash: String
    let branchName: String
    let publicApiAddress: String
    let publicWebdavAddress: String
    let publicDocsAddress: String
    let publicMcpAddress: String
    let minecraftVersion: String
}

// MARK: - 实例

struct InstanceListResponse: Codable, Sendable {
    let instances: [InstanceSummary]
}

struct InstanceSummary: Codable, Sendable, Identifiable {
    let id: String
    let friendlyName: String
    let icon: String?
    let botSummary: BotFleetSummary?
}

struct BotFleetSummary: Codable, Sendable {
    /// SoulFire 2.10+ 在新建实例尚未启动任何 bot 时, botSummary 直接返回 {} 空对象
    /// 因此全部字段都改可选, 使用处用 ?? 0 兜底
    let totalBots: Int?
    let desiredBots: Int?
    let onlineBots: Int?
    let startingBots: Int?
    let retryingBots: Int?
    let failedBots: Int?
}

struct InstanceInfoResponse: Codable, Sendable {
    let info: InstanceInfo?
}

struct InstanceInfo: Codable, Sendable {
    let friendlyName: String
    let icon: String?
    let config: InstanceConfig
    let lastModified: String?
}

struct InstanceConfig: Codable, Sendable {
    let settings: [SettingsNamespace]?
    let accounts: [MinecraftAccount]?
    let proxies: [Proxy]?
}

struct InstanceCreateResponse: Codable, Sendable {
    let id: String
}

// MARK: - 设置命名空间 (protobuf Value 宽松解析)

struct SettingsNamespace: Codable, Sendable {
    let namespace: String
    let entries: [SettingsEntry]?
}

struct SettingsEntry: Codable, Sendable {
    let key: String
    let value: JSONValue?
}

/// 宽松 JSON Value — protobuf google.protobuf.Value 的任意类型
enum JSONValue: Codable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let n = try? container.decode(Double.self) {
            self = .number(n)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let a = try? container.decode([JSONValue].self) {
            self = .array(a)
        } else if let o = try? container.decode([String: JSONValue].self) {
            self = .object(o)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSONValue")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let b): try container.encode(b)
        case .number(let n): try container.encode(n)
        case .string(let s): try container.encode(s)
        case .array(let a): try container.encode(a)
        case .object(let o): try container.encode(o)
        }
    }

    var displayString: String {
        switch self {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .number(let n):
            if n == n.rounded() && abs(n) < 1e15 { return String(Int64(n)) }
            return String(n)
        case .string(let s): return s
        case .array: return "[…]"
        case .object: return "{…}"
        }
    }
}

// MARK: - Minecraft 账号

struct MinecraftAccount: Codable, Sendable, Identifiable {
    let type: String
    let profileId: String
    let lastKnownName: String?
    let config: [SettingsNamespace]?

    var id: String { profileId }
}

struct AddAccountRequest: Codable, Sendable {
    let account: MinecraftAccount
}

struct BatchAddAccountsRequest: Codable, Sendable {
    let accounts: [MinecraftAccount]
}

struct BatchRemoveAccountsRequest: Codable, Sendable {
    let profileIds: [String]
}

// MARK: - 代理

enum ProxyType: String, Codable, Sendable, CaseIterable {
    case http = "HTTP"
    case socks4 = "SOCKS4"
    case socks5 = "SOCKS5"
}

struct Proxy: Codable, Sendable, Identifiable {
    let type: String
    let address: String
    let username: String?
    let password: String?

    var id: String { address }
    var proxyType: ProxyType { ProxyType(rawValue: type) ?? .http }
}

struct AddProxyRequest: Codable, Sendable {
    let proxy: Proxy
}

struct BatchAddProxiesRequest: Codable, Sendable {
    let proxies: [Proxy]
}

struct UpdateProxyRequest: Codable, Sendable {
    let proxy: Proxy
}

// MARK: - Bot

struct BotListResponse: Codable, Sendable {
    let bots: [BotListEntry]
}

struct BotListEntry: Codable, Sendable, Identifiable, Hashable {
    let profileId: String
    /// SoulFire 2.10+ 对离线 bot 省略此字段, 改可选
    let isOnline: Bool?
    let liveState: BotLiveState?
    let pingMs: Int?
    let connectionPhase: String
    let accountName: String?
    let status: BotStatus

    var id: String { profileId }

    static func == (lhs: BotListEntry, rhs: BotListEntry) -> Bool {
        lhs.profileId == rhs.profileId && lhs.status.updatedAt == rhs.status.updatedAt
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(profileId)
    }
}

struct BotStatus: Codable, Sendable {
    let profileId: String
    let desiredState: String
    let runtimeState: String
    let lastError: String?
    let updatedAt: String
}

struct BotInfoResponse: Codable, Sendable {
    let liveState: BotLiveState?
    let status: BotStatus?
}

struct BotLiveState: Codable, Sendable {
    let x: Double?
    let y: Double?
    let z: Double?
    /// var 以支持转头时本地乐观更新 (lookDelta/lookAbsolute 立即改朝向, 不等服务端回包)
    var xRot: Double?
    var yRot: Double?
    let health: Double?
    let maxHealth: Double?
    let foodLevel: Int?
    let saturationLevel: Double?
    let inventory: [InventorySlot]?
    let selectedHotbarSlot: Int?
    let dimension: String?
    let experienceLevel: Int?
    let experienceProgress: Double?
    let skinTextureHash: String?
    let gameMode: String?
}

// MARK: - 背包

struct BotInventoryStateResponse: Codable, Sendable {
    let layout: ContainerLayout
    /// slots/var 为 var 以支持操作后本地乐观更新 (点击/丢弃后立即修改副本再赋回)
    var slots: [InventorySlot]
    /// SoulFire 在无手持物品时省略, 改可选
    var carriedItem: InventorySlot?
    /// SoulFire 在未选中快捷栏时省略, 改可选; var 以支持乐观更新
    var selectedHotbarSlot: Int?
}

struct ContainerLayout: Codable, Sendable {
    let title: String?
    let regions: [SlotRegion]?
    let totalSlots: Int?
    let containerType: String?
}

struct SlotRegion: Codable, Sendable {
    let id: String?
    let label: String?
    /// SoulFire 对单槽位 region (如 crafting_output) 省略此字段, 改可选
    let startIndex: Int?
    let slotCount: Int?
    let columns: Int?
    /// SoulFire 对部分 region 省略此字段, 改可选
    let type: String?
}

struct InventorySlot: Codable, Sendable, Identifiable {
    /// var 以支持本地乐观更新 (放下手持物品时需要改槽位号)
    var slot: Int
    let itemId: String
    let count: Int
    let displayName: String?
    let iconBase64: String?
    let iconMimeType: String?

    var id: Int { slot }

    /// 物品简名 (去掉 minecraft: 前缀)
    var shortItemName: String {
        itemId.replacingOccurrences(of: "minecraft:", with: "")
    }
}

struct BotInventoryClickResponse: Codable, Sendable {
    let success: Bool
    let error: String?
}

// MARK: - 语义化批量丢弃 (InventoryService /v1/inventory:toss, schema 2.11.0)
// 服务端在单个控制任务内完成所有丢弃点击, 不会被并发控制任务顶掉 (逐槽点击会被 replace 语义静默丢弃)

struct InventoryScopeBody: Codable, Sendable {
    let instanceId: String
    let botId: String
}

/// 空选择器 = 匹配背包内所有物品
/// (服务端 matches() 对未设置的字段直接放行, 全空 = 全匹配)
struct TossItemSelectorBody: Codable, Sendable {}

/// toss 请求体
/// - count 必须满足 0 < count <= 服务端当前可用物品总数, 否则返回
///   FAILED_PRECONDITION ("Only N matching items are available"), 客户端重拉背包重试即可
/// - 光标有手持物品时直接失败 ("Semantic inventory operations require an empty cursor"),
///   需先通过点击 slot=-999 把手持物品丢出
/// - expectedRevision 传 "0" = 跳过乐观锁检查 (uint64 经 JSON-transcoding 序列化为字符串)
struct TossItemsBody: Codable, Sendable {
    let scope: InventoryScopeBody
    let selector: TossItemSelectorBody
    let count: Int
    let expectedRevision: String
}

/// toss 响应 (actionId + 操作后容器快照)
/// 快照结构与现有背包 UI 模型不同, 故意不解码, 操作后统一用 GET /inventory 拉全量布局
struct TossItemsResponse: Codable, Sendable {
    let actionId: String?
}

// MARK: - 操作请求体

struct SetBotsDesiredStateRequest: Codable, Sendable {
    let botIds: [String]
    let desiredState: String
}

struct RestartBotsRequest: Codable, Sendable {
    let botIds: [String]
}

struct SendChatRequest: Codable, Sendable {
    let message: String
}

struct SetRotationRequest: Codable, Sendable {
    let yaw: Double
    let pitch: Double
}

struct SetMovementStateRequest: Codable, Sendable {
    var forward: Bool?
    var backward: Bool?
    var left: Bool?
    var right: Bool?
    var jumping: Bool?
    var sneaking: Bool?
    var sprinting: Bool?

    // SoulFire OpenAPI 的 JSON 字段名是 jump/sneak/sprint (不带 ing)
    // Swift 属性名保留 jumping/sneaking/sprinting 以匹配 MovementState,
    // 只通过 CodingKeys 把序列化 key 映射成服务端期望的名称.
    // 另: OpenAPI 标注 additionalProperties:false, 服务端会忽略未知字段,
    // 之前发 {"jumping":true} 被当未知字段丢弃, 导致潜行/跳/疾跑完全无效.
    enum CodingKeys: String, CodingKey {
        case forward, backward, left, right
        case jumping = "jump"
        case sneaking = "sneak"
        case sprinting = "sprint"
    }
}

struct SetFlyingRequest: Codable, Sendable {
    let flying: Bool
}

struct BotActionResult: Codable, Sendable {
    let success: Bool?
    let error: String?
}

struct SendChatResponse: Codable, Sendable {
    let result: BotActionResult?
}

// MARK: - 指令

struct CommandScope: Codable, Sendable {
    var global: EmptyObject?
    var instance: InstanceRef?
    var bot: BotRef?

    static func instanceScope(_ id: String) -> CommandScope {
        CommandScope(global: nil, instance: InstanceRef(instanceId: id), bot: nil)
    }

    static func botScope(instanceId: String, botId: String) -> CommandScope {
        CommandScope(global: nil, instance: nil, bot: BotRef(instanceId: instanceId, botId: botId))
    }
}

struct EmptyObject: Codable, Sendable {}

struct InstanceRef: Codable, Sendable {
    let instanceId: String
}

struct BotRef: Codable, Sendable {
    let instanceId: String
    let botId: String
}

struct ExecuteCommandRequest: Codable, Sendable {
    let scope: CommandScope
    let command: String
}

struct CommandResponse: Codable, Sendable {
    let code: Int
}

// MARK: - 日志

struct PreviousLogResponse: Codable, Sendable {
    let messages: [LogEntry]
}

struct LogEntry: Codable, Sendable, Identifiable {
    let id: String
    let message: String
    let instanceId: String?
    let botAccountId: String?
    let scriptId: String?
    let personal: Bool?
    let instanceName: String?
    let botAccountName: String?
    let timestamp: String?
    let loggerName: String?
    let level: String?
}

struct GetPreviousLogsRequest: Codable, Sendable {
    let scope: LogScope
    let count: Int
}

struct LogScope: Codable, Sendable {
    var global: EmptyObject?
    var instance: InstanceRef?
    var bot: BotRef?

    static func instanceScope(_ id: String) -> LogScope {
        LogScope(global: nil, instance: InstanceRef(instanceId: id), bot: nil)
    }

    static func botScope(instanceId: String, botId: String) -> LogScope {
        LogScope(global: nil, instance: nil, bot: BotRef(instanceId: instanceId, botId: botId))
    }
}

// MARK: - 指标

struct GetInstanceMetricsResponse: Codable, Sendable {
    let snapshots: [MetricsSnapshot]
    let distributions: MetricsDistributions?
}

struct GetServerMetricsResponse: Codable, Sendable {
    let snapshots: [ServerMetricsSnapshot]
}

struct MetricsSnapshot: Codable, Sendable {
    let timestamp: String
    let botsOnline: Int?
    let botsTotal: Int?
    let packetsSentTotal: String?
    let packetsReceivedTotal: String?
    let bytesSentTotal: String?
    let bytesReceivedTotal: String?
    let packetsSentPerSecond: Double?
    let packetsReceivedPerSecond: Double?
    let bytesSentPerSecond: Double?
    let bytesReceivedPerSecond: Double?
    let avgTickDurationMs: Double?
    let maxTickDurationMs: Double?
    let avgHealth: Double?
    let avgFoodLevel: Double?
    let totalLoadedChunks: Int?
    let totalTrackedEntities: Int?
    let connections: Int?
    let disconnections: Int?
}

struct ServerMetricsSnapshot: Codable, Sendable {
    let timestamp: String
    let processCpuLoad: Double?
    let systemCpuLoad: Double?
    let heapUsedBytes: String?
    let heapCommittedBytes: String?
    let heapMaxBytes: String?
    let nonHeapUsedBytes: String?
    let threadCount: Int?
    let daemonThreadCount: Int?
    let uptimeMs: String?
    let availableProcessors: Int?
    let totalBotsOnline: Int?
    let totalBotsTotal: Int?
    let totalBotsDesired: Int?
}

struct MetricsDistributions: Codable, Sendable {
    let healthHistogram: [Int]?
    let foodHistogram: [Int]?
}

// MARK: - POV 渲染 (BotService /v1/.../pov:render, schema 2.11.0)
// 服务端用 headless Vulkan 渲染 bot 第一人称视角, 返回 base64 PNG。
// 必须满足: bot 在线 + 有有效 player 和 level。

/// POV 渲染响应
struct BotRenderPovResponse: Codable, Sendable {
    /// Base64 编码的 PNG 图像数据
    let imageBase64: String
    /// 图像 MIME 类型 ("image/png")
    let imageMimeType: String
    /// 本次渲染实际使用的参数
    let metadata: BotRenderPovMetadata
}

/// POV 渲染元数据 (本次实际使用的渲染参数)
struct BotRenderPovMetadata: Codable, Sendable {
    let width: Int?
    let height: Int?
    let fov: Double?
    let maxDistance: Int?
    let cameraX: Double?
    let cameraY: Double?
    let cameraZ: Double?
    let yRot: Double?
    let xRot: Double?
    let includedHud: Bool?
    let includedHands: Bool?
}

// MARK: - 错误

struct APIErrorBody: Codable, Sendable {
    let code: Int?
    let grpcCode: String?
    let message: String?

    enum CodingKeys: String, CodingKey {
        case code
        case grpcCode = "grpc-code"
        case message
    }
}
