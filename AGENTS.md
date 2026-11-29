# AGENTS.md

OpenMinis（已打 WorkBuddy 登录补丁）工作区。目标是产出带 WorkBuddy（CodeBuddy 国内版）登录提供方的 Minis IPA。

## 本机状态（roothide, iOS 16.4.1, arm64e 设备）

- 本机**没有 git / Swift / xcodebuild / meson / ninja / python3 / go / curl / wget**。工具链（CLT 16.4）只有 clang/ld/ar/lipo 等十三个 C 工具。apt 源有 git、make、cmake、pkg-config、golang 1.22、libarchive 等，但 Apelin/Swift 全都装不出来——**本机不可能编译 Swift App**。
- git_clone / git_push 是 Apelin 内置的（shell 里没有 git 命令）。

## 构建路径（唯一可行）

云端 GitHub Actions：`.github/workflows/build-ipa.yml`（公开仓库 `baige-nongji2027/OpenMinis-WorkBuddy`，remote 名 `workbuddy`）。

流程：push 到 workbuddy remote 的 main → runner（macos-15）跑
1. `actions/checkout` 带 `submodules: recursive`（绕开本机没 git 的子模块问题）
2. brew ninja/llvm/libarchive/pkg-config + pip meson
3. `deps/build_lame.sh` → `build_ffmpeg.sh` → `build_ish.sh` → `prepare_alpine_rootfs.sh` → `build_rclone_ios.sh`（按 BUILDING.md 顺序，FFmpeg 依赖 LAME）
4. `cp src/ios/Configs/ProviderCustomization.xcconfig.example → .xcconfig`（字段留空即可）
5. `xcodebuild -scheme Minis -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO`
6. ldid ad-hoc 签全部 Mach-O（entitlements 用 `src/ios/Minis.entitlements`，`ldid -S<file> -Cadhoc`）→ zip 成 IPA
7. 上传 artifact + softprops/action-gh-release 发到 Release（tag `v<版本>`）

查构建状态：`apelin_web_fetch` 抓 `https://github.com/baige-nongji2027/OpenMinis-WorkBuddy/actions`（HTML，不受 API 速率限制；`api.github.com` 匿名 60 次/小时容易被限）。日志读不了（403），失败看 annotations 或让用户开网页。

IPA 安装：TrollStore（装前 ldid 已 ad-hoc 签名）。

## WorkBuddy 补丁

- 15 个 Swift 文件覆盖/新增到 `src/ios/`（新文件：`Providers/WorkBuddy/OAuth/WorkBuddyOAuthManager.swift`、`Providers/WorkBuddy/WorkBuddyTokenStorage.swift`；其余为覆盖）。
- **`project.pbxproj` 必须登记新文件**（Providers 组是逐文件登记，不是文件系统同步组）——已加：PBXFileReference `E5WBR001/002`、PBXBuildFile `E5WB0A01/02`、组 `E5WB00001`、Sources 阶段两条。校验方式：`plutil -convert json <file>`（先拷副本）。
- 改动提交在本地 main；推 `workbuddy` remote 触发构建。

## 子模块说明

本机没法 `git submodule update`；runner 上 checkout 时自动拉。`deps/ish`、`deps/proot` 在本机保持空目录即可，不要手动放文件进去（会被 git 记录成普通文件，污染子模块）。
