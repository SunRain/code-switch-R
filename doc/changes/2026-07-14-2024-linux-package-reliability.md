/**
 * @name: Linux 打包可靠性修复记录
 * @Descripttion: 记录 Arch Linux 下 Wails3 AppImage 打包缓存与 WebKit helper 修复
 * @version: 1.0.0
 * @Author: sm
 * @Date: 2026-07-14 20:24:57
 * @LastEditTime: 2026-07-14 20:50:25
 * @FilePath: doc/changes/2026-07-14-2024-linux-package-reliability.md
 */

# Linux 打包可靠性修复

## 变更时间

2026-07-14 20:24:57 CST（Asia/Shanghai）

## 涉及范围

- Arch Linux 平台的 Wails3 package 流程
- linuxdeploy 与 appimagetool 下载、缓存和解包
- WebKitGTK helper 文件收集

## 变更内容

- 下载工具先写入临时文件，成功后再原子替换正式缓存，避免中断下载留下可被复用的半截文件。
- curl 下载增加断点续传和网络错误重试，降低 GitHub Release 连接中断导致的打包失败。
- linuxdeploy AppImage 缓存增加完整性检查，损坏时自动重新下载并在替换前验证新文件。
- WebKit helper 目录改为根据目标二进制实际链接的 WebKitGTK 动态库推导，只复制匹配版本的进程与注入模块。
- 每次生成 AppImage 前重新解包当前 linuxdeploy 内置的 appimagetool，避免复用与当前工具版本不一致的旧 `squashfs-root`。

## 验证结果

- `bash -n scripts/package-linux.sh`：通过。
- `git diff --check -- scripts/package-linux.sh`：通过。
- `wails3 task package`：通过，生成 AppImage、DEB、RPM 和 Arch Linux 包。
- `wails3 task common:update:build-assets` 后再次执行 `wails3 task package`：最终回归通过，完整日志无 `ERROR`。
- `bin/codeswitch-x86_64.AppImage --appimage-offset`：通过，返回有效文件系统偏移。
- AppImage：`bin/codeswitch-x86_64.AppImage`，约 115 MiB。
- Arch Linux 包：`bin/CodeSwitch.pkg.tar.zst`，约 17 MiB。
