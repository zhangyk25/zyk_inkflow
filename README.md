# InkFlow · iPad 手写笔记

一个在 iPad 上用 Apple Pencil 手写的笔记与 PDF 批注应用，目标是 Notability / CollaNote 这样的日常主力工具，
并额外做好两件事：

1. **快速导入微信、WPS 文件** —— 微信「用其他应用打开」直接进 InkFlow；WPS / Office 文档离线转成可批注页面。
2. **按使用习惯微调** —— 本地统计你常用什么笔、什么纸、从哪导入，给出可解释、可一键采纳的小调整。

> 本工程基于开源项目 [DrawBook](https://github.com/mrSingh007/DrawBook)（MIT）二次开发，在其完整的
> SwiftUI + PencilKit + PDFKit 手写笔记内核上，新增了「导入中心」与「习惯学习引擎」两个模块，
> 并做了部分中文化的界面接入。原项目及其作者的著作权与 MIT 许可完整保留（见 `LICENSE` 与 `THIRD_PARTY_NOTICES.md`）。

---

## 1. 这一版有什么

| 需求 | 状态 | 说明 / 代码位置 |
| --- | --- | --- |
| 类 Notability 的手写体验 | ✅ 已具备 | PencilKit 原生墨迹（低延迟 / 压感 / 倾斜）、钢笔/荧光笔/铅笔/水彩/蜡笔、防误触、双指缩放、撤销重做、形状、文本框、图片、激光笔。`DrawingCanvas.swift` `ToolControls.swift` |
| PDF 导入与批注 | ✅ 已具备 | PDF 每一页成为可书写背景，导出 PDF / PNG。`NotebookStore.importPDF` `PageRenderer.swift` |
| 笔记库管理 | ✅ 已具备 | 封面、搜索（含手写识别）、备份/恢复（`.papernest` 可编辑备份）。`LibraryView.swift` `NotebookStore.swift` |
| **快速导入微信文件** | ✅ 新增 | 系统「用其他应用打开 / 分享」列表会出现 InkFlow；统一导入中心 + 微信三步指引 + 粘贴板导入。`ImportCenter.swift` `HabitViews.swift` `Info.plist` |
| **WPS / Office 文件导入** | ✅ 新增 | `.docx`（富文本排版渲染）、`.xlsx`/`.et`（逐表成页）、`.pptx`/`.dps`（逐页幻灯片）、`.txt`/`.md`，离线转 PDF 后进入批注。`OfficeConversion.swift` `DocxRenderSession.swift` |
| 图片导入 | ✅ 新增（走导入中心） | PNG/JPG/HEIC… 自动转成单页 PDF，可直接书写。`ImportCenter.writeImageAsPDF` |
| **按使用习惯微调（框架）** | ✅ 第一版框架 | 事件日志 → 衰减画像 → 可解释建议 → 一键采纳；设置面板可见、可关、可清空。`HabitEngine.swift` `HabitViews.swift` |
| 中文界面 | 🟡 大部分 | 笔记库首页、新建笔记本、导入中心、习惯面板、顶部工具栏已中文化；书写编辑器（工具栏/弹窗）与帮助页仍是英文。 |

### 习惯引擎当前会做什么

- 记录事件（全部本地）：选笔、选色、选粗细、选纸张、打开笔记本、导入完成、时段。
- 统计画像：按 21 天半衰期衰减的权重分布（笔、颜色、粗细、纸张、导入方式、夜间占比）。
- 产出**可执行建议**（需要用户点「采纳」，不会静默改设置）：
  - 把最常用的笔设为默认笔 → 写入工具设置，工具栏即时生效；
  - 新建笔记本默认用最常用的纸张；
  - 导入入口默认走你最常用的来源；
- 设置面板（「习惯学习」）：总开关、统计画像、待确认建议、「清空学习记录」。
- 后续可加的规则只需在 `HabitEngine.buildInsights()` 里追加，并在 `apply(_:)` 中实现动作，其余链路已经打通。

---

## 2. 怎么装到 iPad 上

本工程是**原生 iPad 应用源码**，必须编译后安装。两条路：

### A. 没有 Mac（当前主路线）：GitHub 云构建 + Windows 签名

完整的分步操作（含每个按钮点哪里、常见报错）见 **[`docs/INSTALL-NO-MAC.md`](docs/INSTALL-NO-MAC.md)**。四步概览：

1. 把 `inkflow/` 推到 GitHub（git 命令或网页上传）；
2. 仓库 **Actions → ios-build → Run workflow**（填一个自己独有的 bundle_id），等 5–12 分钟；
3. 运行页底部 **Artifacts** 下载 `InkFlow-unsigned-ipa`，解压得 `.ipa`；
4. Windows 装好 iTunes 桌面版 + Sideloadly，连 iPad 签名安装 → iPad 上信任证书。

> 免费 Apple ID 签名 7 天有效，到期重新签名即可，笔记数据保留。

### B. 有 Mac（如果你以后借到一台）

```bash
open DrawBook.xcodeproj
```

1. 选择 `DrawBook` target → Signing & Capabilities → 选自己的 Team；
2. 把 Bundle Identifier `com.local.papernest` 改成你自己的唯一标识（例如 `com.yourname.inkflow`）；
3. 在 iPad 上信任开发者：设置 → 通用 → VPN 与设备管理；
4. 运行。细节见 [`docs/INSTALL.md`](docs/INSTALL.md)。

> 要求：iPadOS 17 及以上，仅 iPad（`TARGETED_DEVICE_FAMILY = 2`）；编译需要 Xcode 26+（项目用到了 iOS 26 的 PencilKit 能力，带 `#available` 判断）。

### 没有 Xcode 时怎么自检代码

```bash
python scripts/check_swift_syntax.py     # tree-sitter 真语法树解析（需 pip install tree_sitter tree_sitter_swift）
python scripts/check_swift_balance.py    # 括号/引号平衡
python scripts/add_inkflow_files.py      # 新文件登记进 pbxproj（幂等）
```

---

## 3. 工程结构（新增部分）

```
DrawBook/                         # 应用源码（目录名沿用上游，显示名为 InkFlow）
├── DrawingCanvas.swift           # [上游] PencilKit 手写内核
├── ToolControls.swift            # [上游] 工具栏；已加：选笔/选色埋点、监听设置变更
├── ToolSettings.swift            # [上游] 工具设置；已加：读写默认笔的静态方法
├── LibraryView.swift             # [上游] 笔记库；已加：导入中心入口、习惯卡片、习惯面板入口
├── Info.plist                    # [上游] 已加：显示名 InkFlow、可打开文档类型（public.data 等）
│
├── ImportCenter.swift            # ★ 新增：导入总管（路由 / 图片转 PDF / 来源识别 / 历史记录）
├── OfficeConversion.swift        # ★ 新增：WPS/Office 文档离线解析与转 PDF
├── DocxRenderSession.swift       # ★ 新增：docx 富文本排版渲染（WebKit + docx-preview）
├── Resources/docx-preview.min.js # ★ 新增：docx 渲染引擎（Apache-2.0，许可见 Resources/）
├── Resources/jszip.min.js        # ★ 新增：ZIP 读取（MIT，许可见 Resources/）
│
├── HabitEngine.swift             # ★ 新增：习惯事件、衰减画像、建议生成与执行
└── HabitViews.swift              # ★ 新增：建议卡片 / 习惯面板 / 导入中心界面

scripts/
├── add_inkflow_files.py          # ★ 新增：把新文件登记进手写的 project.pbxproj
└── check_swift_balance.py        # ★ 新增：无 Xcode 环境下的括号平衡静态检查

docs/
├── INSTALL.md                    # ★ 新增：安装与签名
└── ARCHITECTURE-INFLOW.md        # ★ 新增：新增模块的架构、数据与扩展点
```

---

## 4. 导入一条文档的流程

```
微信「用其他应用打开」/ 文件选择器 / 拖拽 / 粘贴板
        │  (URL)
        ▼
ImportCenter.importFiles ──► 按扩展名路由
        ├─ .pdf            → NotebookStore.importPDF（每页一张底图）
        ├─ .papernest      → NotebookStore.importBackup（可编辑备份）
        ├─ 图片            → 单页 PDF → importPDF
        ├─ docx/wps        → docx-preview 排版渲染 → PDF → importPDF
        ├─ xlsx/et         → sharedStrings + sheet 解析 → CoreText 排版 → PDF
        ├─ pptx/dps        → slide XML 文本 → 每页一张 → PDF
        ├─ txt/md          → CoreText 排版 → PDF
        └─ 旧版 doc/xls/ppt→ 明确提示「请先另存为 PDF」
```

转换结果以原文件名命名，`importPDF` 后自动成为笔记本标题。导入历史保存在本机 `UserDefaults`。

## 5. 习惯引擎的数据流

```
交互（选笔/选色/选纸/导入/打开…）
   │ HabitEngine.record(.toolSelected, value: "marker")
   ▼
Application Support/InkFlow/habit-events.json   （最多 2 万条，0.8s 防抖落盘）
   │
   ▼
HabitProfile（指数衰减权重，半衰期 21 天）
   │ buildInsights()
   ▼
[HabitInsight]  ── 库首页卡片 / 「习惯学习」面板 ──► 采纳 → apply() 改设置
                                              └─► 拒绝 → 永久隐藏该条
```

---

## 6. 已知限制（如实说明）

- **当前环境没有 macOS / Xcode**：本仓库的 Swift 代码经过人工审阅与括号平衡检查，但没有在真机上编译过。
  第一次在 Xcode（或 GitHub Actions）构建时，若遇到个别编译错误，按提示修正即可；架构与需求实现不受影响。
- `.wps / .et / .dps` 只有在新版 WPS 保存为 ZIP 结构时才能解析；旧版 OLE 二进制会给出明确提示。
- 老式 `.doc / .xls / .ppt` 不解析，提示另存为 PDF。
- 富文本 docx 的排版由 docx-preview 近似还原（字体、分页可能略有差异）。
- 习惯引擎目前是规则 + 统计模型，**没有**机器学习训练；"接入更复杂的模型"的接口已经预留（见架构文档）。
- 界面语言：新增功能为中文；上游既有界面仍为英文。

## 7. 下一步（建议优先级）

1. 在 Mac / CI 上跑通第一次编译，修掉可能的编译告警；
2. 把上游界面文案做一份完整中文化（`Localizable.strings`）；
3. 习惯引擎第 2 期：把「常用笔」排序带进工具栏、夜间自动深色、按时间段自动切换纸张模板；
4. 微信分享扩展（Share Extension）做真正的「一键保存到 InkFlow」，无需跳转；
5. 手写搜索、录音同步（上游已有基础能力可接入）。

---

## 许可证与致谢

- 本工程整体沿用 **MIT License**（见 `LICENSE`，版权归 DrawBook contributors）。
- 新增模块的参考与复用来源列在 `THIRD_PARTY_NOTICES.md`：
  - DrawBook（MIT）—— 手写、PDF、工具条、笔记库内核；
  - Noty（MIT）—— ZIP 读取、DOCX 文本抽取与 WebKit 排版导出思路；
  - docx-preview（Apache-2.0）、JSZip / Pako（MIT）—— 随工程打包的渲染资源。
