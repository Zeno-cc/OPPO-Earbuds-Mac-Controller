# 架构说明

应用分成纯协议核心和 macOS 界面两层，蓝牙数据只沿一个方向进入状态模型，界面操作也只通过会话层发送命令。

```text
SwiftUI / AppKit 界面
        │
        ▼
Buds（应用状态、设备选择、系统电量兜底）
        │
        ▼
EarbudsSession（连接状态、命令队列、状态归并）
        │
        ▼
ControlTransport ── RFCOMMTransport ── IOBluetooth
        │
        ▼
BudsProtocol + DeviceProfile（帧编解码、型号差异）
```

## 模块职责

- `BudsCore` 不依赖 AppKit、SwiftUI 或蓝牙硬件，负责帧编解码、设备能力、会话状态和命令顺序。
- `RFCOMMTransport` 是唯一直接读写 OPO RFCOMM 控制通道的组件。
- `EarbudsSession` 接收传输事件，将协议报告归并为电量、盒内/盒外位置状态和降噪状态。发送设置后等待耳机回报，不提前修改真实状态。每次电量报告同时记录该槽位的观测时间与连接 generation，供菜单栏判断新鲜度。
- `Buds` 负责 macOS 蓝牙设备发现、自动连接、用户连接意图、系统电量兜底和界面可观察状态。菜单栏的 L/R/C 投影只读取厂商逐槽观测，合并电量与系统兜底值只用于面板和通知。
- `PanelView` 根据设备能力显示功能。未适配型号不会显示可写的降噪控制。

## v1.7 命令、场景与本地库

`BudsCommandService`复用当前`EarbudsSession`和原命令队列，是普通按钮、EQ编辑和场景操作的共同提交入口。每个请求固定会话UUID、连接generation与目标设备，返回accepted、queued、sent和terminal阶段；只有真实回报或完整读回才能确认生效。排队接受不算成功，SET保持单次发送。写租约阻止场景期间的冲突写入，读取和断开仍可用。

`SceneDefinition`、`ScenePlanner`和`SceneExecutionState`在纯核心中保存目标、计算差异并归并步骤结果。`SceneCoordinator`由应用持有，逐项借助同一服务执行EQ、降噪、游戏模式；管理窗口关闭不取消请求。只有同会话5秒内的真实观测才可省略设置，15秒总上限包含预检和排队，发送确认沿用3秒窗口。首个失败停止后续，保留部分确认结果；用户取消不会回滚已经生效的设置，重连不会补发。匹配随观测变化，不持久化活动场景，也不自动纠正外部修改。

自定义EQ场景使用不可变名称、固定频点和十个增益的快照。来源方案UUID/revision用于提示更新，用户删除或修改来源不会悄悄改变场景。远端ID仅存在当前会话的绑定中，执行前重新读取并比较内容；绑定消失或改变时零SET。预配置是明确的选择/启用或新增并启用操作，创建成功但selected尚未确认不能成为就绪。普通场景执行不创建、覆盖或删除曲线。

`LibraryWriter`是本地方案和场景的唯一文件写入者，`LocalEqualizerStore`和`SceneStore`共享它。schema 1库保存到Application Support/com.aniketbudhwani.budsbar/library.json，配套library.backup.json；文件IO在actor内完成。旧UserDefaults的localEqualizerSchemes仅作一次迁移来源且原键保留。提交使用临时文件验证、替换与读回；损坏或未来schema保留原数据并提供只读恢复路径，不降级覆盖。

`EQExchangeCodec`只处理UTF-8个人方案文件：固定格式/profile/schema、256KiB/100条上限、固定十频点、±6整数增益及212 UTF-8字节名称。内容直接比较去重，同UUID不同内容分配新UUID；无效条目使整批不可提交。预览保留库revision，确认时变化则重新预览，导入使用一次事务。导出仅包含选定方案的UUID及内容，无设备地址、耳机ID或选中状态。

`EQDraftCoordinator`把baseline、最新remote与编辑draft分开，selected只作元数据。实质变化或删除会保留脏稿，明确选择载入远端、另存本地、核对后重新提交；每次实际提交前重新读取baseline，写后完整读回。这是跨端冲突提示，不是硬件CAS或自动合并。

## 设备选择

应用只枚举已配对且提供 `oppointeraction` 服务的设备。选择优先级固定为：

1. `BUDSBAR_ADDRESS` 环境变量指定的设备；
2. 用户上次选择的设备；
3. 只有一台兼容设备时自动选择；
4. 有多台且没有历史选择时，由用户从面板中选择。

切换设备时会先关闭旧设备的控制会话，避免命令发往错误的耳机。
