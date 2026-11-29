# AGENTS.md

OpenMinis（已打 WorkBuddy 登录补丁）工作区。目标是产出带 WorkBuddy（CodeBuddy 国内版）登录提供方的 Minis IPA。

## 当前状态（2026-11-30 00:35）

云端构建调到第 12 跑。进展：
- ✅ LAME、FFmpeg、iSH（含 VDSO）、Alpine rootfs、rclone 全部编过
- ✅ lld 关键修复：**Homebrew llvm 配方不含 lld，必须装独立的 `lld` 配方**并软链 `ld.lld` 等到 /usr/local/bin（clang -fuse-ld=lld 在链接时按 PATH 找）
- ❌ 第 11 跑挂在 xcodebuild：Release-iphoneos 里没有 .app（7 分 58 秒，太短，xcodebuild 应该是早退）
- 🔄 第 12 跑加了 xcodebuild 失败日志回显注解，正在跑；每步失败都会把日志尾部写成 `::error` 注解（run 页面可见，无需登录）

## 调试方法论（已验证有效）

对话里**读不到 job 日志**（403），只能靠：
1. run 详情页 HTML 里的 **Annotations**（`apelin_web_fetch` 抓 `github.com/<owner>/<repo>/actions/runs/<id>` 可读）
2. workflow 里主动写 `echo "::error title=X::$msg"` 把关键信息带上页面
失败重试便宜（公开仓库 runner 免费），**每个构建步骤都包 tee + 失败回显**。

已踩过的坑：
- job 级 `env.PATH` 里写 `${PATH}` → 不会被展开，workflow 秒挂（9s）
- 覆盖式 PATH 会把 brew/python3 挤掉 → 127
- `GITHUB_PATH` 追加是正确方式
- meson configure 时写死 clang 路径，ninja 里 `-fuse-ld=lld` 链接时才找 ld.lld → 必须 lld 在默认 PATH（软链 /usr/local/bin）

## 本机状态（roothide, iOS 16.4.1, arm64e 设备）

- 本机**没有 git / Swift / xcodebuild / meson / ninja / python3 / go / curl / wget**。工具链（CLT 16.4）只有 clang/ld/ar/lipo 等十三个 C 工具。**本机不可能编译 Swift App**，编译全部走云端。
- git_clone / git_push 是 Apelin 内置的（shell 里没有 git 命令）。
- pbxproj 校验：拷贝一份后 `plutil -convert json`。

## 构建路径

公开仓库 `baige-nongji2027/OpenMinis-WorkBuddy`（remote 名 `workbuddy`）。push main → workflow `.github/workflows/build-ipa.yml`：
1. checkout（submodules recursive）
2. `echo /opt/homebrew/opt/llvm/bin >> $GITHUB_PATH`（llvm 的 clang 先行，第 4 跑日志确认 ish 用的就是它）
3. brew install ninja **lld** libarchive pkg-config + pip meson；软链 lld 驱动到 /usr/local/bin
4. 五个 deps 脚本按序（每步 tee + 注解回显）
5. `cp ProviderCustomization.xcconfig.example → .xcconfig`
6. xcodebuild Release unsigned（失败回显日志尾部+error 行）
7. ldid -S<Minis.entitlements> -Cadhoc 签全部 Mach-O → zip IPA
8. artifact + softprops/action-gh-release（tag v<版本>）

## WorkBuddy 补丁

- 15 个 Swift 文件已覆盖/新增并提交；`project.pbxproj` 已登记 3 个新文件（PBXFileReference `E5WBR001/002`、BuildFile `E5WB0A01/02`、组 `E5WB00001`、Sources 两条）。
- 新文件路径：`Providers/WorkBuddy/OAuth/WorkBuddyOAuthManager.swift`、`Providers/WorkBuddy/WorkBuddyTokenStorage.swift`。
- 登录入口在 `AddProviderView.swift`（手机号验证码 → WorkBuddyOAuthManager），API host `https://copilot.tencent.com/v2`。

## 子模块

`deps/ish`、`deps/proot` 本机保持空目录（runner checkout 自动拉），不要手动放文件。

