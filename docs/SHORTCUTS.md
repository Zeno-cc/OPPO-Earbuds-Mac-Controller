# macOS 快捷指令

v1.8.0 公开 DMG 和 Sparkle 更新 ZIP 中的同一份应用采用 ad hoc 临时签名，不含个人证书，未经过 Apple 公证。macOS 可能拒绝打开应用。**公开版无法使用 macOS「快捷指令」动作。** 请使用菜单栏控制或自定义快捷键。详见[发行说明](RELEASE_NOTES_v1.8.0.md)。

## 内部测试与历史记录

以下工作流仅供具备有效 TeamIdentifier 的测试构建验收。即使系统列出动作，也不代表公开版可以执行。

v1.7.0 的四个动作使用应用中同一份耳机控制服务和场景协调器。执行模式为 macOS 26 的前台模式，系统可能打开主应用；动作不会主动连接耳机或打开场景管理窗。先在主应用完成蓝牙授权并明确连接 Air5 Pro，再运行写设置的动作。用户主动断开后，快捷指令返回断开提示，不会绕过这个选择。

验收时优先在实际分发包上核对 TeamIdentifier。分别在全新安装和 v1.6.0 直升 v1.7.0 后搜索四个动作，选取真实场景，逐项验证暖启动、冷启动和执行结果。保存场景快捷指令后改名再运行，确认仍按 UUID 解析。详见 [I-G1 至 I-G6](ACCEPTANCE_v1.7_v1.8.md)。

### 代码签名与实际执行

2026-10-10 在 macOS 27.0.1 真机验收中，四个动作均可发现，但 ad-hoc 代码签名的 App（`TeamIdentifier=not set`）被系统 `linkd` 拒绝通信。日志明确记录 `Unable to get teamId` 和 `requiresValidatedBundle`，动作尚未进入业务执行层。当时的 ad-hoc 候选不能据此宣称快捷指令可用；需要包含有效 TeamIdentifier 的 Apple 代码签名候选，再分别实测发现、暖启动、冷启动和权限行为。

Sparkle 的 EdDSA ZIP/appcast 签名与 App 的 Apple 代码签名是不同环节；ZIP 验证通过不能替代系统 App Intents 对 App 身份的校验。不要通过重置蓝牙权限、修改动作逻辑或绕过系统校验处理此签名阻塞。

后续本机验收已通过免费 Personal Team 的 Xcode 自动签名流程取得 Apple Development 身份，并安装包含 TeamIdentifier 的本地测试候选。系统已接受该候选通信，状态查询和已有场景执行有真实成功记录；这不代表 Developer ID 公证、公开发行或全部系统门禁通过。免费本机测试和付费发行资格需分别判断。

早期本机验收曾观察到动作代码已返回、快捷指令仍等待。关闭“运行时显示”，并用“停止并输出”明确接出前一动作的返回值后，状态查询可完成。2026-10-15 的单项游戏关闭动作还在指定纯文本输出后成功导出“游戏模式关闭已确认”；原状态查询快捷指令也在相同输出类型下正常结束并导出有效 JSON。先前等待的具体原因仍未确认，不能据此宣称系统弹窗或所有入口的根因已修复。

命令行验收显式指定输出类型，避免依赖自动格式选择：`shortcuts run "你的快捷指令" --output-type public.plain-text --output-path "结果.txt"`。状态动作的纯文本内容仍是 JSON，可保存成 `.json` 并按 JSON 解析。无人值守工作流关闭“运行时显示”；需要交互展示时另接“显示结果”，按系统提示操作。

场景因某项未确认而停止时，先查看实际状态，不要反复重发整个场景。若降噪已经是原模式、仅游戏仍开启，可明确运行“设置耳机游戏模式：关闭”，并通过后续状态中的读回核对。历史超时保持为未确认记录，不能被之后一次成功改写成已确认。

| 动作 | 参数和结果 |
|---|---|
| 应用耳机场景 | 选择应用里已有的场景；按 UUID 读取最新保存版本。全部目标真实确认才返回成功文字，部分完成返回包含已完成/未确认项的错误。 |
| 设置耳机降噪 | 明确选择降噪、通透或关闭。降噪可选深度/中度/轻度/智能；不给强度只进入降噪，不承诺强度。通透/关闭同时填写强度会拒绝并且不发送设置。 |
| 设置耳机游戏模式 | 明确开启或关闭；等待读回，不在接受请求时返回成功。 |
| 获取耳机状态 | 默认只读取已有观测，返回 JSON。可请求刷新已有可读取状态；没有新增降噪查询，不会连接耳机。刷新结果可能是 confirmed/partial/failed/unavailable，历史值仍保留原来源和时间。 |

## 三个主动工作流

1. **专注。** 先在场景管理中创建并保存“专注”（例如深度降噪、EQ 保持、游戏关闭），再在“快捷指令”添加“应用耳机场景”并选择这个真实条目。自定义 EQ 场景应先在主应用明确预配置曲线和启用。模板不会自动创建可执行实体，也不会自动占耳机曲线槽位。
2. **游戏并打开应用。** 保存自己的“游戏”场景，在快捷指令中串联“应用耳机场景”与系统“打开 App”动作，选择已经安装的应用。耳机场景未全部确认时动作抛错，后续步骤不会误以为设置完成。应用不会扫描软件列表或识别你正在玩的游戏。
3. **主动查电量。** 添加“获取耳机状态”，将结果 JSON 转为词典，读取 `battery.left/right/enclosure/combined`。每项先检查 `isUnknown`；未知显示“未知”，不要替换成 0%。`value` 是实际百分比，`source` 说明来源，`asOf` 是原观测时间或 null；null 不代表刚刷新。只有 aggregate 时显示“耳机”，不要复制成左右耳。最后串联“显示结果”。

