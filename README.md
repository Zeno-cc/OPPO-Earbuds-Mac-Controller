# OPPO 耳机 Mac 控制器

在 Mac 菜单栏查看耳机电量、切换降噪和通透，或一键应用常用场景。

**[下载 v1.7.0 · DMG](https://github.com/Zeno-cc/OPPO-Earbuds-Mac-Controller/releases/download/v1.7.0/OPPO-Earbuds-Mac-Controller-v1.7.0-macOS.dmg)**　·　[所有版本](https://github.com/Zeno-cc/OPPO-Earbuds-Mac-Controller/releases)　·　[故障帮助](#故障帮助)

> **仅适用于 Apple Silicon（arm64），需 macOS 26 或更高版本。**  
> v1.6.0 可通过 Sparkle 在应用内升级。DMG 和更新 ZIP 包含同一份应用。公开版采用 ad hoc 临时签名，不含个人证书，未经 Apple 公证，macOS 可能拒绝打开。  
> **公开版无法使用 macOS「快捷指令」动作。** 菜单栏快速控制和自定义快捷键仍可使用。

<p align="center">
  <img src="docs/images/panel-light.png" width="48%" alt="浅色模式下的耳机控制面板">
  <img src="docs/images/panel-dark.png" width="48%" alt="深色模式下的耳机控制面板">
</p>

## v1.7.0 亮点

- **紧凑面板**　电量、降噪和音效集中在一个面板里。Air5 Pro 主面板最多显示三个收藏场景。
- **灵动岛式连接提示**　默认采用“自动”样式。提示在刘海屏上贴顶展开，在外接显示器或无刘海屏幕上自动改为顶部悬浮。
- **一键切换场景**　Air5 Pro 可组合降噪、EQ 和游戏模式。例如，“专注”可开启深度降噪、关闭游戏模式，同时保留当前 EQ。
- **批量删除本地 EQ**　在“Mac 本地方案”中点“选择”，勾选多项或全选，再确认删除。耳机里的曲线、当前草稿和场景中保存的 EQ 都会保留。

## 安装与升级

- **从 v1.6.0 升级**　建议先导出个人 EQ。点击菜单栏面板的更新按钮，按钮变蓝后再点一次，按提示安装并重启应用。
- **首次安装或手动升级**　下载 DMG，退出正在运行的旧版，将应用拖入「应用程序」，如有提示则选择替换。旧版 `install.sh` 仍安装 v1.6.0。

首次使用时，先在系统蓝牙设置中配对耳机，再允许应用访问蓝牙，在菜单栏面板选择耳机并点击「连接」。升级后可能需要重新授权。

<details>
<summary>核对 v1.7.0 安装包的 SHA-256</summary>

从正式发布页下载 [SHA256SUMS.txt](https://github.com/Zeno-cc/OPPO-Earbuds-Mac-Controller/releases/download/v1.7.0/SHA256SUMS.txt)。如果 DMG 保存在“下载”文件夹，在终端运行以下命令，将输出与校验文件中同名 DMG 的 SHA-256 比对。若不一致，请勿安装。

```bash
shasum -a 256 ~/Downloads/OPPO-Earbuds-Mac-Controller-v1.7.0-macOS.dmg
```

</details>

## 耳机兼容性

| 型号 | 支持范围与限制 |
| --- | --- |
| OPPO Enco Air5 Pro | 主力适配机型。支持电量、固件版本、四档降噪、通透、预设与自定义 EQ、游戏模式和场景。 |
| OPPO Enco Free4 | 已验证关闭、通透及深度、中度、轻度、智能降噪。自适应模式仅显示为降噪，无法主动切换到自适应。 |
| realme Buds T500 Pro | 保留上游机型适配，支持关闭、通透和四档降噪。 |
| 其他型号 | 尚未验证。系统蓝牙配对成功后，应用仍可能无法控制耳机。 |

盒内、盒外状态不代表是否佩戴。双设备自动连接由耳机管理，应用无法指定优先设备或手动切换音源。

## 日常使用

- **看电量**　面板显示左右耳、充电盒电量和充电状态。在“更多”中可开启菜单栏电量、低电量通知和连接浮窗。
- **切换降噪**　按住 Option 点击菜单栏图标，在降噪与通透之间切换。右键可关闭降噪或选择强度，也可在“更多 → 快速控制”录入快捷键。
- **调音效**　Air5 Pro 可选至臻原音、纯享人声、澎湃低音，或在“音效 → 自定义均衡器”按 1 dB 调节十段 EQ。
- **保存 EQ**　Mac 本地方案支持离线编辑和 `.air5eq.json` 导入导出。保存或导入后，需明确启用才会写入耳机。
- **应用场景**　按 EQ、降噪、游戏模式的顺序逐项应用。失败或取消时，后续操作停止，已生效的设置保留。
- **选 Mac 麦克风和输出**　在“更多 → Mac 音频”开启此功能，选择输入和输出并点击“应用”。默认关闭，关闭后不会自动切回原设备。多输入设备的实机切换仍待验证。

## 故障帮助

| 遇到的问题 | 处理方法 |
| --- | --- |
| macOS 阻止打开 | 确认下载来源和校验值，尝试打开一次后，前往“系统设置 → 隐私与安全性”。仅在信任该版本且系统提供“仍要打开”时继续。 |
| 蓝牙已连接，面板无法控制 | 检查“隐私与安全性 → 蓝牙”中的应用权限，确认面板选中了正确的耳机。打开“更多 → 连接诊断”，分别查看系统蓝牙、控制通道和最后有效数据的时间。 |
| 电量显示 `—` 或充电盒电量不变 | 耳机只上报合并电量时，面板可显示合并值，菜单栏不会推算单耳电量。合盖后充电盒可能暂停上报，显示的是本次连接最后读到的值。可开盖后再查看。 |
| 想更改连接提示的位置 | 在“更多 → 连接体验 → 提示样式”中选择“始终悬浮”或“经典右上角”。 |
| 会议应用仍用原来的麦克风 | 检查会议应用是否指定了输入设备。Mac 音频功能只更改系统默认输入和输出。 |

仍有问题可[提交 Issue](https://github.com/Zeno-cc/OPPO-Earbuds-Mac-Controller/issues/new)，附上耳机型号、系统版本和复现步骤。“连接诊断”可在本地预览并导出脱敏 JSON，应用不会自动上传。

## 开发与致谢

[版本说明](docs/RELEASE_NOTES_v1.7.0.md) · [发版流程](docs/RELEASING.md) · [蓝牙协议](docs/PROTOCOL.md) · [Air5 Pro 协议证据](docs/AIR5_PROTOCOL_EVIDENCE.md)

本项目基于 Aniket Budhwani 的 [Realme-TWS-Mac-Controller](https://github.com/anikket-b/Realme-TWS-Mac-Controller) 开发，采用 [MIT License](LICENSE)。

Copyright (c) 2026 Aniket Budhwani
