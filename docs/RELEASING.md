# v1.7.0 发版准备与公开发布

只在本机使用 Sparkle 2.9.6 的专用 Keychain 账户 `com.aniketbudhwani.budsbar.updates` 签名。`Resources/SparklePublicKey.txt` 仅保存公钥；私钥应由维护者在仓库外备份，不能提交、写入 CI 或随安装包分发。备份未确认时不要公开发布。

1. 确认待发布源码已提交且工作树干净，`Resources/Info.plist` 两个版本字段均为 `1.7.0`。先跑 `swift build`、`swift test`、`swift test -c release`、`python3 -m unittest discover -s Tests/ReleaseTests -v`、`bash build.sh debug`、`bash scripts/verify-app-bundle.sh`、`bash scripts/test-update-signatures.sh`，保留终态日志。CI必须对应候选的精确提交；本地测试不替代CI。
2. 运行 `bash scripts/prepare-release.sh 1.7.0`。脚本只在本地构建 Release App，并产出被 Git 忽略的 `dist/v1.7.0/`，不会安装或上传。签名需要访问本机 Keychain；脚本拒绝测试feed和公钥覆盖，并在构建前核对版本。
3. 运行 `bash scripts/verify-release.sh 1.7.0 dist/v1.7.0` 复核 DMG、ZIP、appcast 与正式 Keychain 公钥，包括挂载DMG后的实际App完整性。不要修改签名后的 ZIP 或 appcast。
4. 按v1.7任务记录真实Air5固件、Mac/macOS、输入设备和候选SHA。先备份EQ与默认音频配置；完成典型场景各10次、取消/断连、外部曲线变化和性能验收，记录每步确认/失败与耗时。15s总上限、3s发送确认窗、5s鲜度须结合实测冻结；手机不可用时只能写模拟证据。
5. 单独完成隔离的 1.6 → 1.7 安装及Sparkle更新验收；记录方案迁移、库保留、下载、验证、安装、重启以及蓝牙权限和控制结果。旧`localEqualizerSchemes`键不得删除，损坏或未来版本的库保留并按只读恢复路径处理。降级再升级也应保留新库。`/Applications`安装和真实耳机设置需要对应授权；未执行专项明确列为待验收。升级可能重新请求蓝牙权限。
6. 安装器默认安装到`/Applications`，支持`sh install.sh <安装目录>`。它先验证下载包和同卷暂存副本，保留旧App后替换；失败时恢复旧App。安装故障测试只使用临时目录和shell工具stub，不替代真实更新与权限验收。安装器不读写方案库，迁移由新版App首次启动完成。
7. 仅在P0及人工门禁通过、获公开发布批准后，核对候选提交CI，再创建 `v1.7.0` tag/Release，上传 `OPPO-Earbuds-Mac-Controller-v1.7.0-macOS.dmg`、`BudsBar-1.7.0.zip`、`appcast.xml`，以 `docs/RELEASE_NOTES_v1.7.0.md` 为发布说明并移除候选限定。读取公开 Release 资产及 `releases/latest/download/appcast.xml` 确认链接有效，再将README下载地址和`install.sh`中的VERSION、URL、注释切到1.7.0，并同步安装测试fixture版本。

准备期间安装脚本与README下载地址固定指向已公开的 v1.6.0 资产，不使用尚未存在的 v1.7.0 下载链接。候选源码推送、生成本地签名资产、安装、真实配置与公开发布是不同动作；准备完成不会让正式客户端发现 1.7.0。保留Bundle ID、公钥、正式feed、macOS26最低要求及ad-hoc签名体系。
