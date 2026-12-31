# Balatro 移动端与华为折叠屏 Android 工程

本项目使用 **原生 Android WebView + SQLite（WAL 模式）+ Jetpack WindowManager** 架构，将现有 Balatro 网页版移植打包为独立 APK，无需 Node.js / Capacitor 等额外依赖。

## 核心特性

1. **原生 SQLite 存档引擎（`balatro_saves.db`）**
   - 使用 `SQLiteOpenHelper` 开启 **WAL（Write-Ahead Logging）** 模式，降低频繁自动保存时的卡顿与损坏风险。
   - 表结构：
     - `kv_files(path, content, size, updated_at)`：保存游戏虚拟文件系统全部文件（`settings.jkr`、`profile.jkr`、`save.jkr`、`meta.jkr` 等）。
     - `save_backups(id, created_at, reason, payload)`：每次导入存档前自动留存滚动备份（保留最近 5 份），并通过单事务保证原子替换。
   - **平滑迁移**：首次在 APK 内启动时，若 SQLite 为空且检测到旧版 `localStorage` 数据，会自动迁移写入 SQLite。
   - 支持 Android SAF（系统文件选择器）导出 / 导入 JSON 存档，兼容网页版存档格式（`game_id: "atb_balatro"`）。

2. **华为折叠屏全形态适配**
   - 清单配置 `android.max_aspect=3.0`、`android.notch_support=true`、`EasyGoClient=false`（禁用强制平行视界分屏）以及 `resizeableActivity=true`。
   - 接入 `androidx.window:window:1.3.0` 实时监听 `FoldingFeature` 姿态、铰链方向与像素边界，并同步 `WindowInsetsCompat` 挖孔/安全区：
     - **外屏 / 超宽屏（21:9，Mate X5 / Pocket 2 / Mate XT 单屏）**：安全区避让挖孔，自动支持竖屏与横屏。
     - **展开态方屏内屏（Mate X / X3 / X5 / X6）**：修复原版 `love.resize` 在 `w/h < 1` 时强制裁剪 `h = w` 的问题，自动关闭强制横屏与“横屏体验更佳”提示，完整居中利用大屏。
     - **智能方向检测**：普通窄屏直板手机自动切换/提示横屏；华为折叠屏（外屏、展开态、悬停态及已识别型号如 `ALT-` / `TAH-` / `TET-` / `PAL-` / `ICL-` / `GRL-` 等）自动保持自由方向，不强制横屏。
     - **悬停态（`HALF_OPENED` + `HORIZONTAL`）**：自动进入分体式桌面控制台（`#tabletop-deck`），上半屏展示游戏、下半屏提供大尺寸触控按键（菜单/返回、取消选牌、大字说明、退出悬停整屏显示）。
     - **开合无缝切换**：声明完整 `configChanges`，折叠/展开切换时不会销毁或重载 WebView，对局状态完全保留。

3. **移动端体验优化**
   - **双指轻点** 映射为右键（取消全部已选牌）。
   - **返回键拦截**：游戏内按返回键打开暂停菜单 / 关闭弹窗；主菜单连按两次返回键退出。
   - **自动存档间隔** 缩短为 `5s`，且退后台（`onPause` / `visibilitychange`）立即触发 `ATB_FORCE_SAVE()`。
   - 工具栏提供方向锁定切换（自动 / 横屏 / 竖屏）、大字说明开关（复用原版 `G.F_MOBILE_UI` 1.5× 描述缩放）、DPR 画质倍率调节（`1×` / `1.5×` / `2×`）。
   - `LocalAssetHandler` 支持 **HTTP `Range`（206 Partial Content）**，配合 `noCompress += ["ogg", "m4a", "ttf", "png"]`，确保 5 轨背景音乐同步流式播放与 seek。

## 目录结构

```text
android/
├── settings.gradle.kts
├── build.gradle.kts
├── gradle.properties
├── gradle/wrapper/gradle-wrapper.properties
├── local.properties.example
└── app/
    ├── build.gradle.kts           # 含 syncWebAssets 任务（自动同步 web/src/assets）
    ├── proguard-rules.pro
    └── src/main/
        ├── AndroidManifest.xml
        ├── res/                   # 主题（挖孔适配）、中文文案、自适应图标
        └── java/com/balatro/mobile/
            ├── MainActivity.kt
            ├── SaveDbHelper.kt
            ├── LocalAssetHandler.kt
            ├── FoldableController.kt
            └── BalatroJsBridge.kt
```

## 构建 APK 方式

### 方式一：GitHub Actions 云端自动构建（推荐）
将分支推送至 GitHub 后，`.github/workflows/android-apk.yml` 会自动使用 JDK 17 + Android SDK + Gradle 8.10.2 构建并上传 Artifact **`Balatro-mobile-debug`**（内含 `app-debug.apk`）。

### 方式二：本机命令行构建
1. 安装 Android SDK（API 35）与 Gradle 8.10+（或使用 Android Studio 打开 `android/` 目录）。
2. 复制 `android/local.properties.example` 为 `android/local.properties`，填写 `sdk.dir`。
3. 在仓库根目录执行：
   ```bash
   ./scripts/build_apk.sh
   ```
   输出路径：`android/app/build/outputs/apk/debug/app-debug.apk`。

## 修改网页/Lua 代码后的同步

```bash
python3 scripts/sync_mobile_assets.py
python3 scripts/sync_mobile_assets.py --check
```
