# Agent Activity

<kbd>v0.6.0</kbd> · [版本记录](CHANGELOG.md)

[English](README.md) · [通用事件协议](PROTOCOL.md) · [MIT 许可证](LICENSE)

平常怎样启动 Codex、Claude Code 和 Gemini，现在就怎样启动。只要工具把活动写入本机日志，Agent Activity 就在菜单栏里安静记录。想看时自己打开玻璃浮窗，也可以设成有新任务时自动弹出。两种方式都不抢键盘焦点。

![Codex、Claude 和 Gemini 三家任务同屏](docs/images/readme-hero-zh.png)

## 怎么看

[查看 Retina 原图](docs/images/running-zh.png) · [同一场景的深色海图](docs/images/running-night-zh.png)

卡片从上到下显示模型、耗时、任务标题、近期动作和累计 Token。子代理挂在父任务内，悬停 Token 可看父子分项。父任务结束后，只要还有子任务运行，父卡就继续计时。整组结束时停表并开始总结倒计时。可按需显示缩略图，推理档位照日志显示为 Low、Medium、High、xHigh、Max 或 Ultra，日志没写就不显示。xHigh 及以上才有粒子波。动作区可以独立滚动，拖动顶部移动窗口，右下角可以调整大小；放不下的卡片可用箭头翻页。界面支持英文、简体中文、繁体中文，并跟随系统的减少动态效果、降低透明度和增强对比度设置。

| 子代理 | 三分钟无事件 | 八分钟无事件 |
|---|---|---|
| ![父卡中的子代理](docs/images/children-zh.png) | ![黄色提醒](docs/images/warning-zh.png) | ![红色提醒](docs/images/critical-zh.png) |

| 失败 | 结束总结 |
|---|---|
| ![卡片内的失败原因](docs/images/failure-zh.png) | ![完成数和倒计时](docs/images/summary-zh.png) |

配图全部来自手写的虚构样例。

## 构建与安装

需要 **macOS 26 或以上**（使用系统的原生玻璃控件）以及带 macOS 26 或更新 SDK 的 Xcode 或 Command Line Tools。在仓库目录运行：

```sh
./build.sh
./test.sh
mkdir -p "$HOME/Applications"
ditto --norsrc --noextattr "build/Agent Activity.app" "$HOME/Applications/Agent Activity.app"
open -g "$HOME/Applications/Agent Activity.app"
```

