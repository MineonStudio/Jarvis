# 桌面壁纸同步

图库的“同步桌面与锁屏”将所有空间、显示器、默认桌面和锁屏时使用的屏幕保护程序设为同一张静态图片。这会替换原来的分屏、分空间选择和屏保。右键菜单的“仅设置桌面壁纸”沿用 NSWorkspace 接口，具体作用范围受系统当前的共享设置影响。

此功能针对已经登录的用户。它不会更改开机登录界面、FileVault 解锁画面、锁屏计时或密码设置。macOS 决定锁屏时实际显示桌面、屏保或其他界面。屏保路径一致不能单独证明锁屏画面一致。

## 实现和限制

- [Apple 的墙纸设置说明](https://support.apple.com/zh-cn/guide/mac-help/mchlp1103/mac)介绍了“在所有空间中显示”。[NSWorkspace 的桌面接口](https://developer.apple.com/documentation/appkit/nsworkspace/setdesktopimageurl(_:for:options:))以显示器为目标，没有单独的锁屏参数。
- 同步模式依赖当前用户的非公开系统配置 `~/Library/Application Support/com.apple.wallpaper/Store/Index.plist`。升级 macOS 后需重新验证格式和系统行为。无法识别配置时停止同步，仍可使用右键的桌面操作。
- 在图库的 `SystemWallpaper` 目录保存按图片内容命名的副本，并在写入前将原始系统配置备份到 `previous-wallpaper.plist`。下一次同步会替换该备份。
- 同步会把 `AllSpacesAndDisplays` 和 `SystemDefault` 的 `Desktop`、`Idle` 指向同一图片，并移除 `Spaces` 和 `Displays` 下的覆盖设置。只刷新当前会话中路径和标识符都匹配的 WallpaperAgent。刷新时桌面可能短暂闪动。
- 连续三次核对共享配置和当前连接的显示器。无法确认时尝试恢复原配置。如果期间有其他壁纸选择，则保留新选择并报告异常，避免覆盖用户操作。

## 验证

运行 `swift test --filter WallpaperSyncTests` 使用临时配置和模拟刷新，不更改真实桌面。已有的 `JARVIS_WALLPAPER_INTEGRATION_IMAGES` 只验证桌面接口。

实机验收需要分别检查多屏、切换桌面空间、锁定后的即时背景和屏保启动后的画面。测试前保存原配置和所引用的图片，结束后恢复原配置并核对。不要将仅读回文件路径的结果记录为已目视确认锁屏。
