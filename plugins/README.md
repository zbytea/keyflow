# Keyflow for Codex

在 macOS 上边聊边看代码改动。插件自带原生小窗，无需安装或启动 Keyflow.app。

![Keyflow 按钮](button.png)

## 使用

1. 在 Codex 聊天窗口右上方点绿色 **Keyflow** 按钮。浮窗默认跟随当前本地会话。你可以继续输入消息，拖动按钮或小窗调整位置，拖右下角调整大小。
2. 顶部出现 **Watching** 后，保存代码就能看到逐字回放。等待时点 **Play demo** 可预览 NumPy 示例。真实改动会优先播放。
3. 用左下角的文件夹菜单固定某个本地项目，点顶部 **Codex** 恢复跟随。切换项目会重置历史。插件没能识别到当前会话时，请核对标题中的项目名，或从菜单手动选择。
4. 点 **History** 回放文件，点圆圈里的对勾跳过积压的改动。倍速支持 0.5×、1×、2× 和 4×。
5. 点 **×** 停止监听、清空本次回放并收回按钮。右键点按钮可隐藏到下次启动。切换到其他应用会隐藏小窗，已选的项目仍在监听，回到 Codex 时恢复显示。

![Keyflow 浮窗示例](floating.png)

### 其他打开方式

- [左侧主导航](https://developers.openai.com/plugins/build/extensions)会打开独立页面。在 **更多 → Keyflow** 中点 **Open floating window**，再选回原聊天。也可以直接点项目名打开固定项目的小窗。若客户端在 Keyflow 旁提供快捷按钮，也可用它直接打开浮窗。
- 输入 `$keyflow` 可调出[对话卡片](https://developers.openai.com/plugins/build/chatgpt-ui)。点 **Floating window** 打开小窗，点 **Open here** 在卡片内看。若当前会话的标签页菜单列出 Keyflow，还可以直接使用会话面板。入口是否显示取决于客户端。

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

- 桌面版加载本地插件时，stdio 服务会按 Codex 进程启动一个共享的 `KeyflowFloat` 辅助进程。它没有 Dock 图标或登录项，随该 Codex 进程退出。它读取前台窗口的应用、编号和位置以便放置按钮，不读取屏幕图像。按钮收起时不扫描项目。
- 打开小窗后，自动模式通过只读查询本机 `$CODEX_HOME`（默认 `~/.codex`）中的 `.codex-global-state.sqlite` 和 `state_5.sqlite`，查找当前路由、会话工作目录和项目路径。此格式可能随 Codex 版本变化。无法定位新目录时保持当前选择，首次打开时等候选择。无需读取对话正文或命令输出。
- 小窗一次监听一个目录，最多保留 64 条历史。它复用 App 的文件监听、差异计算和代码绘制组件，无法区分 AI 保存与手动保存。显示的改动只留在内存里。插件不安装全局键盘钩子，不监听网络端口。
- 内嵌卡片与会话面板各有独立的监听器，宿主移除面板或心跳中断约 8 至 9 秒就会停止。它们通过本机 MCP 工具的 `_meta` 接收改动。原生浮窗直接在本地绘制，不依赖卡片心跳，在切回对话时继续工作。

## 测试

运行 `./plugins/tests/floating.sh` 用临时项目验证原生浮窗、保存回放、收起和资源释放。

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
