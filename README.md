# Codex Account Switcher · Codex 账户切换

在 Windows 上为 Codex 桌面版 / Codex CLI 一键切换多个 ChatGPT 账户（例如 Plus 和 Pro），**不用每次重新登录**。所有账户**共享同一套工作区、记忆、会话历史和配置**。

> 本项目是个人开发的非官方工具，与 OpenAI 没有任何关联，也未获其认可。“Codex”“ChatGPT” 是 OpenAI 的商标。请只用于切换你自己的账户。

![托盘菜单](docs/menu.png)

## 功能

- **托盘切换**：任务栏右下角的图标，角上的彩色圆点代表当前账户。点一下弹出账户列表，当前账户打勾，并显示套餐和邮箱，点哪个就切到哪个。
- **切换后自动打开 Codex**：切换完会自动重新打开 Codex，并确认它真的启动了。如果没打开，会换一种方式再试一次。切换前 Codex 没在运行也会打开，可以在设置里关掉。
- **添加账户**：保存当前账户后让 Codex 回到登录页。登录新账户后，会自动弹出对话框让你给它起名。
- **快照长期有效**：Codex 会自动刷新登录凭据。切换前会先把当前凭据写回它自己的快照，并每 5 分钟同步一次，所以快照不会过期。
- **不怕 Codex 更新**：这是独立的小程序，不修改 Codex 的任何安装文件，Codex 的安装位置和进程都在运行时动态查找。
- **命令行**：同时提供 `cxs` 命令，和托盘共用同一套账户数据。
- **不联网**：只在本机读写文件，不向任何服务器发送数据。

## 安装

系统要求：Windows 10 / 11，系统自带的 Windows PowerShell 5.1，Codex 桌面版（Microsoft Store）或 Codex CLI。

1. 在 [Releases](../../releases) 下载最新的 `codex-account-switcher-vX.Y.Z.zip`。
2. 完整解压。
3. 双击 `install.cmd`。

安装程序会：

- 把程序放到 `%USERPROFILE%\.codex-accounts`；
- 把 `cxs` 命令加入当前用户的 PATH；
- 在桌面和开始菜单创建「Codex 账户切换」快捷方式；
- 启动托盘。

升级时，用新版本重新运行 `install.cmd` 即可，已保存的账户会保留。

## 使用

### 第一次：保存现有账户，再添加第二个

1. 点托盘图标 →「保存当前登录的账户…」，起个名字，比如 `plus`。
2. 点托盘图标 →「添加账户…」。Codex 会重启并停在登录页，在里面登录另一个账户。
3. 登录完成后，切换器会自动提示起名，比如 `pro`。

之后在托盘菜单里点账户名就能切换。

> 添加账户时**不要**用 Codex 自带的“退出登录”。那样可能会让服务器上的这份登录失效，已保存的快照也会跟着失效。「添加账户…」只是把本地凭据挪开，不会注销。

### 命令行

```text
cxs                     列出已保存账户（* = 当前）
cxs <名字>              切换到该账户
cxs save <名字>         把当前登录的账户保存为 <名字>
cxs add                 保存当前账户并退出登录，用来登录新账户
cxs rename <旧> <新>    重命名
cxs remove <名字>       删除某个账户快照
cxs tray                打开托盘切换器
cxs autoopen on|off     切换后是否自动打开 Codex（默认开）
cxs version             显示版本
```

加 `-Yes` 可以跳过确认；切换时加 `-NoOpen` 可以让这一次不自动打开 Codex。

### 设置

托盘菜单 →「设置」：

- **切换前确认**：切换时 Codex 需要重启，默认会先问一句。
- **切换后自动打开 Codex**：默认开。
- **开机自动启动**：开机后自动出现托盘图标。

## 工作原理

Codex 把登录凭据存在 `~/.codex/auth.json`，其余内容（会话、记忆、工作区、配置、插件）放在同一目录的其他文件里。

本工具为每个账户保存一份 `auth.json` 快照，放在 `%USERPROFILE%\.codex-accounts\profiles\<名字>.json`，切换时只替换 `auth.json`，所以其余内容全部共享。

切换流程：

1. 关闭 Codex，避免它把旧账户的凭据写回去；
2. 把当前凭据写回它所属的快照；
3. 换上目标账户的凭据；
4. 重新打开 Codex，并确认它已经启动。

如果设置了 `CODEX_HOME` 环境变量，会改用该目录。这时不会去关闭或重启 Codex 桌面版，因为桌面版只使用默认目录。

## 安全提示

- `profiles` 里的快照就是登录凭据，和 Codex 自己的 `auth.json` 一样以明文存放在本机。**不要把它发给别人，也不要上传。**
- 本工具不联网、不收集任何数据，代码就是仓库里这几个 PowerShell 脚本，可以自行审阅。

## 卸载

双击 `uninstall.cmd`（或运行 `%USERPROFILE%\.codex-accounts\uninstall.ps1`）。

- 默认保留已保存的账户快照。
- 加 `-RemoveProfiles` 会把快照一起删除。
- 卸载不影响 Codex 本身，当前登录的账户保持登录。

## English

A Windows tray app and `cxs` CLI for switching the Codex desktop app / Codex CLI between multiple ChatGPT accounts without logging in again. Workspaces, memories, history and config are shared across accounts.

- **How it works**: it keeps one snapshot of `~/.codex/auth.json` per account and swaps only that file. Before each switch, the current (possibly refreshed) credentials are written back to their own snapshot.
- **Install**: download the release zip, extract it, and run `install.cmd`.
- **Disclaimer**: unofficial; not affiliated with or endorsed by OpenAI.

## 作者

**Cloud Yang**（[@Daoge622](https://github.com/Daoge622)）

## 许可证

[MIT](LICENSE)
