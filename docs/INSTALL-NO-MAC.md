# 没有 Mac：从零把 InkFlow 装到 iPad

全程只需要：**Windows 电脑 + GitHub 账号 + 数据线 + iPad**。不需要 Mac，不需要装 Xcode。

整个流程分四步：**上传代码 → 云构建出 IPA → Windows 上签名安装 → 装好后自检**。

---

## 0. 先准备这些东西

| 东西 | 说明 |
| --- | --- |
| iPad | iPadOS 17 或更高；系统设置里能找到「开发者模式」 |
| 数据线 | 能传数据的线（只能充电的线不行，最好用原装线） |
| Windows 电脑 | Windows 10 / 11 |
| Apple ID | 免费的普通 Apple ID 就行（不用付费开发者账号） |
| GitHub 账号 | 免费账号就行 |
| Sideloadly | https://sideloadly.io —— 在 Windows 上给 IPA 签名并装进 iPad 的工具 |
| iTunes（Apple 官网桌面版） | 或者微软商店的「Apple 设备」App。Sideloadly 需要它带的苹果驱动才能识别 iPad。**注意：微软商店版的 iTunes 不带驱动，要从 apple.com 下载桌面版 iTunes** |

> 免费 Apple ID 的限制：签名的 App **7 天过期**，到期后重新做一次第 3 步的签名即可，**笔记数据不会丢**（同一个 bundle id 覆盖安装）。免费账号同时最多装 3 个自签名 App。

---

## 1. 把 `inkflow` 工程上传到 GitHub（二选一）

### 方式 A：用 git 命令（推荐，最快）

工程目录我已经初始化好 git 并提交完毕（`inkflow/.git` 已存在）。

1. 打开 https://github.com/new ，新建仓库：
   - Repository name 填 `inkflow`；
   - 建议选 **Public（公开）**：公开仓库的 Actions 构建分钟数完全免费；选 Private（私有）也行，但免费额度里 macOS 构建约每月只有 200 分钟；
   - **不要**勾选 "Add a README file" / ".gitignore" / "license"（保持空仓库）；
   - 点 Create repository。
2. 打开「Git Bash」或命令行，进入工程目录并推送（把 `<你的用户名>` 换成你的 GitHub 用户名）：

   ```bash
   cd C:/Users/lenovo/WorkBuddy/2026-12-29-23-23-54/inkflow
   git remote add origin https://github.com/<你的用户名>/inkflow.git
   git push -u origin main
   ```

   第一次 push 会弹出浏览器让你登录 GitHub（Git for Windows 自带的凭据管理器），点授权即可。
   如果提示 `remote origin already exists`，把 `git remote add` 那行换成：

   ```bash
   git remote set-url origin https://github.com/<你的用户名>/inkflow.git
   ```

### 方式 B：完全不用命令行（纯网页）

1. https://github.com/new 新建空仓库 `inkflow`（同上，不要勾任何初始化选项）。
2. 资源管理器打开 `C:\Users\lenovo\WorkBuddy\2026-12-29-23-23-54\inkflow`。
3. 打开「查看 → 显示 → 隐藏的项目」，这样能看到 `.github`、`.gitignore` 文件夹/文件。
4. 在仓库页面点 **Add file → Upload files**，把 `inkflow` 文件夹**里面的**所有内容（`DrawBook`、`DrawBook.xcodeproj`、`DrawBookTests`、`docs`、`scripts`、`.github`、`README.md`、`LICENSE`、`THIRD_PARTY_NOTICES.md`、`.gitignore`）拖进去，等上传完点 **Commit changes**。
   - 不要拖 `.git` 文件夹（它是本机历史，网页也通常不会选中它）。
5. 如果 `.github` 没传上去（网页传不了隐藏文件夹）：
   - 打开 https://github.com/<你的用户名>/inkflow 的 **Actions** 标签页；
   - 点 **set up a workflow yourself**；
   - 用记事本打开本机的 `inkflow\.github\workflows\ios-build.yml`，全选复制，粘贴覆盖编辑器里的内容；
   - 右上角文件名改成 `ios-build.yml`（路径应为 `.github/workflows/ios-build.yml`）；
   - 点 **Commit changes**。

---

## 2. 跑 GitHub Actions，拿未签名 IPA

1. 打开仓库页面 → **Actions** 标签页。第一次会看到提示 "Workflows aren't being run on this repository"，点 **I understand my workflows, go ahead and enable them**。
2. 推送完成后系统会自动跑一次 `ios-build`（用的是默认 bundle_id `com.inkflow.notes`）。要换成你自己独有的 bundle_id，用下面这次手动的结果：
   - 左侧点 **ios-build** → 右上角 **Run workflow** 按钮；
   - 填入 **bundle_id**：改成**你自己独有**的名字，例如 `com.你的英文名.inkflow`（全小写、点分隔）；
   - 点绿色的 **Run workflow**。
   - 这个 bundle id 必须全局没人用过，否则签名时 Sideloadly 会报冲突。默认值 `com.inkflow.notes` 只是占位。
3. 刷新页面，进入这次运行。等 5–12 分钟，四个步骤依次变绿（✔）：
   - `Show toolchain and require iOS SDK 26+`（日志里能看到 Xcode 版本和 `Detected iOS SDK: 26.x`）
   - `Build for device (unsigned Release)`
   - `Package unsigned IPA`（日志里会打印 `Built bundle identifier: com.xxx.inkflow`）
   - `Upload IPA`
