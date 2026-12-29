# 安装到 iPad

InkFlow 是原生 iPad 应用，需要签名后安装。下面两条路任选。

> **没有 Mac？** 直接看更详细的一步一步版：[`INSTALL-NO-MAC.md`](INSTALL-NO-MAC.md)（GitHub 云构建 + Windows 上 Sideloadly 签名）。

---

## 方式 A：有一台 Mac + Xcode

1. 安装 Xcode（建议 26 或更新，至少支持 iPadOS 17 SDK）。
2. 双击打开 `DrawBook.xcodeproj`（工程文件名沿用了上游名字，App 显示名是 **InkFlow**）。
3. 选中左侧 `DrawBook` target → `Signing & Capabilities`：
   - 勾选 **Automatically manage signing**；
   - `Team` 选你的 Apple ID（免费个人团队即可，需在 Xcode → Settings → Accounts 里登录）；
   - 把 `Bundle Identifier` 从 `com.local.papernest` 改成你自己的，例如 `com.yourname.inkflow`。
4. iPad 用数据线连接 Mac（首次需在 iPad 上点「信任此电脑」），顶部运行目标选你的 iPad。
5. 按 `⌘R` 运行。首次安装后 iPad 会提示「不受信任的开发者」：
   设置 → 通用 → VPN 与设备管理 → 开发者 App → 信任。
6. 免费 Apple ID 签名的 App 每 7 天过期，重新运行一次即可续期。

> 只跑模拟器不需要签名：选任意 iPad 模拟器直接 `⌘R`。

---

## 方式 B：没有 Mac —— GitHub Actions 云构建

工程自带 `.github/workflows/ios-build.yml`，GitHub 会免费提供 macOS 机器编译，并输出**未签名 IPA**。

1. 在 GitHub 新建一个空仓库（Private 也可以，Actions 对私有仓库有免费额度）。
2. 把 `inkflow/` 目录推上去：

   ```bash
   cd inkflow
   git init
   git add .
   git commit -m "InkFlow v0.1"
   git branch -M main
   git remote add origin https://github.com/<你的账号>/<仓库名>.git
   git push -u origin main
   ```

3. 打开仓库的 **Actions** 页 → 选择 `ios-build` → 点 **Run workflow**（push 也会自动触发）。
4. 等 5–10 分钟，进入这次运行的页面，最下方 **Artifacts** 下载 `InkFlow-unsigned-ipa`，解压得到 `InkFlow-unsigned.ipa`。

### 把未签名 IPA 装到 iPad

需要一台电脑（Windows 也可以）来签名推送，常用工具：

- **Sideloadly**（Windows / macOS，最简单）
  1. 安装并打开 Sideloadly，用数据线连 iPad；
  2. 把 `InkFlow-unsigned.ipa` 拖进窗口，输入你的 Apple ID；
  3. 点 Start，按提示输入密码 / 双重认证验证码；
  4. 安装完成后在 iPad 上信任开发者证书（设置 → 通用 → VPN 与设备管理）。
- **AltStore**（需要在电脑装 AltServer，自签名并每 7 天自动续签）

> 免费 Apple ID 的限制：每 7 天需重新签名；最多同时安装 3 个自签名 App。
> 想长期使用，可以加入 Apple Developer Program（$99/年）或让别人用 TestFlight 分发。

### 如果 CI 构建失败

- 看 Actions 日志中第一条 `error:`，通常是 Xcode 版本或某个 SDK API 差异。
- 日志里如果提示 `requires a development team`，说明命令行里少了 `CODE_SIGNING_ALLOWED=NO`（workflow 已带上）。
- 如果 GitHub 的 `macos-latest` 镜像里 Xcode 版本过旧导致 `reed`/iOS 26 API 不可用，把 workflow 里的
  `runs-on` 改成带新版 Xcode 的镜像，或先用 `xcode-select` 切到已装好的高版本 Xcode。

---

## 首次使用：把微信 / WPS 文件导进来

**从微信导入（三种方式）**

1. 微信里打开文件 → 右上角「…」→「用其他应用打开」→ 选 **InkFlow** → 文件直接变成可批注笔记本；
2. 微信里长按文件 →「存储到“文件”」→ 在 InkFlow 点导入 →「从『文件』选择」；
3. 图片/截图：复制后在 InkFlow 导入面板点「粘贴剪贴板」。

**从 WPS 导入**

- 在 WPS 里导出/另存为 PDF，或保留 `.docx / .xlsx / .pptx`，用上面任一方式送进 InkFlow。
- InkFlow 会离线把 Office 文档转成 PDF 页面：docx 保留排版、xlsx 每个工作表一页、pptx 每张幻灯片一页。
- 老式 `.doc / .xls / .ppt` 与旧版 WPS 私有格式无法离线解析，会提示先另存为 PDF。