“专注”“交流”仅是用户创建后的示例名称。场景可重名，快捷指令按 UUID 区分；改名后继续引用同一条目。删除后返回 `SCENE_NOT_FOUND`，需要重新选择，不能用同名的其他场景替代。修改目标后运行读取最新保存版本，不执行旧的实体标题或旧快照。

本地库损坏、缺失或版本不受支持而进入只读恢复时，场景查询和执行返回 `STORAGE_INVALID`。恢复备份仅供在应用中核对和导出，不能把备份中可能已经删除的场景当作现存目标执行。

## 等待、错误与取消

动作直到同一 CommandReceipt 或 SceneExecutionState 的真实终态才结束。其他写设置进行中返回 `BUSY`，不暗中排队。`READBACK_TIMEOUT` 或 `DIFFERENT_STATE` 不代表设置一定没生效，应回到应用核对实际状态后明确重试；不会自动重发 SET 或回滚已完成项。

系统取消发生在发送前时撤下该请求未发设置，保留其他查询。发送后停止后续步骤，等待当前步骤原有确认窗，返回 `CANCELLED_AFTER_SEND` 并保留已发送项真实结果。不会断开控制通道来实现取消，也不会在重连后补发。

`APP_NOT_READY` 要求先启动应用并重试；蓝牙未授权/拒绝时提示回主应用或系统设置授权；`USER_DISCONNECTED` 要求用户明确重新连接。状态默认读取允许查看已有缓存和未知项，同时显示权限提示；请求刷新和写设置都遵守权限、连接检查。

## 主应用接线契约

`EarbudsIntentExecutor` 是 MainActor 上的薄执行层，接收已有 `BudsCommandService` 和 `SceneCoordinator`。它不创建 Buds/会话/传输，不管理连接、不另建 Extension/XPC/daemon。主代理在启动时执行：

```swift
let executor = EarbudsIntentExecutor(
    service: commandService,
    scenes: sceneCoordinator,
    permission: permissionProvider,
    status: statusProvider,
    refreshStatus: refreshProvider
)
EarbudsIntentRuntime.shared.configure(executor: executor)
// 场景保存、重命名、删除、模板保存等列表变化后：
EarbudsIntentRuntime.shared.sceneLibraryDidChange()
// 应用 owner teardown：
EarbudsIntentRuntime.shared.clear()
```

系统参数更新使用实际 `EarbudsAppShortcuts.updateAppShortcutParameters()`。建议实体每次从共享场景库读当前内容，不保留另一份名称索引，不轮询列表。测试可注入 updater，避免写系统参数状态。

Provider 的准确签名：

```swift
permission: @MainActor () -> IntentBluetoothPermission
status: @MainActor () -> EarbudsStatusSnapshot
refreshStatus: @MainActor () async -> EarbudsStatusRefreshOutcome
```

executor 的可选 `library: LocalEqualizerStore = LocalEqualizerStore()` 使用生产默认的同一 LibraryWriter，查询一次完整 snapshot 并检查只读状态。使用隔离/自定义场景库的调用者必须传同一 `SceneStore.libraryStore`，测试不能让场景查询读取生产库。

权限枚举是 allowed/denied/restricted/notDetermined。刷新 provider 必须只读现有接口、有界等待并处理任务取消，按真实读回给 confirmed/partial/failed/unavailable，不能把排队 Bool 当刷新确认，也不能发起连接。即使失败，status provider 仍返回历史观测。runtime 未配置时立即给操作提示，不等待 app-owner 初始化。

`EarbudsStatusSnapshot.project(observation:dateForObservation:systemBattery:firmware:)` 将当前会话实际 FeatureObservation 投影成状态字段。`dateForObservation` 把原 observedAt 映射成 Date；不得在每次状态查询时拿当前 Date 代替旧时间。系统电量由 Buds 的 `BatteryPresentation.Kind`（包括 combined）观测映射成 EarbudsStatusBattery，使用真正 acquisition 时间；缓存 pmset/accessory 不能被重新读取就标为新数据。未历史记录时间的固件 remoteQuery 保留 `asOf: nil`。

所有字段以 `EarbudsStatusField<T>(value:source:asOf:)` 表达，JSON 显式保留 value/source/asOf 的 null 和 isUnknown。noise/ancLevel/equalizer/firmware 为 String，gameMode 为 Bool，battery 四槽为 Int。未知模式/未选中的自定义 EQ 不猜工厂模式；不输出设备地址、远端曲线 ID/名称、主机路径或原始协议。

打包验证的四个实际类型标识固定为 `ApplyEarbudSceneIntent`、`SetEarbudNoiseIntent`、`SetEarbudGameModeIntent`、`GetEarbudStatusIntent`；均声明 `supportedModes = .foreground`，不使用 deprecated openAppWhenRun。AppShortcuts provider 为 `EarbudsAppShortcuts`，实体为 `SceneEntity`，精确查询为 `SceneEntityQuery`。
