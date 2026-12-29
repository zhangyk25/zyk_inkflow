# InkFlow 新增模块架构

本文只描述本次二次开发新增 / 改动的部分；上游 DrawBook 的手写内核、PDF 渲染、AI 功能请参考源码本身。

## 1. 模块总览

```
LibraryView (SwiftUI)
 ├─ ImportCenter (ObservableObject, @MainActor)
 │    └─ 路由：ImportHubView（UI）/ onOpenURL / 文件选择器 / 拖拽 / 粘贴板
 │         ├─ NotebookStore.importPDF / importBackup     （上游）
 │         ├─ ImportCenter.writeImageAsPDF               （图片 → 单页 PDF）
 │         └─ OfficeConversion.convertToPDF              （Office/WPS → PDF）
 │               ├─ DOCXPreviewPDFSession (WebKit)       （docx 富文本 → PDF）
 │               ├─ OfficeZIPReader + XML 解析器          （docx 文本 / xlsx / pptx）
 │               └─ writeTextPDF (CoreText)              （文本 → 分页 PDF）
 │
 ├─ HabitEngine.shared (ObservableObject, @MainActor, 单例)
 │    ├─ HabitEvent[]  → Application Support/InkFlow/habit-events.json
 │    ├─ HabitProfile  （指数衰减统计）
 │    └─ HabitInsight  （可采纳建议）
 │         └─ HabitCenterView / HabitSuggestionCard（UI）
 │
 └─ ToolControls（上游）
      ├─ 埋点：select(_:) → .toolSelected；pageColor.set → .colorChanged
      └─ onReceive(.inkflowToolSettingsChanged) → preferences.reload()
```

## 2. 导入中心

### 入口

| 入口 | Origin | 代码 |
| --- | --- | --- |
| `onOpenURL`（微信「用其他应用打开」/ 分享 / AirDrop） | `shareSheet`（路径含 `/Inbox/`）否则 `files` | `LibraryView.importIncoming` |
| `ImportHubView` 内 `.fileImporter` | `files` | `ImportHubView` |
| 「粘贴剪贴板」 | `pasteboard` | `ImportCenter.importFromPasteboard` |
| 拖拽（可继续接入 `.onDrop`） | `dragDrop` | 预留 |

为了让 InkFlow 出现在微信的「用其他应用打开」列表里，`Info.plist` 的 `CFBundleDocumentTypes` 增加了
一条 `LSItemContentTypes`（`public.data`、`public.content`、`public.image`、Office 的 UTI 等），
并保留 `LSSupportsOpeningDocumentsInPlace = true`。

### 文件路由表

| 扩展名 | 处理 | 输出 |
| --- | --- | --- |
| `.pdf` | `store.importPDF` | 每页一张背景 |
| `.papernest` | `store.importBackup` | 可编辑笔记本 |
| png / jpg / jpeg / heic / heif / webp / gif / bmp / tiff | `writeImageAsPDF` → `importPDF` | 单页 PDF（长边 ≤ 1400pt） |
| docx / wps（ZIP） | `DOCXPreviewPDFSession` 富文本 → 失败降级为文本抽取 | 多页 PDF |
| xlsx / et | `sharedStrings` + `sheetN.xml` 解析 → 文本表 | 每个工作表一页 |
| pptx / dps | `slideN.xml` 的 `<a:t>` 文本 | 每张幻灯片一页 |
| txt / md / markdown | 直接读 UTF-8 | CoreText 分页 |
| doc / xls / ppt | 明确报错，提示另存 PDF | — |

转换产物命名规则：临时目录 `InkFlow-Convert-<uuid>/<原文件名>.pdf`，这样 `NotebookStore.importPDF`
会用原文件名作为新笔记本标题。

### 依赖的第三方资源

- `Resources/docx-preview.min.js`（Apache-2.0）与 `Resources/jszip.min.js`（MIT）
  通过 `Bundle.main.url(forResource:withExtension:)` 读取。缺失时自动降级为文本转换。

## 3. 习惯学习引擎

### 事件模型

```swift
struct HabitEvent: Codable {
    var kind: String    // HabitEventKind.rawValue
    var value: String   // brush rawValue / "#RRGGBB" / width / paper / origin / notebook uuid
    var date: Date
}
```

