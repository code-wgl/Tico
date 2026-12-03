<div align="center">
  <img src="Assets/AppIcon/Tic-256.png" width="120" alt="Tico app icon">
  <h1>Tico</h1>
  <p><strong>把想法和待办留在桌面上。</strong></p>
  <p>Native floating notes and task lists for macOS.</p>

  [![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
</div>

Tico 是一款 macOS 桌面便签应用。每张便签都是独立的窗口，适合随手记录、整理任务，并在工作时保持内容可见。它基于开源项目 [Tic](https://github.com/kasvith/tic) 构建，并在此基础上持续改进。

Tico is a native macOS sticky-note app for keeping notes and tasks close at hand. It builds on the open-source [Tic](https://github.com/kasvith/tic) project.

## 功能 Features

- **桌面便签**：创建、移动、缩放和收起便签；可按需置顶或显示在所有空间。
- **任务与 Markdown**：使用清单、子任务和 Markdown 组织内容，支持拖动调整任务顺序。
- **外观与管理**：为便签选择颜色和背景，搜索便签，并在下次启动时恢复窗口状态。
- **本地存储**：通过 SQLite 保存便签和任务；正式版与开发版使用各自的数据目录。
- **更多工具**：提供图片、提醒、导入导出，以及可在设置中开启的 MCP 集成。

## 系统要求 Requirements

- macOS 14 或更高版本。
- 从源码构建需要 Swift 6.0 或更高版本，以及与项目依赖兼容的 Xcode 和 macOS SDK。项目开发规范使用 Swift 6.2 / Xcode 26。

## 安装 Installation

下载 [Tico 1.0.14 安装映像](https://github.com/code-wgl/Tico/releases/download/v1.0.14/Tico-v1.0.14.dmg)，打开后将 Tico 拖入 Applications 文件夹。也可以在 [GitHub Releases](https://github.com/code-wgl/Tico/releases) 查看其他下载文件和发行说明，或按下方步骤从源码构建。

本项目的本地打包脚本使用 ad-hoc 签名；这种签名不等同于 Apple Developer ID 签名或公证，其他 Mac 的首次打开体验可能受到 macOS 安全设置影响。

## 从源码构建 Build from source

```sh
git clone git@github.com:code-wgl/Tico.git
cd Tico
swift build
swift test
./scripts/package.sh           # 开发版，使用独立数据目录
./scripts/package.sh --stable  # 正式版
```

项目使用 Swift Package Manager 管理依赖，首次构建需要联网下载依赖。打包产物位于 `dist/development/` 或 `dist/stable/`；使用 `--open` 可在打包后打开应用。也可使用 `open Package.swift` 在 Xcode 中打开项目。

1.0.12 正式版会检查本项目的 GitHub Releases，也可以从菜单栏手动检查；选择安装后会验证下载包的校验和、版本、应用标识与签名。现有 1.0.11 安装包没有启用此功能，首次升级需手动下载安装。由于发行包使用 ad-hoc 签名，校验和与签名完整性检查不能替代 Apple Developer ID 身份验证或公证。

1.0.12 中的长剪贴板便签会分段显示和编辑，并按当前段加载图片；翻页不删除其他内容。分段模式下，全选与撤销仅作用于当前段，切换分段或大段输入后自动重新分段会清除当前撤销历史。

## 自动构建与发行 CI and releases

推送到 `main`、提交 pull request 或手动运行 CI 时，GitHub Actions 会构建支持 Apple Silicon 和 Intel 的通用应用，并在构建成功后将 ZIP、DMG 和 SHA-256 校验文件保存为该次运行的 **Artifacts**（保留 14 天）。这些是持续集成产物，完整测试结果请查看同一次运行中的 Test 和 Lint 任务。

推送形如 `v1.0.12` 的版本标签会启动正式发行流程：先运行测试，通过后构建、校验并发布到 GitHub Releases。发布包目前采用 ad-hoc 签名，未经过 Apple 公证。

> 兼容已有用户数据：正式版保留原 Tic 的应用标识和 `~/Library/Application Support/Tic/` 数据目录；开发版使用独立目录。备份和迁移时请注意保护自己的便签数据。

## 使用 Usage

1. 从菜单栏创建或查找便签，或使用 **⌘N** 新建。
2. 在便签内输入内容、管理任务，拖动调整位置和尺寸。
3. 双击标题栏可收起或展开便签；在设置中调整快捷键和其他偏好。
4. 需要 AI 客户端访问时，在应用的 MCP 设置中开启并按界面说明配置。

### 备份与云同步

菜单栏的“备份”和“恢复备份”可保存完整数据库并把备份中的便签恢复为副本，不覆盖现有便签。备份包括任务、图片和剪贴板记录；文件未加密，应存放在可信的位置。恢复副本时不会改变当前应用偏好或剪贴板收集目标。

可在设置中开启每日自动备份，最近 7 份保存在应用数据目录的 `Automatic Backups` 文件夹。自动备份只清理自己生成的旧备份，不删除手动导出的文件。

WebDAV 同步是默认关闭的实验功能，尚未完成真实 WebDAV 服务及双设备端到端验证。在设置的“云同步”中，可填写私人 WebDAV 目录的 HTTPS 地址、账号和密码，验证连接后再开启同步。密码保存在 macOS 钥匙串。启用后应用启动时及运行期间定期同步，也可手动同步。为保护尚在编辑的内容，接收云端修改需要关闭所有便签或重新启动应用；不同设备并发修改同一便签时会暂停并提示选择版本，其他有内容的版本保留为副本。请先保留本地备份。

所有参与同步的设备应使用支持该同步格式的相同新版 Tico；较旧的测试版本无法处理合并后的冲突记录。首次连接使用新设备和专用测试目录验证后，再用于重要数据。

WebDAV 服务器保存便签、任务、图片及可能包含敏感信息的剪贴板内容。HTTPS 保护传输过程，但云端文件没有端到端加密，服务器运营者能够读取。同步记录包含历史版本，大量图片或剪贴板内容可能占用较多流量和服务器空间。

### Google Drive 备份与同步

1. 登录 [Google Drive 桌面版](https://support.google.com/drive/answer/12178485)，在「我的云端硬盘」中建一个私人文件夹，例如「Tico」。
2. 在 Tico 的「设置 → 云同步」中选择这个文件夹。「备份到 Google Drive」会将完整备份写入 `Backups`，可用「从 Google Drive 恢复」将其中的便签恢复为副本。备份可以单独使用。
3. Google Drive 同步默认关闭。若要在多台 Mac 同步便签，先关闭 WebDAV 同步，再开启「通过 Google Drive 同步」。等第一台 Mac 上的 `Revisions` 文件夹通过 Google Drive 传输完毕，再在其他 Mac 选择同一个云端文件夹。接收其他设备的修改时，需要关闭便签或重启 Tico。

备份恢复和双设备同步已用临时共享文件夹验证，尚未通过真实 Google Drive 账号联调。Tico 显示的是本机 Drive 文件夹的写入与同步结果。上传或下载是否完成，请在 Google Drive 桌面版中查看。流式传输模式下，可将 Tico 文件夹设为「可离线访问」。备份和同步文件含便签、任务、图片和剪贴板内容，未做端到端加密。启用或切换同步位置时，已有的便签版本历史也会写入所选位置。

## 项目结构 Project structure

| 路径 | 用途 |
| --- | --- |
| `Sources/Tic/` | SwiftUI / AppKit 应用、窗口管理、数据库和 MCP 实现 |
| `Tests/TicTests/` | Swift 测试 |
| `Assets/`、`Packaging/` | 图标和应用打包资源 |
| `scripts/package.sh` | 本地开发版和正式版打包脚本 |
| `site/` | 项目网站 |

## 参与贡献 Contributing

欢迎提交 issue 和 pull request。提交前请描述问题或使用场景，保持修改范围清晰，并在本地运行 `swift build` 和 `swift test`。涉及界面、窗口、数据或打包的修改，也请说明实际验证方式和已知限制。

## 致谢与许可 Credits and license

Tico 基于 [Kasun Vithanage 的 Tic](https://github.com/kasvith/tic)。感谢原作者和所有贡献者。本项目按 [MIT License](LICENSE) 发布；原项目版权声明保留在许可证文件中。
