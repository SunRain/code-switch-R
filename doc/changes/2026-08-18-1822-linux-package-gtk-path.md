# Linux AppImage GTK 路径修复

## 变更时间

2026-08-18 18:22:14 CST（Asia/Shanghai）

## 涉及范围

- Linux `wails3 task package` 入口
- Wails3 AppImage 的 GTK3 插件与 WebKit helper 收集
- linuxdeploy、AppRun、runtime 和 appimagetool 缓存

## 变更内容

- Linux 打包改走仓库内包装器，其他平台继续使用原 Wails3 平台任务。
- 根据当前 Go 模块动态定位 Wails3 GTK 插件，不再绑定具体模块缓存版本。
- 使用目标二进制实际链接的 GTK 和 WebKitGTK 版本确定资源路径。
- 将 GTK 依赖查找限制在库目录当前层，避免递归扫描 `/usr/lib` 下的第三方私有库。
- 校验并按需刷新 linuxdeploy 缓存，每次重新提取匹配的 appimagetool。

## 验证结果

- 修复前完整打包稳定失败于 GTK3 `immodules.cache` 目录错配。
- 仅设置 `LD_GTK_LIBRARY_PATH=/usr/lib` 会递归扫描 `/usr/lib/insync`，并因缺少 `libselinux.so.1` 失败。
- `bash -n scripts/package-linux.sh`：通过。
- `git diff --check`：通过。
- `export PATH="$(go env GOPATH)/bin:$PATH" ; wails3 task package`：通过，使用用户指定的 Wails3 环境生成 AppImage、DEB、RPM 和 Arch Linux 包。
- `bin/codeswitch-x86_64.AppImage --appimage-offset`：通过，返回 `944632`。
- AppDir 布局检查：GTK3 位于 `usr/lib/gtk-3.0`，只包含当前链接的 `webkit2gtk-4.1` helper，不包含错误的 `usr/gtk-3.0` 或 `/usr/lib/insync` 内容。
- 包元数据检查：`CodeSwitch.deb`、`CodeSwitch.rpm` 和 `CodeSwitch.pkg.tar.zst` 均为版本 `2.11.2` 的 x86_64/amd64 有效包。
