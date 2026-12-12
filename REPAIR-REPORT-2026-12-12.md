# Minis Pro build60-r2 崩溃修复记录（2026-12-12）

## 结论与范围

附件 IPA SHA-256：`512462e2f44cd70ca6777115ef5aff56f56e67a6ede12638ce2baa11c056e833`；主程序 Mach-O UUID `b27b3c71-be93-3506-8c4c-4c4412057ba2`。与你给出的 2026-12-12 两份 `.ips` 的版本、UUID 和 iOS 16.0.2 一致。

设备 Minis 私有日志目录共找到 20 个 `crash-*.log` 与 33 个 `metrickit-crash-*.json`。其中普通 crash log 会把前台 SIGKILL、系统后台回收和 CPU 限制退出也记为“crash”；这些不是全部应用代码崩溃。33 个 MetricKit 报告按归因线程栈归并如下：

| 数量 | 栈签名 | 归因与动作 |
|---:|---|---|
| 15 | `EXC_BAD_ACCESS / SIGSEGV`，CoreImage → MobileIcons → UIKitCore，分享面板 AirDrop 图标请求 | 确认同一 AirDrop 图标路径。Swift 源码统一排除受影响系统的 AirDrop；避免触碰已有私有代码洞 ABI。 |
| 10 | `EXC_BREAKPOINT / SIGTRAP`，`CoreFoundation → PDFKit`，调用线程来自 SwiftUI 预览 | 归并为 PDFKit/QuickLook 文档呈现路径。聊天 PDF 和文件浏览器 PDF 点击改为按页 Core Graphics 预览。 |
| 6 | `EXC_BREAKPOINT / SIGTRAP`，Minis +0x4c40c8 / +0x6929c0，匹配附件 IPA UUID | 二进制已直接证明 `blockIdx` 被错误用于 `messages[...]` 下标；源码与 IPA 均修复为按 `msgIdx` 取消息，并分别验证两层索引。 |
| 1 | `EXC_ABORT / SIGABRT`，Objective-C/SwiftUI/UIKit 转场栈，无可定位 Minis 业务帧 | 无足够证据定位源码，未做猜测性更改。 |
| 1 | `EXC_BREAKPOINT / SIGTRAP`，CoreGraphics/CoreFoundation 栈 | 仅能确认框架归因，缺少业务上下文；未做猜测性更改。 |

另有 20 份应用日志中包含正常后台回收、CPU 限制退出、SIGKILL 标记。SIGKILL 没有对应的已收集 MetricKit 归因堆栈，不能只凭 `crash-*.log` 标题视作 Swift 崩溃。

## 追加日志（04:03 / 04:04）

后来补充的 `Minis-2026-12-12-040325.ips` 再次命中 AirDrop/CoreImage 相同栈：`UIAirDropActivity._activityImage → UIImage._applicationIconImageForFormat → MobileIcons/CoreImage`。它确认旧 IPA 中已有的 `_activitySettingsImage` swizzle 并没有挡住主列表 `_activityImage` 路径。此前交付的 r3 IPA 只改了工具消息索引，且未包含 Swift 分享策略；因此这次仍闪退与交付范围一致，不能据此声称 AirDrop 源码修复已运行。

`Minis-2026-12-12-040458.ips` 是另一条 PDFKit 故障：`CFRelease.cold.1 → PDFTileSurface.releaseSurface → PDFTilePool.releasePDFTileSurface → PDFPageLayerTile.dealloc → PDFPageLayer.tileDrawingComplete`，发生于主线程，`EXC_BREAKPOINT / SIGTRAP`。这细化了此前 PDFKit 家族为 PDF 渲染 tile surface 的释放路径。源码方案继续避免 PDFKit/QuickLook PDF preview，改用 Core Graphics 单页按需渲染；该 Swift 修复尚未编入 r3 IPA。

## MinisDev 重建尝试

