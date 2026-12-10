# Castor

面向 macOS 原生 `Gemini.app` 的轻量级外挂**任务型对话工作区与快捷调度工具**。

使用纯原生 **Swift 6 + SwiftUI + AppKit + Carbon + SQLite3** 构建，零第三方依赖、零进程注入、无需辅助功能或录屏权限。

---

## 核心特性

### 1. 项目化多目录任务管理
- **先选目录再发起**：每个项目绑定一个或多个本地文件夹，支持点击 `+ 目录` 选择或直接从 Finder 拖入。失效目录会在发起前自动跳过并提示。
- **自动捕获对话 ID**：点击 `+ 任务` 起名并调起 `Gemini.app` 后，发送首条消息即可自动捕获新增的 `ZROBINCONVERSATIONID` 并归档到当前项目。
- **置顶 / 归档与有序列表**：支持置顶、普通、归档三层管理与拖拽排序；项目内对话按最近点击时间自动置顶，并在项目内提供独立「已移除」抽屉与缓存恢复支持。

### 2. 常用对话与快捷新建
- **`+ 常用`**：支持先起名新建对话并自动绑定入区，或直接粘贴 Gemini 网页链接 / DeepLink / 对话 ID 导入；支持右键**原地替换链接 / ID**（长对话重开后不断档）。
- **`+ 新开` / `+ 临时`**：一键直达 `googlegemini://newchat` 与 `googlegemini://newtempchat`（不入账、不污染任务区与常用区），并支持各自绑定独立全局快捷键。
- **快捷键槽位池**：开启后，可将常用对话拖入前排快捷键胶囊槽位，用全局快捷键直达指定会话。

### 3. 桌面悬浮点与自动收起
- 失焦超过设定时间或主窗口被其他窗口遮挡时自动收起为桌面悬浮点（支持图钉固定防收起）。
- 可在设置中自定义悬浮点轻点/悬停动作（快速新建任务 / 打开主窗口 / 关闭）、窗口展开位置、跟随系统/深浅外观、开机自启以及隐藏 Dock 栏图标。

### 4. 零敏感权限设计
- **全局快捷键**：基于 Carbon `RegisterEventHotKey` 实现，无需「辅助功能」或「输入监控」权限。
- **缓存同步**：仅对本地 `ChatInfo2.store` 执行只读 WAL 查询与父目录变更监测，不注入 `Gemini.app`、不读取账号凭据。

---

## 环境要求

- **系统**：macOS 14.0+
- **编译环境**：Swift 6.0+（Xcode 16+ 或对应版本 Command Line Tools，需包含 `swift`、`iconutil`、`codesign`）
- **宿主应用**：已安装官方原生 macOS 版 `Gemini.app`（`com.google.GeminiMacOS`）并登录账号

---

## 编译与安装

```bash
git clone https://github.com/Andreaslinshy/Castor.git
cd Castor
./Scripts/build_app.sh
cp -R build/Castor.app /Applications/
```

运行单元测试：

```bash
swift test
```

---

## 使用说明

- **本地数据文件**：所有项目、常用对话与设置保存在 `~/Library/Application Support/Castor/data.json`。
- **缓存库探测**：默认自动探测 `~/Library/Caches/com.google.GeminiMacOS/Gemini/*/ChatInfo2.store`，未命中时可在「设置 → 数据与同步」中手动指定或使用粘贴链接导入。
- **开机自启**：需将 `Castor.app` 放入 `/Applications/` 后再开启「开机自动启动」。
- **分发说明**：本机按上述脚本编译打包无 Gatekeeper 拦截；若直接运行他人分发且未经 Apple Developer 公证的 `.app`，首次打开前可执行：
  ```bash
  xattr -cr /Applications/Castor.app
  ```
