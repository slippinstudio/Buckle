<div align="center">
  <img src="images/readme/app-icon.png" width="160" height="160" alt="Buckle">
  <h1>Buckle</h1>
  <p>把常用的 Mac 小工具，收进菜单栏。</p>
  <p><a href="../README.md">English</a> · <strong>简体中文</strong> · <a href="README.zh-TW.md">繁體中文</a> · <a href="README.ja.md">日本語</a> · <a href="README.ko.md">한국어</a> · <a href="README.de.md">Deutsch</a> · <a href="README.fr.md">Français</a> · <a href="README.es.md">Español</a></p>
</div>

Buckle 是原生 macOS 菜单栏工具，提供系统工具、按语言启动浏览器，以及常用的访达右键操作。后台运行，不显示 Dock 图标。

**[下载 macOS 版本](https://github.com/slippinstudio/Buckle/releases/latest)** · [开发指南](development.md)

> [!NOTE]
> 本文介绍当前源码中的功能。下载版本的具体变化和使用限制，请以对应版本的发布说明为准。

## 安装与首次使用

需要 **macOS 15 或更新版本**，支持 Apple Silicon 和 Intel；CI 构建目标为 Universal 2。

1. 前往 [GitHub 最新发布](https://github.com/slippinstudio/Buckle/releases/latest)，在 **Assets** 中下载 `Buckle-<版本>.dmg`。源码压缩包供开发使用，不是安装包。
2. 更新前，先在已运行 Buckle 的菜单中选择「退出」，等待应用结束。打开 DMG，将 `Buckle.app` 拖入「应用程序」，按需替换旧版本。
3. 打开 `/Applications/Buckle.app`。Buckle 会显示在菜单栏，不显示 Dock 图标；保留一份已安装的应用。
4. 通过菜单栏使用工具或开启访达右键功能。五项访达功能首次使用时默认关闭，之后会保留选择。
5. 在「设置 → 权限」中启用访达扩展或授予所需权限。状态自动刷新；绿色文字和勾选表示已授权或已启用。

尚未关闭或完成过引导的用户，会在正常启动时看到一次使用引导；现有用户也会看到，原设置保留。引导介绍菜单栏入口，可选择访达右键功能、按需授权，并设置开机自启和检查更新频率。修改立即保存，五项访达功能在主动选择前仍默认关闭。不授权也能继续；关闭窗口后，重启和升级都不会自动重开。新用户默认每周检查一次更新，自动安装默认关闭；已有更新偏好保留，支持更新的构建仍可手动检查。 最后在窗口内显示设置完成页，点击「开始使用 Buckle」即可打开菜单。 权限单独放在功能开关之前的一页，可按需授权或直接继续。

> [!IMPORTANT]
> 构建采用 ad-hoc 签名，未经公证。下载的构建可能需要在系统设置中允许运行；更新后可能需要重新授权。

目前尚不能通过 Homebrew 安装。Buckle Cask 在[共享 Tap](https://github.com/slippinstudio/homebrew-tap)发布之前，请使用 DMG。

## 卸载与重新安装

从菜单退出 Buckle 并等待退出，再将 `Buckle.app` 移到废纸篓。只删除 App 会保留设置和引导记录，覆盖安装或重新安装都不会因此再次显示引导。

如果希望重新安装后再显示一次引导，退出 Buckle 后，还需在终端执行：

```bash
defaults delete studio.slippindylan.Buckle onboarding.dismissed
```

这条命令只清除引导关闭记录，保留其他设置、Finder 数据和系统权限。若提示记录不存在，则无需清除。重新安装后手动启动 Buckle，即会显示一次引导；正常升级不要执行此命令。

## 功能一览

<table>
  <tr>
    <td width="36%"><strong>系统工具，点击即用</strong><br><br>手动打开系统内存窗口，查看鼠标重置的进度与结果，或重启系统菜单栏。访达功能可分别开启和关闭，勾选表示已开启。</td>
    <td width="64%" align="center"><img src="images/readme/menu-bar.png" width="310" alt="系统工具，点击即用"></td>
  </tr>
  <tr>
    <td width="36%"><strong>在访达里直接操作</strong><br><br>将隔空投送、在终端中打开、复制路径、将项目移到这里、新建文本文档加入访达右键菜单。在选中的文件夹或当前目录打开终端；多条路径按行复制。</td>
    <td width="64%" align="center"><img src="images/readme/finder-context-menu.png" width="285" alt="在访达里直接操作"></td>
  </tr>
  <tr>
    <td width="36%"><strong>按八种语言启动浏览器</strong><br><br>先选本机浏览器，再选语言。每次打开菜单都会重新检测受支持的浏览器，由应用代码直接启动，无需配置个人脚本。</td>
    <td width="64%" align="center"><img src="images/readme/browser-language.png" width="580" alt="按八种语言启动浏览器"></td>
  </tr>
</table>

四项自定义访达操作在右键菜单与 Buckle 菜单栏菜单中使用一致的彩色图标；隔空投送保留系统图标。

**新建文本文档：**在菜单栏或首次引导中开启，再右键单个普通文件夹或其空白区域。Buckle 创建本地化名称的空 `.txt` 文件，遇到同名时编号且不覆盖，并在访达中选中文件。需要 Finder 扩展，不额外要求辅助功能或自动化权限；不提供自动重命名或访达原生撤销。

## 设置

在「设置 → 通用」管理应用语言、开机自启和检查更新频率（「启动时」「每日一次」「每周一次」「每月一次」「从不」，默认每周一次）以及独立的「自动安装更新」开关（默认关闭）。默认跟随系统，也可选择英语、简体中文、繁体中文、日语、韩语、德语、法语或西班牙语。更改语言后需重启 Buckle。

在 Buckle 菜单栏开启「中键点击退出应用」（默认关闭），然后中键点击 Dock 中正在运行的应用图标，按已保存的动作处理。菜单栏的「中键动作」子菜单可选「正常退出」（默认）或「强制退出…」，不会在每次点击时弹出动作菜单。正常退出允许应用提示保存或取消；强制退出每次均确认并提示未保存内容可能丢失，取消不执行。确认后复核同一应用实例，仅强退该应用，不结束所有辅助进程、不自动升级或重试，也不新增权限。Finder、Dock、WindowManager 和 Buckle 不在处理范围内。需要辅助功能权限；缺少权限时开启该功能会自动打开「设置 → 权限」，若鼠标事件过滤无法启动，权限页也会提供明确的输入监控授权按钮。拖动不会退出应用；识别图标期间，快速首次点击可能直接传给系统。这两项新功能仍需安装版及受支持 macOS 版本的实机验收；macOS 15 是最低目标版本，不代表已验证兼容性。

在「设置 → 鼠标重置」中添加、移除应用，并从预设选项（0–60 秒，默认 3 秒）中选择重新打开应用前的等待时间。修改自动保存，重置过程中暂时禁止编辑。

<p align="center">
  <img src="images/readme/general-settings.png" width="340" alt="通用设置">
  <img src="images/readme/permissions-settings.png" width="340" alt="权限状态">
</p>

截图展示英文界面，可能与已安装版本有所差异。菜单会随已安装的浏览器、已启用的功能及已拷贝的文件变化。

## 使用前须知

- **内存窗口：**手动打开 macOS LowMemoryPanel，内存正常时也可调用。窗口自带的“系统的应用程序内存不足”不是 Buckle 的诊断。该功能使用私有系统调试路径；Buckle 会检查目标内存警告窗口、恢复临时设置，无法确认窗口时报告失败。兼容性仍需逐个 macOS 版本实测。需要辅助功能与 System Events 自动化授权，不进行后台内存监测。
- **重置鼠标：**在「设置 → 鼠标重置」中管理应用名单，默认包含 Moom、MonitorControl、BetterMouse、iShot Pro。每次操作都会先退出名单中正在运行的应用，刷新 macOS 共享偏好与系统权限服务，再统一恢复这些应用。只重新打开原本正在运行的应用。刷新服务可能短暂影响其他应用，并要求管理员授权。已卸载的应用会跳过，空名单也会执行服务刷新。待恢复名单会保存；操作中断后，下次启动会询问是否重新打开这些应用，选择“稍后”会保留记录。
- **重启系统菜单栏：**重启当前用户的 SystemUIServer，无需 sudo；不保证修复其他应用自行管理的图标。
- **浏览器配置：**使用浏览器原有资料与已保存的登录状态，不创建独立配置。多个用户资料的选择遵循浏览器自身行为。切换启动语言前请先退出浏览器；浏览器已经运行时，Buckle 只显示提示。日语启动时按原脚本为浏览器进程指定东京时区；其他语言保留系统时区。不修改 macOS 设置或 IP，也不保证网站语言或地区格式。时区行为仅在 Chrome Beta 上完成实测。
- **访达操作：**复制路径由扩展直接写入纯文本，多条路径按行分隔；其他操作按需启动 Buckle。访达右键操作仅适用于启动卷，以避免 Buckle 替换外置磁盘、磁盘映像或其他挂载卷的侧边栏图标。移动时先在访达拷贝文件，再右键目标文件夹或空白处。Buckle 在访达打开目标文件夹并触发原生移动，需要辅助功能权限以及控制 Finder、System Events 的自动化权限。进度、同名冲突和撤销由访达处理，操作结果以系统对话框为准；Buckle 不等待传输结束。菜单位置由访达决定。Buckle 自定义的访达菜单文字在重启 Buckle 后跟随应用语言，原生 AirDrop 名称跟随系统。 权限页分别显示访达与 System Events 的自动化授权状态。 为避免执行被重新分配的命令，存在自定义访达或全局菜单快捷键时，Buckle 会停止自动移动，请直接在访达中操作。
- **隔空投送：**打开系统分享界面，不等待传输结束。同一时间只允许一个隔空投送会话，其他访达操作仍可使用。Buckle 不会为隔空投送延迟退出，使用分享窗口时请保持 Buckle 运行。
- **更新：**已接入 Sparkle，手动检查在「设置 → 关于」，更新频率菜单（「启动时」「每日一次」「每周一次」「每月一次」「从不」，默认每周一次）和独立的「自动安装更新」开关（默认关闭）在「通用」。开发、CI 验证和测试包禁用更新，正式 Release 构建启用更新。打包开关开启时，main 的完整 CI 构建成功后自动打包、发布尚未发行的版本，再同步签名更新清单和 Homebrew Cask；仅文档或辅助文件变更不发布。在线更新需要已发布的安装包和签名更新清单。

## 从源码构建

<details>
<summary>展开源码构建与开发步骤</summary>

需要 Xcode 26 或更新版本、Node.js、Python 3。Debug 构建无需 Apple 开发者账号。

```bash
git clone https://github.com/slippinstudio/Buckle.git
cd Buckle
bash Scripts/check.sh
bash Scripts/build.sh Debug
```

构建完成后，按用途选择以下一种方式。

### 安装日常使用的版本

先在已运行 Buckle 的菜单栏菜单中选择「退出」，等待应用结束。在访达中，将 `build/DerivedData/Build/Products/Debug/` 下的整个 `Buckle.app` 移入 `/Applications`；如需替换已有版本，也先退出再替换。打开 `/Applications/Buckle.app`，保留一份已安装的应用。

### 开发时运行构建结果

先通过「退出」关闭已有 Buckle，等待应用结束，再执行下方命令。也可以在退出已有应用后，打开 `Buckle.xcodeproj`，运行 `Buckle` scheme 的 Debug 配置。Buckle 只允许一个实例运行：已有实例未退出时，新启动的进程会退出。开发时使用正在测试的构建，不要同时打开安装目录中的副本。

```bash
open build/DerivedData/Build/Products/Debug/Buckle.app
```

</details>

## 开发文档

[开发指南](development.md)包含架构、检查、CI 打包、更新发布、签名与实机验收说明。已发布的安装包见 [GitHub Releases](https://github.com/slippinstudio/Buckle/releases)；[版本变更说明](../CHANGELOG.md)统一使用英文。
