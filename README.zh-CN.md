<div align="center">

# `tri`

**向 [`tobi/try`](https://github.com/tobi/try) 致敬的 Windows / PowerShell 原生实现 —— 轻量日期实验目录与极速模糊切换工具。**

[![CI](https://github.com/Scrates1/tri/actions/workflows/ci.yml/badge.svg)](https://github.com/Scrates1/tri/actions/workflows/ci.yml)
[![在线交互体验](https://img.shields.io/badge/%E5%9C%A8%E7%BA%BF%E4%BA%A4%E4%BA%92%E4%BD%93%E9%AA%8C-%E6%B5%8F%E8%A7%88%E5%99%A8%E4%BD%93%E9%AA%8C-00c8b3?style=flat)](https://scrates1.github.io/tri/?lang=zh)
[![PowerShell](https://img.shields.io/badge/PowerShell-5.1%20%7C%207%2B-2563eb)](#30-%E7%A7%92%E5%BF%AB%E9%80%9F%E4%B8%8A%E6%89%8B)
[![Platform](https://img.shields.io/badge/Platform-Windows%2010%20%2F%2011-0ea5e9)](#%E5%88%9D%E8%A1%B7%E4%B8%8E%E8%87%B4%E8%B0%A2)
[![Dependencies](https://img.shields.io/badge/Dependencies-Zero-10b981)](#%E6%9E%B6%E6%9E%84%E6%80%A7%E8%83%BD%E4%B8%8E%E5%AE%89%E5%85%A8%E4%BF%9D%E9%9A%9C)
[![License: MIT](https://img.shields.io/badge/License-MIT-f59e0b)](LICENSE)

**[English](README.md)** · **简体中文** · **[在线交互演示 ↗](https://scrates1.github.io/tri/?lang=zh)** · **[更新日志](CHANGELOG.md)**

<br />

<a href="https://scrates1.github.io/tri/?lang=zh"><img src="assets/tui-preview.svg" alt="tri 在 Windows PowerShell 中运行的交互式模糊选择界面预览" width="840" /></a>

</div>

---

## 初衷与致谢

首先非常感谢 **Tobias Lütke（[@tobi](https://github.com/tobi)）** 创作并开源了 [`tobi/try`](https://github.com/tobi/try)！我非常喜欢原版的设计理念和顺手体验 —— 给每一个临时原型、深夜灵感或 PR 评审分一个带日期的目录（`YYYY-MM-DD-name`），随手建、随手找、用完随手整理，实在太解决了痛点。

因为自己平时主力在 **Windows 与 PowerShell** 环境下开发，很希望能直接原生用上这份体验，又不想为了它单独折腾 Ruby 或切进 WSL，于是照着原版的思路和交互自己动手做了这个 Windows 版本。由于 PowerShell 将 `try` 作为保留关键字（`try { } catch { }`），所以入口命令取名为 **`tri`**。

### 与原版 `tobi/try` 的对比与我们的小巧思

`tri` 并不是逐行照搬的复刻 —— 在致敬并延续 [`tobi/try`](https://github.com/tobi/try) 核心体验的同时，我们结合 Windows 和 PowerShell 的日常习惯，也加入了不少自己的小巧思和本地化取舍：

| 维度 | 上游 `tobi/try`（原版） | `tri`（本 Windows / PowerShell 版） |
| --- | --- | --- |
| **目标环境** | macOS / Linux 原生（Ruby / Spinel），简洁轻巧 | 面向 Windows 10/11（PowerShell 5.1 & 7+），无需 Ruby、WSL 或 .NET SDK |
| **入口命令** | `try` | `tri` *（避开 PowerShell 保留关键字 `try`）* |
| **Shell 集成** | 通用 POSIX `eval "$(try init)"` 钩子 | 通过 `PSModulePath` 自动发现，进程内调用 `Set-Location -LiteralPath` 并内置原生 Tab 补全，不修改 `$PROFILE` 与 `PATH` |
| **启动方式** | 轻量 Ruby / 原生命令行启动 | 按运行时预编译 C# DLL（冷启动 **117–184 ms**，同终端后续调用 **~0 ms**） |
| **近期访问记录** | 直接利用目录 `mtime`（零额外状态文件） | 独立 `.tri.json`（独占锁 + 原子替换 + 单次扫描陈旧记录清理），不改动项目目录原始时间戳 |
| **模糊匹配思路** | 轻巧直观的子序列与近期加权打分（也是我们的灵感来源） | 改用非贪心 DP 最优匹配，避免长目录名搜后缀关键词被前面零散字符截胡（5,000 目录端到端 **13–17 ms**） |
| **输入与显示细节** | 贴合 POSIX 终端体验 | 补充了东亚宽字符（中文/Emoji）列对齐、字素簇行内光标编辑（`←/→`、`Ctrl-←/→`、`Home/End`、`Delete`、按段回删 `Ctrl-W` / `Ctrl-Backspace`）与 Windows `AltGr` 键盘支持 |
| **Windows 与 Git 安全** | 遵循 POSIX 文件操作习惯 | 迭代式嵌套 Junction/重解析点安全删除、跨盘符安全迁移、`[wt]` worktree 标记，以及 Worktree 删除自动 `prune` 与重命名/毕业链接保活 |
| **范围取舍与扩展** | 原版支持 tmux 等终端复用器标签页重命名等能力 | 未移植终端复用器标签页重命名；额外提供了 `tri list` PowerShell 对象管道、无歧义 slug/模糊命令解析与 `-NonInteractive` 自动化脚本模式 |

> **说明与致谢：** 本项目的核心创意、交互流与模糊评分思路均源于 [`tobi/try`](https://github.com/tobi/try)，在此再次向原作者致谢。`tri` 是一个独立的社区 Windows/PowerShell 移植版本，并非上游官方发布版。

---

## 30 秒快速上手

### 安装

克隆仓库并在 PowerShell 中运行 `.\install.ps1`：

```powershell
git clone https://github.com/Scrates1/tri.git
cd tri
.\install.ps1
tri help
```

> **Windows PowerShell 5.1 执行策略提示：** 全新 Windows 系统上 PowerShell 5.1 默认执行策略为 `Restricted`。如果运行 `.\install.ps1` 时提示禁止运行脚本，可临时使用进程级绕过执行一次安装（不会修改系统策略）：
>
> ```powershell
> powershell -ExecutionPolicy Bypass -File .\install.ps1
> ```

`install.ps1` 会做什么（以及**不会**做什么）：
- 将 `Tri`（`1.3.1`）安装到当前用户“文档”目录下的模块路径：`Documents\PowerShell\Modules\Tri\1.3.1` 与 `Documents\WindowsPowerShell\Modules\Tri\1.3.1`。
- 自动为本机可用的 PowerShell 7（`pwsh`）和 Windows PowerShell 5.1（`powershell`）各自预编译对应运行时的引擎 DLL。
- **不修改** `$PROFILE`、`PATH`、`ExecutionPolicy` 或 Git 配置，**不需要管理员权限**；新开 PowerShell 窗口自动发现 `tri`（并自动启用原生 Tab 补全）。

**升级方式：** 在克隆的 `tri` 目录中运行 `git pull`，重新执行 `.\install.ps1`，然后重新打开 PowerShell 窗口即可加载新版模块与预编译 DLL。

**可选单字母别名：** 如果觉得敲三个字母还是太长，可自行在个人 `$PROFILE` 中添加 `Set-Alias t tri`（`tri` 本身绝不改动 `$PROFILE`）。

<details>
<summary>免安装临时体验（直接导入模块）</summary>

```powershell
Import-Module .\Tri\Tri.psd1
```

首次使用时会自动编译并将 DLL 缓存至 `%LOCALAPPDATA%\Tri\cache`（若缓存目录只读或受限，则自动回退到内存编译）。

</details>

### 第一次使用

```powershell
tri                           # 打开交互式模糊选择界面（~/src/tries 为空时显示引导提示）
tri new api gateway bench     # 创建 C:\Users\you\src\tries\2026-12-03-api-gateway-bench 并进入
tri api                       # 从任意位置快速模糊跳回（预填 "api" 过滤）
tri mv api-bench api-v2       # 自动按无歧义 slug/模糊名重命名 —— 无需手敲 YYYY-MM-DD-
tri grad api-v2               # “毕业”移出 TRI_PATH 至 D:\projects\api-v2（或父目录）并进入
tri new throwaway             # 随手新建一个临时草稿目录
tri rm throwaway              # 交互式 [y/N] 确认后删除（脚本中使用 -Force）
```

---

## 交互式工作流

所有高频操作都在同一个紧凑的终端闭环内完成 —— 无需退出选择器即可重命名、毕业移出或批量清理实验目录，并在行内操作后自动保持当前选中项与滚动位置：

```mermaid
flowchart LR
    Start["tri 或 tri query"] --> Picker["交互式模糊选择器 TUI"]
    Picker -->|"Enter 选中匹配项"| Open["进入目录并记录访问时间"]
    Picker -->|"Enter 选中 + Create"| Create["创建 YYYY-MM-DD-name 并进入"]
    Picker -->|"Ctrl-R"| Rename["行内重命名（预填 slug + 实时预览）"]
    Picker -->|"Ctrl-G"| Graduate["行内毕业移出"]
    Picker -->|"Ctrl-D + Enter + y"| Delete["多选标记并安全删除"]
    Rename -->|"保持光标与滚动 + 状态栏"| Picker
    Graduate -->|"保持光标与滚动 + 状态栏"| Picker
    Delete -->|"自动 prune worktree 并刷新"| Picker
    Picker -->|"Esc / Ctrl-C"| Cancel["取消退出，保持当前目录不变"]
```

---

## 交互界面快捷键

交互式选择器适用于常规 Windows 终端（Windows Terminal、ConHost、VS Code 集成终端等）。在 PowerShell ISE、重定向输入输出或无终端脚本中，请使用[非交互命令](#powershell-%E8%87%AA%E5%8A%A8%E5%8C%96%E4%B8%8E%E8%84%9A%E6%9C%AC)。

| 分类 | 快捷键 | 功能 |
| --- | --- | --- |
| **列表导航** | `↑` / `↓`、`Ctrl-P` / `Ctrl-N`、`Ctrl-K` / `Ctrl-J` | 上下移动选中项 |
| | `PageUp` / `PageDown` | 向上 / 向下翻页 |
| **行内光标编辑** *（搜索 / 重命名 / 毕业均可用）* | `←` / `→` | 按字素簇左右移动光标 |
| | `Ctrl-←` / `Ctrl-→` | 按词/分段左右跳转光标 *（遇到 `-`、`_`、`\`、`/` 或空白即停）* |
| | `Home` / `Ctrl-A` · `End` / `Ctrl-E` | 跳转至行首 / 行尾 |
| | `Backspace` / `Delete` | 删除光标前 / 光标处字符 |
| | `Ctrl-W` / `Ctrl-Backspace` | 按段向后删除 *（遇到 `-`、`_`、`\`、`/` 或空白即停）* |
| | `Ctrl-U` | 清空整行输入 |
| **项目操作** | `Enter` | 进入选中目录、执行 `+ Create`，或在存在删除标记时打开删除确认提示（按 `y` 确认） |
| | `Ctrl-R` | 行内重命名选中项目 *（预填去日期 slug 并实时预览 `-> YYYY-MM-DD-<slug>`；未显式改写日期时保留原前缀）* |
| | `Ctrl-G` | 行内毕业移出选中项目 *（默认去掉日期前缀；支持相对名称、相对子目录如 `work/api-v2` 或绝对/`~` 路径；原地刷新选择器并保持光标/滚动且不切换目录，而命令行 `tri graduate` 会自动进入毕业后的目录）* |
| | `Ctrl-D` | 切换选中项的红色 `[x]` 删除标记 *（标记时自动下移光标便于连续多选，取消标记时保持不动）* |
| | `Esc` | 取消子模式提示 → 清空删除标记 → 退出选择器且不切换目录 |
| | `Ctrl-C` | 取消当前子提示或立即退出选择器 |

**TUI 视觉反馈：**
- Git 关联工作树在列表中显示轻量的 `[wt]` 标记。
- 状态栏采用语义化配色（绿色成功、黄色警告/删除、红色错误），当实验目录为空时展示友好的首次使用引导提示（`No experiments yet -- type a name to create YYYY-MM-DD-<name>`）。

---

## 命令速查与 Git 工作流

### 核心命令

| 命令 | 别名 | 说明 |
| --- | --- | --- |
| `tri` | — | 打开交互式模糊选择器 |
| `tri <query>` | — | 带初始查询词 `<query>` 打开选择器 |
| `tri new <name>` | — | 创建 `YYYY-MM-DD-<name>` *（未加引号的空白自动转为 `-`）* 并进入 |
| `tri cd [query]` | — | 仅从已有项目中选择 *（不显示 `+ Create` 项）* |
| `tri cd <name> -NonInteractive` | — | 面向脚本的严格无歧义跳转 *（0 个或多个匹配时报错）* |
| `tri list [query]` | — | 输出按相关度排序的 `[pscustomobject]` 对象，供 PowerShell 管道处理 |
| `tri rename <old> <new>` | `tri mv` | 重命名项目 *（支持按无歧义 slug/模糊名解析 `<old>`，支持未加引号的多词 `<new>`）*，保留原日期前缀，支持仅改大小写重命名及 Git worktree 链接维护 |
| `tri delete <name> [-Force]` | `tri rm` | 安全删除项目目录 *（支持按无歧义 slug/模糊名解析 `<name>`）*；交互终端下弹出 `[y/N]` 确认，非交互脚本需传 `-Force`，输出 `Deleted <path>` 并自动对主仓库执行 `git worktree prune` |
| `tri graduate <name> [target]` | `tri grad` | 将实验目录 *（支持按无歧义 slug/模糊名解析 `<name>`，支持相对名称、相对子目录如 `work/api-v2`、未加引号的多词 `[target]` 或绝对/`~` 路径）* 移出至毕业根目录，默认去日期前缀并进入 |
| `tri migrate <dir> [name]` | — | 将外部已有目录按原 `LastWriteTime` 修改日期移入实验目录并进入 |
| `tri root` | — | 输出当前生效的实验根目录路径 |
| `tri help` | `--help`、`-h` | 显示内置帮助信息 |
| `tri version` | `--version` | 显示当前版本号（`tri 1.3.1`） |

> **以 `-` 开头、与子命令同名或使用 `--` 时的参数顺序：** PowerShell 在传参前会吃掉未加引号的 `--`，因此传入短横线开头的名称可使用 `tri new -- -demo`（创建 `2026-12-03--demo`），而要按字面量搜索子命令同名词（如 `"list"`），请使用 `tri '--' list`（或 `tri -- -- list`）。注意：命名参数（`-Path`、`-NonInteractive`、`-Force`）必须写在未加引号的 `--` *之前*（否则 PowerShell 会将其当作普通位置文本），或者直接使用带引号的写法 `tri '--' list -NonInteractive`。

### 原生 Tab 补全

导入 `Tri` 模块后会自动注册 PowerShell 原生参数补全器（`Register-ArgumentCompleter`）：
- 第一个参数位置：自动补全子命令（`new`、`cd`、`list`、`rename`/`mv`、`delete`/`rm`、`graduate`/`grad`、`migrate`、`clone`、`worktree`、`root`、`help`、`version`）与现有实验目录名。
- 在 `cd`、`rename`/`mv`、`delete`/`rm`、`graduate`/`grad` 之后：自动补全当前实验根目录（遵循 `-Path` / `$env:TRI_PATH`）中的项目名称。

### Git 工作流

克隆与 worktree 功能需要系统 `PATH` 中已安装 **Git for Windows**。若 Git 命令失败，`tri` 会报错并保持当前工作目录不变。`clone`、`worktree` 与 `.` 均支持未加引号的多词自定义名称。

```powershell
# 克隆仓库（支持显式 clone 或 URL 简写：HTTPS、HTTP、SSH、git@）
tri clone https://github.com/tobi/try.git
tri clone https://github.com/tobi/try.git my copy name
tri https://github.com/tobi/try.git

# 直接检出 GitHub Pull Request（自动 fetch refs/pull/<id>/head 并切换到 detached HEAD）
# 默认命名为 YYYY-MM-DD-<owner>-<repo>-pr-<id>，避免同日评审多个 PR 时重名冲突
tri https://github.com/owner/repo/pull/123
tri https://github.com/owner/repo/pull/123/files   # 同样支持 /commits、/checks、/changes、查询参数与锚点

# 创建独立 Git worktree（显式命令、本地路径简写或当前目录）
tri worktree 'D:\projects\my-repo' experiment
tri 'D:\projects\my-repo' my custom branch test
tri .                                              # 在 Git 仓库（含子目录）内：以仓库根目录名创建 detached worktree
tri . experiment                                   # 在 Git 仓库内：以自定义名称 "experiment" 创建 detached worktree
                                                   # 在非 Git 目录中：平滑回退为创建普通日期前缀实验目录
```

**Worktree 生命周期自动维护：**
- 删除（含交互界面 `Ctrl-D` 批量删除）由 `tri` 创建的 Git worktree 时，会自动对主仓库执行 `git worktree prune` 清理失效元数据。
- 对 Git worktree 执行 `tri rename`、`tri graduate` 或 `tri migrate` 时，优先调用 `git worktree move`（或回退到安全移动 + `git worktree repair`），保持 `.git` 双向引用有效。
- 准备保留在 worktree 中的修改时，可在该目录执行 `git switch -c my-branch`。

### 配置项与路径优先级

| 配置项 | 优先级 / 默认值 | 示例 |
| --- | --- | --- |
| **实验根目录** | `-Path` > `$env:TRI_PATH` > `~/src/tries` | `$env:TRI_PATH = 'D:\experiments'` |
| **毕业目标根目录** | `-Destination` > `$env:TRI_GRADUATE_PATH` > 实验根目录的父目录 *（若实验根目录为盘符根目录则回退到 `$HOME`）* | `$env:TRI_GRADUATE_PATH = 'D:\projects'` |

```powershell
# 当前会话生效
$env:TRI_PATH = 'D:\experiments'
$env:TRI_GRADUATE_PATH = 'D:\projects'

# 单次命令临时覆盖与相对子目录毕业
tri -Path 'D:\experiments'
tri graduate api-gateway-bench -Destination 'D:\projects'
tri grad api-v2 work/api-v2
tri graduate api-gateway-bench 'D:\projects\api-gateway'

# 永久写入当前用户环境变量（重新打开 PowerShell 后生效）
[Environment]::SetEnvironmentVariable('TRI_PATH', 'D:\experiments', 'User')
[Environment]::SetEnvironmentVariable('TRI_GRADUATE_PATH', 'D:\projects', 'User')
```

---

## PowerShell 自动化与脚本

`tri list` 输出标准 PowerShell 对象（包含 `Name`、`Path`、`LastUsed`、`Score` 字段），模块同时导出符合 PowerShell 动名词规范的标准函数：

```powershell
# 原生对象管道查询
tri list api | Select-Object Name, Score, LastUsed | Format-Table -AutoSize

# 脚本专用严格跳转与静默删除
tri cd api-gateway-bench -NonInteractive
tri rm api-gateway-bench -Force

# 导出的标准 PowerShell 函数（接收完整精确目录名）
$p   = New-TriProject    -Name 'demo' -Path 'D:\experiments'                 # 返回 DirectoryInfo，不切换当前目录
Get-TriProject           -Query 'demo' -Path 'D:\experiments'
Enter-TriProject         -Name $p.Name -Path 'D:\experiments'
$r   = Rename-TriProject -Name $p.Name -NewName 'demo-v2' -Path 'D:\experiments'
Move-TriProject          -Name $r.Name -Destination 'D:\projects' -Path 'D:\experiments'
Import-TriProject        -SourcePath 'D:\old-lab' -Path 'D:\experiments'
$tmp = New-TriProject    -Name 'scratch' -Path 'D:\experiments'
Remove-TriProject        -Name $tmp.Name -Path 'D:\experiments'              # 支持 -WhatIf 与 -Confirm
```

> **说明：** 底层 `*-TriProject` 函数要求传入精确的目录全名（如 `$p.Name`，即 `2026-12-03-demo`），而 `tri` 命令行入口在其之上增加了去日期 slug 与无歧义模糊解析。

**无歧义解析规则：** `tri cd <name> -NonInteractive`、`tri delete`、`tri rename` 与 `tri graduate` 共用同一套解析逻辑：优先匹配唯一的完整目录名或去掉日期前缀后的 slug（支持空白归一化为 `-`），其次回退到唯一模糊匹配；若匹配多个或无匹配则抛出明确错误，绝不盲猜。

---

## 架构、性能与安全保障

以下基准测试数据实测于 Windows（通过 `.\install.ps1` 安装预编译 DLL）：

| 指标 | 实测结果 | 说明 |
| --- | --- | --- |
| **冷启动 — PowerShell 7.6 (`pwsh`)** | **184 ms** | 预编译 DLL 缓存前为 838 ms |
| **冷启动 — Windows PowerShell 5.1** | **117 ms** | 预编译 DLL 缓存前为 203 ms |
| **热调用（同终端会话后续调用）** | **~0 ms** | 类型已加载在当前运行时上下文中 |
| **5,000 目录端到端（`LoadItems + Rank`）** | **13–17 ms** | 仅枚举根目录直接子项，不递归扫盘 |
| **5,000 目录纯模糊排序（`Rank`）** | **3–4 ms** | 复用工作缓冲区 + 最优 DP 子序列剪枝 |
| **自动化测试套件** | **100% 通过（PS 5.1 & 7）** | 全部自动化测试同时在 Windows PowerShell 5.1 与 PowerShell 7 通过 |

<details>
<summary><strong>引擎与元数据存储架构</strong></summary>

- **模块化 C# 引擎（`Tri/Engine/*.cs`，命名空间 `TriV2`）：** 拆分为 6 个职责清晰的独立源码文件 —— `Models.cs`、`FileSystem.cs`、`FuzzyRanker.cs`、`ProjectValidator.cs`、`AnsiRenderer.cs` 与 `Picker.cs` —— 共同编译为按运行时区分的预编译 DLL（`bin\Tri.Engine.<runtime><major>.<hash>.dll`，其中 `<runtime>` 为 `netcore` 或 `netfx`，`<hash>` 为所有 `Tri/Engine/*.cs` 合并 SHA-256 摘要的前 12 位十六进制字符）。未安装直接 `Import-Module` 时会自动缓存到 `%LOCALAPPDATA%\Tri\cache`，若缓存目录不可写则平滑回退到内存 `Add-Type` 编译。无需安装 .NET SDK。
- **单一事实源校验（`ProjectValidator`）：** 目录命名规则、`+ Create` 显示条件、重命名目标规范化与毕业路径校验统一收敛在 `TriV2.ProjectValidator`，确保 TUI 与 PowerShell CLI 行为完全一致。
- **非贪心 DP 模糊评分引擎（`TriV2.Engine.Rank`）：** 将空白规范化为 `-`，同时对完整目录名与去日期前缀后的 slug 评分取较高值，使用带前后界剪枝的精确动态规划奖励行首匹配（`+3.5`）、词边界匹配（`+2.5`）、连续匹配（`+4.5`）、紧凑间距与精确匹配（`+1000`），并叠加时间衰减权重（`4 / sqrt(hours + 1)`）。
- **原子化访问记录（`.tri.json`）：** 最近使用时间独立保存在 `<root>\.tri.json`，不篡改项目目录本身的时间戳。写入时通过独占文件锁 `.tri.lock` + 临时文件 + `File.Replace` 原子替换，并通过高速单次扫描 `FindStaleVisitKeys` 自动清理已删除目录的陈旧记录。

</details>

<details>
<summary><strong>Windows 安全与文件系统防护机制</strong></summary>

- **零 `eval` / `Invoke-Expression`：** `tri` 作为原生 PowerShell 函数直接运行在当前会话中，不拼装 Shell 代码求值；剩余参数通过 `PositionalBinding=$false` 原样捕获，调用外部 `git` 时始终使用 `--` 隔离用户输入。
- **字面量路径处理：** 全程使用 `-LiteralPath` 与 `[WildcardPattern]::Escape(...)`，完整兼容含 `[方括号]`、空格、单引号及中文/Unicode 的路径。
- **安全递归删除（`DeleteDirectorySafe`）：** 采用迭代式自底向上栈遍历（避免深层 `node_modules` 触发栈溢出），自动清除 `ReadOnly` 属性，并对根目录及每个嵌套子目录检查 `FileAttributes.ReparsePoint` —— 遇到符号链接或 Junction 时仅移除链接本身，绝不穿透删除目标目录。
- **跨卷安全移动（`MoveDirectorySafe`）：** 同卷采用原子 `Directory.Move`；跨卷时逐文件复制并显式拒绝包含符号链接/Junction 的目录（出错自动回滚清理半成品目标），确认复制完成后再安全删除源目录。
- **Windows 命名规则校验：** 拒绝 Windows 保留设备名（`CON`、`PRN`、`AUX`、`NUL`、`COM1–9`、`LPT1–9`）、非法文件名字符、末尾点号/空格、保留名称 `.tri` / `.tri.*` 以及去日期后超过 120 字符（总长超过 255 字符）的名称；支持 NTFS 上仅修改大小写的两步临时目录安全重命名。
- **路径长度说明（PS 5.1 与 PS 7）：** Windows PowerShell 5.1 基于 .NET Framework 4.x，在深层目录路径下仍受限于系统 260 字符 `MAX_PATH` 上限；PowerShell 7 在系统启用长路径支持后可原生处理更长路径。

</details>

---

## 开发测试、卸载与致谢

### 运行自动化测试

```powershell
pwsh -NoProfile -File .\tests\run.ps1
powershell -NoProfile -File .\tests\run.ps1
```

全部自动化测试均在独立临时目录中使用本地 Git 仓库运行（不依赖外网），执行完毕自动清理测试目录 —— 同时在 Windows PowerShell 5.1 与 PowerShell 7 双端验证通过。

### 卸载

关闭所有已加载 `Tri` 的 PowerShell 窗口，删除模块安装目录（以及可选的 DLL 缓存）即可：

```powershell
$docs = [Environment]::GetFolderPath('MyDocuments')
Remove-Item -LiteralPath (Join-Path $docs 'PowerShell\Modules\Tri') -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath (Join-Path $docs 'WindowsPowerShell\Modules\Tri') -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath "$env:LOCALAPPDATA\Tri\cache" -Recurse -Force -ErrorAction SilentlyContinue
```

你的实验项目目录与 `.tri.json` 独立存放，卸载不会影响任何项目数据。

### 许可证与致谢

本项目基于 [MIT 许可证](LICENSE) 发布。

衷心感谢 **Tobias Lütke（[@tobi](https://github.com/tobi)）** 创作并开源了 [`tobi/try`](https://github.com/tobi/try)。非常喜欢原版的设计理念与交互体验，才有了这份 Windows / PowerShell 原生版本；`Tri/Engine/FuzzyRanker.cs` 中的模糊评分思路亦参考自上游 `lib/fuzzy.rb`，原作者版权声明与 MIT 许可全文完整保留于 [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)。