4. 运行成功的页面最下方 **Artifacts** 里点 **InkFlow-unsigned-ipa** 下载，得到 `InkFlow-unsigned-ipa.zip`，解压出 **`InkFlow-unsigned.ipa`**。

> **如果变红（失败）**：点开红色那一步，把最后 30 行报错复制下来发给我，我按报错改代码；改完 `git push` 后重新跑一次即可。

---

## 3. 在 Windows 上签名并装进 iPad

### 3.1 iPad 端：打开开发者模式（iOS 16+ 必须）

1. 设置 → **隐私与安全性** → 拉到最下面 → **开发者模式** → 打开开关 → 重启。
2. 重启解锁后会弹窗「是否打开开发者模式」→ 点 **打开** 并输入锁屏密码。

### 3.2 Windows 端：装驱动和 Sideloadly

1. 安装 Apple 桌面版 iTunes（https://www.apple.com/itunes/download/win64 ），或安装「Apple 设备」App。
2. 安装 Sideloadly（https://sideloadly.io ），一路默认。
3. 用数据线连接 iPad 和电脑，iPad 弹出「信任此电脑」→ **信任** → 输入密码。
4. 打开 Sideloadly，左上角 Device 应该能看到你的 iPad。（看不到就拔插一次、换根线、重装 iTunes 驱动）

### 3.3 签名安装

1. 把 `InkFlow-unsigned.ipa` 拖进 Sideloadly 的 **IPA** 框。
2. **Apple account** 填你的 Apple ID 邮箱。
3. 点 **Start**。
4. 弹出 Apple ID 登录窗口，输入密码；如果开了双重认证，按提示输入 6 位验证码。
5. 等待进度条走完出现 **Done**。
6. **iPad 上信任证书**：设置 → 通用 → VPN 与设备管理 → 开发者 App → 点你的 Apple ID → **信任**。
7. 回到桌面，点 **InkFlow** 图标启动。

### 3.4 7 天到期怎么办

到期后打开 App 会提示「不受信任的开发者」。重新走一次 3.3（同一个 IPA、同一个 Apple ID 即可），数据保留。
如果想自动续签，可以装 AltStore（需要常开电脑或自建服务器），不是必须。

---

## 4. 装好后的 5 项自检

| # | 操作 | 预期 |
| --- | --- | --- |
| 1 | 新建笔记本 → 用 Apple Pencil 写几笔 | 笔迹跟手、无延迟感；撤销/重做正常 |
| 2 | 在微信里打开一个 PDF，点右上角「…」→「用其他应用打开」→ 选 **InkFlow** | InkFlow 出现并直接生成一个可批注笔记本 |
| 3 | 库页右上角「导入文档」→ 从「文件」选一个 `.docx` 或 `.xlsx` 或图片 | 生成对应页数的笔记本；docx 保留大致排版 |
| 4 | 左侧栏「习惯学习」 | 面板能打开，开关能切，事件数会随着使用增长 |
| 5 | 写几分钟（换几次笔/颜色）后回首页 | 顶部出现「依你的习惯调整」卡片（可能 10～20 次选笔后才出现） |

> 第 4 项里把「学习我的使用习惯」关掉后，记录数不会再涨，也不会再出现建议卡片。

---

## 5. 常见报错对照

| 现象 | 原因 / 解决 |
| --- | --- |
| Sideloadly 报 `This bundle identifier is already in use` 或签名失败 | 换一个 bundle_id：GitHub → Actions → ios-build → Run workflow 里把 `bundle_id` 改成别的（如 `com.yourname.inkflow2`），重新下载 IPA 再签 |
| Sideloadly 一直显示 "Disconnected" / 找不到设备 | 换数据线；确认 iPad 已点「信任」；确认装的是 apple.com 桌面版 iTunes 或 Apple 设备 App；关闭后再打开 Sideloadly |
| iPad 提示「不受信任的开发者」 | 设置 → 通用 → VPN 与设备管理 → 开发者 App → 信任你的 Apple ID |
| iPad 提示「无法安装此应用」 | ① 免费账号最多同时装 3 个自签名 App，删一个不用的；② 确认 iPad 空间足够；③ 改 bundle_id 重试 |
| App 打开闪退一次就正常 | 首次启动会初始化本地文件，属正常现象 |
| 到期后图标变灰/点不开 | 重做「3.3 签名安装」；数据保留 |
| Actions 上没有 "Run workflow" 按钮 | 确认 workflow 文件在 `.github/workflows/ios-build.yml` 且已提交到**默认分支**；若仓库默认分支是 `master` 而你推的是 `main`，到仓库 Settings → General → Default branch 改成 `main` |
| Actions 提示分钟数/额度用尽 | 把仓库改成 Public（公开仓库 Actions 免费不限量），或等下个月额度重置 |
| Actions 报 `requires a development team` | 工作流已带 `CODE_SIGNING_ALLOWED=NO`；检查是否上传了旧版 workflow（用本仓库最新的 `ios-build.yml`） |
| Actions 在 Build 步骤失败 | 把报错日志最后 30 行发我 |

---

## 6. 以后更新代码怎么重装

我这边改完代码会重新提交到 `inkflow/`：

```bash
cd C:/Users/lenovo/WorkBuddy/2026-12-29-23-23-54/inkflow
git add -A
git commit -m "update"
git push
```

→ GitHub 自动触发 Actions → 下载新 IPA → Sideloadly 重新签名安装（与旧版同 bundle_id，覆盖安装，笔记数据保留）。
