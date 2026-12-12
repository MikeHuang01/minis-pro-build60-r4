# Theos 构建说明

Xcode 工程仍然保留（`src/ios/Minis.xcodeproj`）。Theos 是第二条构建路径，
用于打包成 `.deb` / 直接装到越狱或 TrollStore 设备。

## 先构建 iSH 静态库

```bash
ISH_JIT=1 ./deps/build_ish.sh release
# 产物：deps/libs/libish.a libish_emu.a libfakefs.a
```

`ISH_JIT=1` 会向 meson 传 `-Djit=true -Djit_emit=true`；运行时仍由
Settings › Agent Tools › Linux Acceleration 三档控制。

## Theos

```bash
export THEOS=/opt/theos
make package
```

## 三个加速档位（代码里已实现）

| 档位 | 存储值 | 行为 |
|---|---|---|
| 源码默认 | `source` | `ISH_JIT=0`，请求优化关闭 |
| JIT 内核加速 | `jit` | 启动时尝试安装 JIT 区域；未附加调试器则弹设置引导 |
| 优化方案 | `optimized` | 不启用 JIT；系统提示词/图片/缓存/进度条优化开启 |

存储键：`agent.linux.acceleration.mode`。

## JIT 获取（原样搬自 Husk）

1. 用户选择「JIT 内核加速」且没有调试器 → 自动弹出 `JITSetupSheet`。
2. 「Attach with StikDebug」会打开
   `stikjit://enable-jit?bundle-id=…&script-data=<base64url(husk-jit.js)>`。
3. StikDebug 附加后重启 App；`ISHKernel -bootWithRootPath:` 在启动时
   `brk #0xf00d` 申请 RX 区域，`vm_remap` 出 RW 别名，交给 libish。
4. TrollStore 安装的设备可以直接用 `apple-magnifier://enable-jit?bundle-id=…`。

脚本 `src/ios/Resources/husk-jit.js` 原样来自 Husk（GPL-2.0-or-later）。

## 现状：`make package` 卡在 swiftc

`/opt/theos/toolchain/linux/iphone/bin` 里只有 `clang/clang++/ld/ar/lipo/nm/ranlib/strip`，
**没有 swiftc**。Swift 编译器不在 Theos 里，也不在 iOS SDK 里，它是独立工具链。

这台设备能连到的、唯一带 aarch64 二进制的 Swift 是
`kabiroberai/swift-toolchain-linux` 的 **Swift 5.8**（592 MB，Ubuntu glibc）。
问题：

- App 用 Swift 6 语法 / iOS 26 SDK，5.8 的 stdlib 和 SDK 的 `.swiftmodule` 对不上，
  即使通过 gcompat 跑起来也编不出可用的 App；
- 它只能做 parse 级检查，而这一步我已经用 tree-sitter 做完了。

所以 `make package` 的完整链路是本机跑不通的；Makefile 里加了 `preflight`
提前报错，不会让你看着 400 行 `swiftc: not found` 发呆。