MinisDev v2 已对当前源码实际执行 `python3 /var/minis/mounts/MinisDev/v2/build-v2.py /var/minis/workspace/minis-pro-build60-fixed`；脚本在 `make` 第 107 行同样因 `swiftc not found` 退出（exit status 2），没有生成 `.deb` 或 IPA。设备 PATH 也没有 `swiftc`、`swift`、`xcodebuild` 或 `xcrun`。因此当前挂载环境只能编译 Theos 原生/Objective-C 组件，不能编译该 Swift 主应用；要生成含分享/PDF源码修复的应用包，需要可编译项目 Swift 的完整工具链和相应原生依赖（通常是 macOS/Xcode）。

## 修复内容

1. `CompatShareLink`：iOS 16.4 以下不走 SwiftUI 原生 `ShareLink`，走集中 `MinisSharePolicy` 的 UIKit share sheet；新系统仍保留原生分享体验。
2. 全部直接构造 `UIActivityViewController` 的分享入口改为 `MinisSharePolicy.controller`，受影响系统排除 `.airDrop`。这避免分享 UI 获取故障 AirDrop 图标时崩溃；不改变其它分享目标。
3. 聊天导出 PDF、聊天 `minis://` PDF 文件点击、文件浏览器 PDF 点击都使用 Core Graphics 按需渲染单页，不再实例化 `PDFView`/`PDFDocument`/QuickLook PDF 预览。
4. PDF 预览单页栅格化并限制像素最长边，滑动翻页，避免长文档一次把所有页面全载入内存。PDF 分享/保存文件仍是原始向量 PDF。
5. 文件浏览器 Markdown 点击最多读取 8 MiB，避免对任意超大文件做无界 `Data(contentsOf:)`。
6. 修复 `AIChatViewModel+ConcurrentTools.swift` 文档工具结果写回处的历史索引错误：消息边界检查改成 `messages.indices.contains(msgIdx)`，块边界检查改成 `messages[msgIdx].blocks.indices.contains(blockIdx)`。
7. 用 `repair_build60.py` 对附件 build60 IPA 的一个已验证 ARM64 指令字节打补丁（`0x1006929B4`: `mov x0,x23` → `mov x0,x26`），只修复历史机器码已证明的索引混用。现有 r2 AirDrop 代码洞未动；私有结构返回 ABI 不应靠推测改写。

## 验收

- `r2-original-release-patches/test_repairs.py`：通过。断言分享策略、PDF 点击分流、PDFKit 视图移除、索引边界检查、预构建 IPA 指令字节。
- `python3 -m py_compile`：修复脚本和回归脚本通过。
- `git diff --check`：通过。
- IPA ZIP CRC：通过。
- 设备 `/usr/bin/ldid` 伪签名：`ldid -h` 可读 CodeDirectory，CodeDirectory v20400，SHA-256；TeamIdentifier 未设置；从可执行文件取出的 entitlement plist 与所附 RootHide/TrollStore entitlements 一致。
- 修复版主 Mach-O SHA-256：`06cc1a0aa8acdee4a9d8e6b268dacd0daaf5d970a3c527699178b1ede34b9359`。
- 修复版 IPA SHA-256：`52637aa6c987a474004057231d8ba133ee17b5f6dfdea9503bedf8486fca76d9`。
- 未在设备安装或运行修复版；未执行完整 Xcode 编译（当前 iPhone/iSH 缺少 `swiftc`、`xcodebuild`、Apple SDK 和原生依赖产物）。因此当前 IPA 是“原始 build60 IPA + 已验证索引指令修复 + ldid 伪签名”，Swift 层的 AirDrop/PDF/内存修复已在源代码中，但要进入 IPA 需在 macOS/Xcode 按此源码重新完整构建并签名。不可把它描述成已在设备验证的整套修复。

## 未修复/未知

一个 EXC_ABORT 和一个 CoreGraphics SIGTRAP 历史样本没有足够业务帧定位。普通 crash log 也存在前台 SIGKILL 标签，但不等于存在应用内存崩溃。需取得新的运行报告/用户操作复现才能继续定位。
