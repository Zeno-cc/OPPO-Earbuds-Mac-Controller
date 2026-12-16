# v1.8.0 发布与 Sparkle 更新

公开版面向 Apple Silicon（arm64），最低系统为 macOS 26。与 v1.7.0 相同，DMG 和 ZIP 使用同一份 ad hoc 临时签名应用，不含个人证书，未经 Apple 公证。macOS 可能阻止打开。**公开版无法使用 macOS「快捷指令」动作**，菜单栏控制和自定义快捷键可用。

## 公开发布流程

1. 核对发布提交、标签和应用的两个版本字段。标签为 `v1.8.0`，版本字段均为 `1.8.0`。从同一份签名应用生成 [DMG](https://github.com/Zeno-cc/OPPO-Earbuds-Mac-Controller/releases/download/v1.8.0/OPPO-Earbuds-Mac-Controller-v1.8.0-macOS.dmg) 和保留应用目录的 [BudsBar-1.8.0.zip](https://github.com/Zeno-cc/OPPO-Earbuds-Mac-Controller/releases/download/v1.8.0/BudsBar-1.8.0.zip)，生成 [SHA256SUMS.txt](https://github.com/Zeno-cc/OPPO-Earbuds-Mac-Controller/releases/download/v1.8.0/SHA256SUMS.txt)。
2. 对最终 ZIP 做 Sparkle EdDSA 签名。在 `appcast.xml` 中仅保留 v1.8.0，填写实际字节数、签名和固定地址 `https://github.com/Zeno-cc/OPPO-Earbuds-Mac-Controller/releases/download/v1.8.0/BudsBar-1.8.0.zip`。签名 feed，用旧版内置公钥复核两份签名。
3. 在 [v1.8.0 Release](https://github.com/Zeno-cc/OPPO-Earbuds-Mac-Controller/releases/tag/v1.8.0) 草稿中填写[中文发行说明](RELEASE_NOTES_v1.8.0.md)，上传并核对 DMG、ZIP、校验文件和签名后的 appcast.xml。保留上一版更新源供回退，发布时将此版本设为 Latest。
4. 从[正式更新源](https://github.com/Zeno-cc/OPPO-Earbuds-Mac-Controller/releases/latest/download/appcast.xml) 重新下载 feed 和 ZIP，复核版本、长度和签名。分别记录 v1.6.0、v1.7.0 的 Sparkle 升级、重启和数据保留结果。

`install.sh` 默认仍安装 v1.6.0。已安装 v1.8.0 内部体验版的用户需备份本地库、偏好和旧应用，退出后用正式版 DMG 手动替换。Sparkle 不会提示同版本更新。

Sparkle EdDSA 签名只验证更新来源和完整性，不能替代 Apple 公证或赋予应用 TeamIdentifier。详见[快捷指令限制](SHORTCUTS.md)。

只在本机使用 Sparkle 2.9.6 的专用 Keychain 账户 `com.aniketbudhwani.budsbar.updates` 签名。`Resources/SparklePublicKey.txt` 仅保存公钥；私钥由维护者在仓库外备份，不能提交、写入 CI、诊断或安装包。备份未确认时不要公开发布。保留 `com.aniketbudhwani.budsbar`、正式 feed、公钥、macOS 26 最低要求。

<details>
<summary>历史 v1.7.0 Developer ID 候选流程（不适用于公开版）</summary>

## 候选源码与历史资产

下列 prepare-release.sh 和 verify-release.sh 命令仅供历史参考。脚本限定版本为 `1.7.0`，`Resources/Info.plist` 的 `CFBundleShortVersionString` 和 `CFBundleVersion` 均须与参数一致。使用[正式发行说明](RELEASE_NOTES_v1.7.0.md)。

确认待发布源码已提交、工作树干净，记录完整候选 SHA。准备脚本拒绝覆盖已存在的版本目录；如已有同版本资产，在独立源码目录生成新候选，分别保留资产和 SHA。当前开发工作树的未完成并行改动不得混入正式候选。

## 软件回归与打包

顺序执行并保留每条命令的终态日志；不并行启动多个 Swift 构建。旧七条验证链保留：

```bash
swift build
swift test
swift test -c release
python3 -m unittest discover -s Tests/ReleaseTests -v
bash build.sh debug
bash scripts/verify-app-bundle.sh
bash scripts/test-update-signatures.sh
```

保留协议拆包/粘包、长 EQ 帧、队列节流、旧回调、Free4/T500 样本、HUD、低电量、系统电量和更新配置回归。追加 T17 场景/EQ/迁移及 T18 Intent/音频/诊断用例，不把跳过、隔离假对象或语法解析写成真实系统验收。原生 fixture 覆盖正常、等待、错误、离线和小屏状态；长中文/英文名称、减少动态效果/透明度、增加对比度需各自有证据。记录 50 次主面板开关结果、100 次状态查询后的资源变化及事件环/导出上限。精确候选 SHA 的 CI 与本地结果分开记录。

准备与复核前，导出环境变量 `BUDSBAR_TEAM_ID`（10 位大写字母或数字组成的团队 ID）和 `BUDSBAR_SIGN_IDENTITY`（该团队的 Developer ID Application 证书全名）。核对签名身份、TeamIdentifier、时间戳和强化运行时。ad hoc 包不适用此 Developer ID 验证流程。

```bash
bash scripts/prepare-release.sh 1.7.0
bash scripts/verify-release.sh 1.7.0 dist/unified/v1.7.0
```

准备脚本在本地构建 Release App，生成 `BudsBar-<版本>.zip`、`OPPO-Earbuds-Mac-Controller-v<版本>-macOS.dmg` 和 `appcast.xml`，不会安装、启动、打 tag 或上传。它拒绝测试 feed、公钥覆盖和测试更新构建，核对本机 Keychain 公钥后签名。

复核检查 appcast 的单条版本、正式下载路径、ZIP 字节长度及签名，验证 ZIP/App/DMG 与正式公钥一致；ZIP 解包与只读挂载 DMG 后的实际 App 都交给 `verify-app-bundle.sh "<App 路径>" --distribution`。提取元数据时加载工具链宏插件并包含 `EntityQuery`。分别验证四个动作及 `SceneEntity`，逐一移除任一动作、移除实体或破坏签名的负例均须失败。不要修改签名后的 ZIP 或 appcast。元数据存在仍不能代替安装后的搜索、冷启动或 Sparkle 升级发现。

## 实机与系统验收

以下快捷指令相关步骤仅适用于独立签名测试构建。用该构建核对 TeamIdentifier、系统发现及四动作执行，签名阻塞先解决。执行前记录候选 SHA、版本、实际固件、Mac/macOS、鼠标/触控板、可用输入设备，并备份 EQ 与系统默认输入/输出。结束由用户确认恢复；真实 App 安装、耳机设置和默认音频写入按对应授权执行。

- **场景与 EQ：** H01…09 覆盖连接/合盒/睡眠、典型场景各 10 次、取消和断连、外部曲线变化、保存导入导出、离线草稿、菜单栏及旧快捷入口。失败保留已完成项，无自动回滚、额外 SET 或重连补发。手机不可用时只记录模拟冲突证据。
- **快捷指令：** I-G1…6 分别记录真实 Release App 安装后的系统搜索发现、唯一主应用服务、冷启动/前台续接、权限拒绝/未知、安装与 Sparkle 升级后的动作发现和场景 UUID 解析，以及与 UI 相同的真实失败/取消终态。H10 检查暖/冷启动和取消。四动作及主动专注、游戏串联已有应用、主动电量查询见 `docs/SHORTCUTS.md`；先创建真实场景，再选择实体。
- **Mac 音频：** 默认关闭；启用只枚举/监听。用户明确选择可用输入和耳机输出，应用后按输入→确认→输出→确认执行，只改 default input/output。H11…12 检查实际路由、部分完成、条件恢复、设备离线和外部改动；关闭或重启不自动恢复，不抢回外部修改。没有第二个输入就把双输入切换标为未测。在固定输入的会议/录音应用内部核对设备，不录音验证。
- **诊断与共享 UI：** 三层状态不把播放与控制混为一谈，缓存不补观察时间，导出预览与实际文件一致，原始追踪不进入普通导出。H13 检查辅助显示偏好和窗口尺寸。
- **性能与时限：** 与 1.6 同环境记录 CPU、内存和能耗；3 秒发送确认、5 秒跳过鲜度、15 秒整次场景上限须校准并记录，不以假对象时钟冒充真机耗时。

## 安装、Sparkle、回退与数据

按 [H-14](ACCEPTANCE_v1.7_v1.8.md) 在隔离环境分别验证全新安装、保留数据从 v1.6.0 直升及安装失败恢复。Sparkle 直升使用获授权的测试 feed，与公开更新源隔离，记录下载、验签、替换、重启、权限和实际控制结果。无可用环境标未测。升级后创建场景快捷指令，改名后按原 UUID 执行，删除后应明确报错。

旧 `localEqualizerSchemes` 键不删除，新库不得被损坏/未来版本解析降格覆盖；新库与原始数据保留，损坏进入只读恢复。先导出 EQ JSON，再做回退/重新升级；1.6 只读取保留的旧数据，不承诺理解新版库，也不自动双向同步。音频偏好独立，路由 receipt、pending 和场景永久 active 标记不持久化；重启不自动执行未完成设置或恢复路由。

普通安装仍下载 v1.6.0，默认安装到 `/Applications`。验证本地 v1.7.0 候选时，在仓库根目录保留上述两个签名环境变量，指定已存在的隔离安装目录。候选模式会校验分发签名。

```bash
sh install.sh --candidate dist/unified/v1.7.0/OPPO-Earbuds-Mac-Controller-v1.7.0-macOS.dmg "<已有安装目录>"
```

安装器先验证完整新包和同卷暂存副本，保留旧 App 后替换，失败保护或恢复旧 App；不读写方案库，迁移由新版 App 首次启动完成。安装故障 fixture 只用临时目录及工具 stub，不替代真实更新和权限验收。

本地提交、推送、签名候选、真实安装/配置、公开发布是不同阶段。准备脚本成功只代表本地资产通过该次验证，不代表正式客户端已发现新版本，也不代表硬件/系统门禁通过。

</details>
