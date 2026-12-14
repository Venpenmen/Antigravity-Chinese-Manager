# Antigravity Chinese Manager（非官方汉化管理工具）

面向 Windows 的轻量级 BAT + PowerShell 工具，协助管理 [Antigravity Context Viewer (ACV)](https://github.com/elviscjn-cjn/antigravity-context-viewer) 的客户端简体中文、版本更新和原版恢复。**本项目不是 Google 或 ACV 上游的官方项目，不提供 Antigravity 客户端文件。**

## 主要功能

- 读取已安装客户端版本、当前语言与增强组件状态。
- 查询 ACV 的最新稳定版（只认 `vX.Y.Z` 标签）。
- 下载并核验上游源码，在独立副本中预检后，按确认流程安装更新。
- 网络故障时有限尝试 Git HTTP/1.1 / OpenSSL，Git 标签查询可回退官方 API，克隆失败可下载 GitHub 源码归档并逐文件核对 Git blob 哈希；不固定代理节点或端口，不关闭 TLS 证书验证。
- 切换简体中文 / 英文；英文模式可保留上游额度与 Token 监控。
- 在本机建立原始资源备份，提供备份核验和完整恢复入口。

## 环境要求

- Windows 10/11，已安装 Antigravity 桌面客户端；目前脚本默认查找 `%LOCALAPPDATA%\Programs\antigravity\Antigravity.exe`。
- [Git](https://git-scm.com/downloads/win) 可在命令行中使用。
- [Node.js](https://nodejs.org/) **22.4 或更高版本**可在命令行中使用；运行 ACV 不需要另行 `npm install`。
- 可连接 GitHub 获取上游仓库与稳定版标签；源码归档回退使用 Windows 自带的 `curl.exe`，有 GitHub CLI（`gh`）登录状态时可用于 API 限流后的可选认证回退。

已完成的隔离验证包含 Antigravity 2.36.0 + ACV v0.9.3、2.37.0 + v0.9.5，以及 2.40.0 + v1.0.25（1237 个原文件校验通过、zh-CN 启用、正式客户端 ASAR 未修改）。新版本是否兼容仍以本机隔离预检与重启后的实际 UI 验收为准。对不匹配或无法校验的资源，工具将停止安装；客户端更新可能导致汉化失效。

## 使用方法

1. 通过 GitHub **Code → Download ZIP** 下载本仓库并解压，或 `git clone` 仓库。
2. 双击 `ACV_管理入口.bat`，在主菜单查看本地客户端、语言及增强模块状态。
3. 选择 **2 查询在线更新**；选择 **3 安装 / 更新汉化** 时会联网下载稳定版并进行隔离预检。
4. 安装或切换语言前，**手动完全退出 Antigravity，包括系统托盘进程**；工具不会强制结束应用。
5. 按屏幕提示确认安装前备份、来源及版本。完成后重新打开 Antigravity 检查实际界面。
6. 菜单 **4** 切换中英文。菜单 **5 → 1** 可完整恢复安装前资源，**5 → 2** 可核验备份。

启动菜单不会自动联网；查询与安装更新会访问 GitHub。安装与恢复会修改本机 Antigravity 的 `app.asar`，请先保存工作。完整恢复将移除汉化及增强模块，切换英文则保留增强模块。

## 公开版范围

本仓库只分发管理脚本，不包含 Google 客户端、`app.asar`、`app.asar.unpacked`、凭据、日志或个人备份。管理工具需要首次运行时联网获取上游源码，后续相关资源及日志保存在用户本地，并由 `.gitignore` 排除。

本工具采用 **MIT License**。有关 ACV 以及 Antigravity-Chinese-Localization 的署名、许可证和使用来源，请参阅 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 以及 [licenses/ACV-LICENSE.txt](licenses/ACV-LICENSE.txt)。Google、Antigravity 及相关标志归各自权利人所有。

## 已验证与局限

- 已验证：首次安装流程在隔离模拟客户端中通过 ACV v0.9.3 安装及中文启用；v1.0.1 修复 Git 正常 stderr 输出导致克隆中断的问题，并通过真实 GitHub v0.9.5 克隆回归测试。
- v1.0.2：修复隔离预检未复制 `app.asar.unpacked`、未启用上游测试隔离标志导致的长时间探测；修复菜单安装更新时日志重定向吞掉交互确认的问题。已在 Antigravity 2.37.0 + ACV v0.9.5 上完成隔离安装、简体中文启用和清单校验（1204 个原文件通过校验），正式客户端 `app.asar` 哈希保持不变；交互提示已通过可输入测试。
- v1.0.3：修复终端输入包含首尾空格时确认令牌被误判的问题；修复安装失败时 Transcript 尚未释放就向同一日志追加异常、导致原始错误被文件占用异常覆盖的问题。保留大小写敏感的令牌校验。
- v1.0.4：将内部候选类型 `release` 纳入 `Candidate` 参数允许值，修复已安装版本来源于 `updates` 目录时自动识别候选类型触发 ValidateSet 异常的问题。
- v1.0.5：适配上游 v1.0.x 的 `lib/` 源码布局，移除对旧版根目录 `install.js` 等内部文件名的依赖；Git 网络失败可通过 GitHub API / 官方归档回退，归档逐文件校验 Git blob 哈希（含经 `.gitattributes` 约定的 CRLF 转换）。隔离预检额外隔离 HOME、USERPROFILE、APPDATA、LOCALAPPDATA，防止新版插件注册逻辑碰到真实用户目录。
- 尚未验证：在全新用户正式安装目录上完成实际安装并重启验收；未来其他稳定版的跨版本升级；所有可能的用户环境与客户端版本。
- 安装失败时请保留提示和本地日志；不要关闭校验或直接覆盖客户端资源。

发现问题时，请提供客户端版本、ACV 版本及去除账号信息的报错日志。请不要上传 Google 账号、Token 或原始客户端归档。
