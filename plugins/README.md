# Keyflow for Codex

在本地 Codex 对话里按需打开逐字回放。插件和 macOS 浮窗可以分别使用，插件不会启动或关闭 Keyflow.app。

![Keyflow 插件示例](preview.png)

## 使用

1. 先在 Codex 左侧的 **更多** 中找 **Keyflow**。如果客户端提供 **自定义侧边栏**，可将它固定在左栏。打开后点项目开始监听，支持按名称或路径搜索。新加项目后点 **Refresh**。仅打开列表或点 **Play demo** 不会监听目录。
2. 出现 **Watching** 后，保存代码就能看到逐字回放。等待时点 **Play demo** 可预览 NumPy 示例，真实改动会优先播放。
3. 点 **History** 选择最近的保存记录。点击 **Mark all as read** 跳过当前这批连播。播放速度可选 0.5×、1×、2×、4×。
4. 关闭标签页或点播放器的 **×** 停止监听并清空本次回放。左栏版会返回项目列表。如果宿主通知插件标签页已隐藏，插件会暂停监听并丢弃历史，切回可见时恢复。手动关闭后不会自行打开。

Keyflow 同时注册了[主导航和会话面板](https://developers.openai.com/plugins/build/extensions)。主导航打开独立页面。如果当前客户端的会话标签页菜单也列出了 Keyflow，可从那里打开右侧面板，直接监听会话工作目录。菜单位置、是否显示以及能否固定由客户端决定。

旧版入口也保留了。在输入框输入 `$keyflow` 并选择 Keyflow 技能，可调出[对话卡片](https://developers.openai.com/plugins/build/chatgpt-ui)。卡片需要点击 **Open** 才会监听，单独播放演示不会读取文件。仅有文本输出的客户端无法显示播放器。

## 本地安装

需要 macOS 13 或以上、Xcode Command Line Tools 和支持本地插件的 Codex CLI。双击本目录的 `install.command`，或在仓库根目录运行以下命令。

```sh
./plugins/install.command
```

安装器编译本地 Swift 组件并注册个人插件源 `keyflow-local`。升级后已打开的会话可能仍使用旧版服务。如果客户端未刷新，可重新启动一次。请保留仓库内的 `.build/keyflow-market/`，移动仓库后需移除旧插件源再安装。无需 Python、Node 或外部服务即可运行。

只构建可以运行 `./plugins/build.sh`。卸载开发版使用以下命令，不影响原版 App。

```sh
codex plugin remove keyflow@keyflow-local
codex plugin marketplace remove keyflow-local
```

## 数据与生命周期

- 主导航的项目选择页按需以只读方式查询 `$CODEX_HOME/state_5.sqlite`（默认位于 `~/.codex`）的 `projects`、`project_roots` 两张表。只读取项目名和路径，不读取聊天记录。该本地格式可能随 Codex 更新变化，读取失败时展示空列表，不自动监听其他目录。

- Codex 可以先启动轻量的本地 stdio 服务。插件不安装全局钩子，不监听网络端口。只有打开面板时才创建 macOS 文件监听器。点 × 后释放监听器，宿主异常卸载卡片或停止发消息约 8 至 9 秒后也会停止监听。重开时以当前文件为基线。
- 每个面板单独绑定一个本地目录，最多同时监听三个目录。插件会捕获该目录下所有符合条件的保存，无法判断是用户还是 AI 写入。监听和差异计算共用原版的 Watcher 和 Patch，保留最近 64 条回放，特别大的预览会截断。插件不采集终端日志。
- 差异内容通过本机 MCP 工具结果的 `_meta` 传给宿主里的卡片，普通工具文本仅返回状态。插件不向外部站点传输文件，不持久化回放。仅在信任的项目和客户端中开启，注意屏幕共享时的代码内容。
- 本地卡片由 Codex 的工具会话提供。原会话失效或长时间未使用时，可在当前对话重新调用 Keyflow。

## 测试

在仓库根目录用临时 Codex 配置验证插件加载、技能发现、界面资源和工具调用。测试不发送用户提示词。

```sh
mkdir -p .build/plugin-home
CODEX_HOME="$PWD/.build/plugin-home" ./plugins/install.command
CODEX_HOME="$PWD/.build/plugin-home" node plugins/tests/host.mjs
```

浏览器测试需要能使用 FSEvents 的 macOS 环境、Node 和 Chromium。使用本地 Chromium 时可设置 `KEYFLOW_TEST_BROWSER` 指向可执行文件。

```sh
npm install --prefix .build/browser-test playwright-core@1.62.1
.build/browser-test/node_modules/.bin/playwright-core install chromium
node plugins/tests/player.mjs
```

浏览器测试用本地 iframe 模拟宿主消息，连接真实 Swift 进程，验证逐字动画、保存、49 条批量已读、重开和超时释放。它不模拟用户账号下的 Codex 桌面界面。