构建脚本使用本机临时签名（ad-hoc signature）。本项目未做 Apple 公证。首次被 Gatekeeper 拦截时，先核对源码和构建来源；确认可信后，在「系统设置 → 隐私与安全性」点「仍要打开」，再确认打开。[Apple 操作说明](https://support.apple.com/en-us/102445)

## 菜单栏和数据源

点**刘海右侧菜单栏里的波形图标**打开设置。边调边看浮窗变化，下次打开仍沿用你的选择。

| 外观 | 行为 | 来源 |
|---|---|---|
| 玻璃深浅、正文字号、显示缩略图、缩略图大小、动作条数、粒子波、界面语言 | 无新动作的黄／红告警、总结停留时间、有新任务时自动弹出、置顶、锁定 | 四个来源、仅显示使用工具的 Claude 会话、读取项目缩略图、登录时启动 |

空闲时点**预览浮窗**可看两笔本地示例。示例运行 20 秒，再按你设定的时间显示总结；有真任务就切换到真实况，之后浮窗一直留到你关掉。**恢复默认**重设显示和监听偏好。窗口位置和 macOS 登录项单独管理。底部 **…** 提供显示、收起、关于和退出。右键波形图标可打开快捷菜单；在该菜单选「设置」后，可用 Tab、方向键、空格和 Esc 操作。

![菜单栏真实图标下的外观设置](docs/images/settings-zh.png)

「行为」页可以调整黄红告警、总结停留、自动弹出、置顶与锁定：

![行为页中的告警时间与浮窗控制](docs/images/settings-behavior-zh.png)

| 来源 | 查找位置 | 默认行为 |
|---|---|---|
| Codex CLI | `~/.codex/sessions/` 的按日期分层的 rollout 日志 | 显示活跃任务、动作和已报告的 Token，识别派生会话。 |
| Claude Code | `~/.claude/projects/<项目>/` 的会话和同一会话的 `subagents/` 目录 | 默认出现工具调用或子代理才显示，避免每次普通聊天都弹窗。可在菜单中切换。 |
| Gemini CLI / Antigravity | Gemini 的 `~/.gemini/tmp/<项目>/chats/`；Antigravity 的 `~/.gemini/antigravity-cli/brain/` 或 `antigravity/brain/` | 两种格式共用 Gemini 开关。Gemini CLI 的纯文字回复视为一轮结束。 |
| 其他工具 | `~/.agent-activity/live/` | 按协议写入索引和事件即可显示。[接入说明](PROTOCOL.md) |

目录可分别用 `CODEX_HOME`、`CLAUDE_CONFIG_DIR`、`ACTIVITY_GEMINI_HOME`、`AGENT_ACTIVITY_LIVE_DIR` 指定。变量要传给 App 自身，Finder 启动的程序通常不会继承终端里的设置。直接启动程序并指定目录的命令见英文 README。

默认三分钟无新事件标黄，八分钟标红，十五分钟仍无事件归为「静默」。所有任务结束或静默后，浮窗显示五秒总结，自动弹出的浮窗随后收起，菜单栏继续监听。黄色可设 1–12 分钟，红色可设 2–14 分钟，两者始终至少相差一分钟。

启动后只出现菜单栏图标。「有新任务时自动弹出」默认关闭，菜单和「设置 → 行为」里是同一个开关。打开后，新任务会弹出浮窗，总结结束自动收起。你手动关掉后，当前这批任务全部结束前不会再弹。用「显示实况」自己打开的浮窗会一直留到你关掉。退出后，只有你自己打开，或开了「登录时启动」，它才会再次运行。

## 锁定与置顶

鼠标移入浮窗，点击右上角的锁，点击、滚动和拖动就会穿透到背后的窗口。要解锁，可在浮窗上停约半秒再点小锁徽章，在任意 App 按 **Control–Option–J（⌃⌥J）**，或从菜单栏选择「解锁浮窗」。解锁状态下，右键浮窗也能打开同一份菜单。

[查看独立解锁徽章的实拍](docs/images/locked-zh.png)

[查看真实点击穿过锁定浮窗的实拍](docs/images/click-through-zh.png)

「置顶」默认开启。关闭后，其他普通窗口可以盖住浮窗，派新单自动显示仍保留原来的键盘焦点。无论是否置顶，浮窗、解锁徽章和设置面板都会出现在每个普通桌面，不进入其他 App 的全屏空间。在全屏空间里点波形图标，打开的是快捷菜单。锁定与置顶各自记忆，重开时沿用。

## 隐私与常见问题

**浮窗锁住或被盖住了怎么办？** 打开「设置 → 行为」，关闭「锁定浮窗」；需要时再从底部「…」选择「显示实况」。若其他 App 占用 ⌃⌥J，仍可用菜单或悬停徽章解锁。「关于 Agent Activity」中可查看当前版本。

App 只读本机日志，开启缩略图后才读取图像，运行时没有网络访问，不需要登录、API 密钥或录屏权限。窗口尺寸和菜单偏好保存在本机。共享屏幕时，对方可能看到任务标题、工具参数或截图，可用菜单收起浮窗。

「显示缩略图」默认关闭，旧版升级和恢复默认后也关闭。关闭时文字区占满卡片宽度，应用不检查、读取或解码图片文件，包括协议缩略图。在「设置 → 外观」或菜单中开启后立即生效，重启保留选择。开启后才显示大小和项目目录选项，默认只从来源目录和临时目录读取。若想显示项目目录里的截图，可在菜单开启「读取项目目录中的缩略图」；macOS 可能会询问该目录的访问权限。

**为什么浮窗没出来？** 确认来源已勾选并启动一个会写日志的新任务。纯文字 Claude 聊天需要关闭「仅显示使用工具的 Claude 会话」。没有原生日志的工具可以接通用协议。

**Token 显示横线是什么意思？** 日志还没提供用量。部分子任务缺失用量或超大日志只解析了部分内容时，分项提示会注明。各家统计口径不同。

**能先用假任务试试吗？** 点设置里的「预览浮窗」就能体验。也可在专用目录运行 `python3 Tests/demo.py sample-feed running`，按英文 README 的示例把 App 指向这个目录。把最后一项换成 `children`、`warning`、`critical`、`failure` 或 `summary` 即可预览其他状态。

**怎么卸载？** 如果开了登录启动，先在菜单关掉，然后退出，再把 Agent Activity.app 移到废纸篓。原始会话日志仍由各 CLI 管理。
