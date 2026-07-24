/**
 * @name: Linux 打包只读缓存修复记录
 * @Descripttion: 记录 Arch Linux 下 Wails3 AppImage GTK 插件缓存覆盖失败的修复
 * @version: 1.0.0
 * @Author: sm
 * @Date: 2026-07-20 16:34:45
 * @LastEditTime: 2026-07-20 16:38:02
 * @FilePath: doc/changes/2026-07-20-1634-linux-package-readonly-cache.md
 */

# Linux 打包只读缓存修复

## 变更时间

2026-07-20 16:34:45 CST（Asia/Shanghai）

## 涉及范围

- Arch Linux 平台的 Wails3 package 流程
- `scripts/package-linux.sh` 中的 linuxdeploy GTK 插件缓存准备逻辑

## 变更内容

- 修复复用 `build/linux/appimage/build/linuxdeploy-plugin-gtk.sh` 时无法覆盖只读缓存的问题。
- 复制 Wails module cache 中的 GTK 插件时使用强制替换，避免遗留 `0444` 目标文件导致 `cp: Permission denied`。
- 在改写 GTK 插件前显式设置目标文件为 `0755`，避免 module cache 的只读源权限传播后触发 Python `PermissionError`。
- 保留现有插件内容校验和 linuxdeploy 路径收敛逻辑，不扩大动态库扫描范围。

## 验证结果

- `bash -n scripts/package-linux.sh`：通过。
- `git diff --check -- scripts/package-linux.sh`：通过。
- `export PATH="$(go env GOPATH)/bin:$PATH"; wails3 task common:update:build-assets; wails3 task package`：通过。
- `bin/codeswitch-x86_64.AppImage --appimage-offset`：通过，文件系统偏移为 `944632`。
- AppImage：`bin/codeswitch-x86_64.AppImage`，`x86_64`，120175096 字节。
- Arch Linux 包：`bin/CodeSwitch.pkg.tar.zst`，版本 `2.9.06-1`，架构 `x86_64`，安装内容完整。
- DEB：`bin/CodeSwitch.deb`，版本 `2.9.06-1`，架构 `amd64`，安装内容完整。
- RPM：`bin/CodeSwitch.rpm`，版本 `2.9.06-1`，架构 `x86_64`，安装内容完整。