| kind | 触发点 | value |
| --- | --- | --- |
| `toolSelected` | `ToolControls.select(_:)` | `Brush.rawValue` |
| `colorChanged` | `ToolControls.pageColor` setter | `#RRGGBB` |
| `widthChanged` | （保留，当前未埋点） | 宽度字符串 |
| `paperChosen` | 新建笔记本回调 | `PaperStyle.rawValue` |
| `notebookOpened` | `LibraryView.onChange(of: selection)` | notebook UUID |
| `importCompleted` | `LibraryView.importIncoming` | `ImportOrigin.rawValue` |

> 说明：`widthChanged` 与 `sessionStarted` / `undoUsed` 在枚举里预留但暂未埋点，便于后续规则直接使用。

### 统计画像

- 权重 = `exp(-ageDays / 21)`（21 天半衰期）。
- 新事件到来时先按时间差对旧权重做一次指数衰减（懒衰减，`decayProfileIfNeeded`），再累加当前权重；近似 O(1)。
- 首次启动或重置后 `rebuildProfile()` 全量重算。
- 画像字段：`toolWeights` / `colorWeights` / `widthWeights` / `paperWeights` / `importWeights` / `nightWeight` / `dayWeight`。

### 建议规则（`buildInsights`）

| 规则 | 触发条件 | 采纳动作 |
| --- | --- | --- |
| 默认笔 `defaultPen` | 某墨迹笔份额 ≥ 50%，置信度 ≥ 0.35，且与当前默认笔不同 | 写入 `ToolSettings.pen` + 广播 `.inkflowToolSettingsChanged` |
| 默认纸张 `defaultPaper` | 某纸张份额 ≥ 50%，置信度 ≥ 0.40 | 写 `UserDefaults["inkflow.defaultPaper"]`，新建弹窗读取 |
| 优先导入入口 `quickImport` | 某来源份额 ≥ 60%，置信度 ≥ 0.45 | 写 `UserDefaults["inkflow.quickImportOrigin"]` |

- 置信度 = 份额 × min(1, 权重总量 / 经验门槛)。
- 采纳或拒绝都会把 `kind:payload` 记入 `handledInsights`，该条不再出现。
- 节流：`record` 之后 1.5s 才重算建议，避免连续操作时抖动。
- 总开关关闭时 `record` 直接返回（不收集新事件）且 `insights` 清空；重新打开后继续从已有事件学习。
- 高频事件（如拖动取色器）在 1.5 秒内同类型只记一次，避免刷爆事件表。

### 扩展一条新规则

1. 在 `HabitEventKind` 增加事件类型，在交互处调用 `HabitEngine.shared.record(.xxx, value: …)`。
2. `HabitProfile` 增加权重字段（记得在 `apply(_:weight:to:)` 与 `decayProfileIfNeeded` 同步维护）。
3. `buildInsights()` 中生成 `HabitInsight(kind: "yourRule", payload: ...)`，`apply(_:)` 里按 `kind` 实现动作。

## 4. 存储与隐私

| 内容 | 位置 |
| --- | --- |
| 笔记本 / 墨迹 / 页面背景 / 图片 | 上游 `NotebookStore` 的存储目录（不变） |
| 习惯事件 | `Application Support/InkFlow/habit-events.json` |
| 已处理建议 | `UserDefaults["inkflow.handledInsights"]` |
| 习惯开关 | `UserDefaults["inkflow.habitEnabled"]` |
| 默认纸张 / 快速导入入口 | `UserDefaults["inkflow.defaultPaper"]` / `["inkflow.quickImportOrigin"]` |
| 导入历史（最近 24 条） | `UserDefaults["inkflow.importHistory"]` |

全部为本机数据，无网络请求。

## 5. 已知的构建注意点

- 新增的 5 个 Swift 文件与 2 个 JS 资源已通过 `scripts/add_inkflow_files.py` 登记进 `project.pbxproj`
  （PBXBuildFile / PBXFileReference / 分组 / Sources & Resources 阶段）。若再新增文件，直接往脚本的
  `SOURCES` / `RESOURCES` 里加一行（id 递增）并重新运行，脚本对同一 id 幂等。
- `OfficeConversion.swift` 末尾的 `extension DOCXPreviewPDFSession` 读取 JS 资源并调用
  `render(docxData:docxScript:jszipScript:workingDirectoryURL:)`（定义在 `DocxRenderSession.swift`）。
- 仓库在 Windows 上完成，无法运行 `xcodebuild`；如需在本地做无工具链检查，可运行
  `python3 scripts/check_swift_balance.py`（括号平衡）与 `python3 scripts/add_inkflow_files.py`（重复运行无副作用）。
