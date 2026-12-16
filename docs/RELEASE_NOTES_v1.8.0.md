# OPPO 耳机 Mac 控制器 v1.8.0 · 声音有回应

[下载 v1.8.0 DMG](https://github.com/Zeno-cc/OPPO-Earbuds-Mac-Controller/releases/download/v1.8.0/OPPO-Earbuds-Mac-Controller-v1.8.0-macOS.dmg) · [SHA-256 校验文件](https://github.com/Zeno-cc/OPPO-Earbuds-Mac-Controller/releases/download/v1.8.0/SHA256SUMS.txt) · Apple Silicon（arm64）· macOS 26 或更高版本

## 新版经典连接提示

新版「经典右上角」连接提示（HUD）把耳机状态和电量集中在屏幕右上角。默认仍为「自动」，也可以选择「始终悬浮」。 [查看浅色与深色对照图（模拟数据）](https://github.com/Zeno-cc/OPPO-Earbuds-Mac-Controller/blob/v1.8.0/README.md)

## 六项新动效

- **降噪与通透**　耳机确认切换后，降噪波纹向内收拢，通透波纹向外展开。
- **重新连接**　连接恢复时，提示中的双耳图标轻轻靠拢。
- **调整 EQ**　曲线跟随滑块移动，松手时像琴弦一样轻颤。
- **场景进度**　逐项显示执行结果，全部满足后才显示勾号。
- **电量变化**　电量条随读数填充，充电时闪过一道亮光。
- **场景个性**　专注、游戏、音乐、通勤和睡眠各有动效。编辑场景时选择床形图标即可指定睡眠动效。

开启 macOS「减少动态效果」后，动效会简化，仍可查看状态和执行结果。

## 安装与升级

- **从 v1.6.0 或 v1.7.0 升级**　建议先导出个人 EQ。点击菜单栏面板的更新按钮，按钮变蓝后再点一次，按提示安装并重启应用。
- **已安装 v1.8.0 内部体验版**　Sparkle 不会提示同版本更新。请先备份个人 EQ 和偏好设置，退出体验版，再用正式版 DMG 手动替换应用。
- **首次安装或手动升级**　下载 DMG，退出正在运行的旧版，将应用拖入「应用程序」，如有提示则选择替换。旧版 `install.sh` 仍安装 v1.6.0。

首次启动或升级后，macOS 可能要求重新授权蓝牙。

## 公开版限制

与 v1.7.0 相同，DMG 和 Sparkle 更新 ZIP 包含同一份应用，采用 ad hoc 临时签名，不含个人证书，未经 Apple 公证。macOS 可能阻止打开。Sparkle 使用 EdDSA 验证更新源和 ZIP 的签名。

**公开版无法使用 macOS「快捷指令」动作。** 菜单栏控制和自定义快捷键仍可使用。
