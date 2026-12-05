# Agent Activity

<kbd>v0.6.0</kbd> · [版本记录](CHANGELOG.md)

[English](README.md) · [通用事件协议](PROTOCOL.md) · [MIT 许可证](LICENSE)

平常怎样启动 Codex、Claude Code 和 Gemini，现在就怎样启动。只要工具把活动写入本机日志，菜单栏里的 Agent Activity 就会弹出一块玻璃浮窗。你可以继续在原窗口打字。

![双卡实况：左边在测潮汐图，右边在写野外笔记](docs/images/running.png)

## 怎么看

卡片从上到下显示模型、耗时、任务标题、近期动作和累计 Token。子代理挂在父任务内，悬停 Token 可看父子分项。有本地图像时会显示缩略图，高推理强度会显示粒子波。动作区可以独立滚动，拖动顶部移动窗口，右下角可以调整大小；放不下的卡片可用箭头翻页。界面支持英文、简体中文、繁体中文，并跟随系统的减少动态效果、降低透明度和增强对比度设置。

| 子代理 | 三分钟无事件 | 八分钟无事件 |
|---|---|---|
| ![父卡中的子代理](docs/images/children.png) | ![黄色提醒](docs/images/warning.png) | ![红色提醒](docs/images/critical.png) |

| 失败 | 结束总结 |
|---|---|
| ![卡片内的失败原因](docs/images/failure.png) | ![完成数和倒计时](docs/images/summary.png) |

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

点菜单栏的波形图标，可手动显示或收起浮窗、暂停自动弹出、逐项关闭来源、选择登录时启动。默认启用三家工具和通用协议，登录时启动默认关闭。手动收起后，新一轮活动可以再次弹窗。要完全停止监听，选「退出」。

| 来源 | 查找位置 | 默认行为 |
|---|---|---|
| Codex CLI | `~/.codex/sessions/` 的按日期分层的 rollout 日志 | 显示活跃任务、动作和已报告的 Token，识别派生会话。 |
| Claude Code | `~/.claude/projects/<项目>/` 的会话和同一会话的 `subagents/` 目录 | 默认出现工具调用或子代理才显示，避免每次普通聊天都弹窗。可在菜单中切换。 |
| Gemini CLI / Antigravity | Gemini 的 `~/.gemini/tmp/<项目>/chats/`；Antigravity 的 `~/.gemini/antigravity-cli/brain/` 或 `antigravity/brain/` | 两种格式共用 Gemini 开关。Gemini CLI 的纯文字回复视为一轮结束。 |
| 其他工具 | `~/.agent-activity/live/` | 按协议写入索引和事件即可显示。[接入说明](PROTOCOL.md) |

目录可分别用 `CODEX_HOME`、`CLAUDE_CONFIG_DIR`、`ACTIVITY_GEMINI_HOME`、`AGENT_ACTIVITY_LIVE_DIR` 指定。变量要传给 App 自身，Finder 启动的程序通常不会继承终端里的设置。直接启动程序并指定目录的命令见英文 README。

三分钟无新事件标黄，八分钟标红，十五分钟仍无事件归为「静默」。所有任务结束或静默后，浮窗显示五秒总结再收起，菜单栏继续监听。

## 锁定与置顶

鼠标移入浮窗，点击右上角的锁，点击、滚动和拖动就会穿透到背后的窗口。要解锁，可在浮窗上停约半秒再点小锁徽章，在任意 App 按 **Control–Option–J（⌃⌥J）**，或从菜单栏选择「解锁浮窗」。解锁状态下，右键浮窗也能打开同一份菜单。

「置顶」默认开启。关闭后，其他普通窗口可以盖住浮窗，派新单自动显示仍保留原来的键盘焦点。锁定与置顶各自记忆，重开时沿用。

## 隐私与常见问题

**浮窗锁住或被盖住了怎么办？** 从菜单栏的波形图标选择「解锁浮窗」，需要时再选「显示实况」。若其他 App 占用 ⌃⌥J，仍可用菜单或悬停徽章解锁。「关于 Agent Activity」中可查看当前版本。

App 只读本机日志和图像，运行时没有网络访问，不需要登录、API 密钥或录屏权限。窗口尺寸和菜单偏好保存在本机。共享屏幕时，对方可能看到任务标题、工具参数或截图，可用菜单收起浮窗。

缩略图默认只从来源目录和临时目录读取。若想显示项目目录里的截图，可在菜单开启「读取项目目录中的缩略图」；macOS 可能会询问该目录的访问权限。

**为什么浮窗没出来？** 确认来源已勾选并启动一个会写日志的新任务。纯文字 Claude 聊天需要关闭「仅显示使用工具的 Claude 会话」。没有原生日志的工具可以接通用协议。

**Token 显示横线是什么意思？** 日志还没提供用量。部分子任务缺失用量或超大日志只解析了部分内容时，分项提示会注明。各家统计口径不同。

**能先用假任务试试吗？** 在专用目录运行 `python3 Tests/demo.py sample-feed running`，按英文 README 的示例把 App 指向这个目录。把最后一项换成 `children`、`warning`、`critical`、`failure` 或 `summary` 即可预览其他状态。

**怎么卸载？** 如果开了登录启动，先在菜单关掉，然后退出，再把 Agent Activity.app 移到废纸篓。原始会话日志仍由各 CLI 管理。
