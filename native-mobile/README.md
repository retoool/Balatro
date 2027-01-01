# Balatro 原生手游版（LÖVE 11.5 + LuaJIT + OpenGL ES 3）

独立于 WebView / 浏览器的**原生高性能手游方案**，直接基于 Balatro 原作亲生引擎 **`love-android` 11.x（C++ + ARM64 LuaJIT + SDL2 + OpenGL ES 3 + OpenAL）** 构建，彻底消除 WASM 解释器、JS↔WebGL 桥接与 Chromium 渲染进程开销。

## 核心优化

1. **原生 LuaJIT 运行时**：直接执行原版 47 个 Lua 脚本 + [mobile_boot.lua](lua/mobile_boot.lua) 纯 Lua 热路径优化（`Moveable:move` 静止快速路径、`align_to_major` 早退、本地变量缓存、`nuGC` 增量步进），热点代码由 LuaJIT 编译为 ARM64/x64 机器码。
2. **移动端 GPU 与功耗优化**：
   - **背景着色器 1/3 分辨率离屏渲染**（`G.__mob_bg_canvas`，长边上限 720px）：原版 `background.fs`/`splash.fs` 本身按 `PIXEL_SIZE_FAC=700` 像素化，降低至约 1/3 分辨率可减少 **~9×** 片段着色器三角函数运算。
   - **CRT Bloom 采样优化**：[build_love.mjs](build_love.mjs) 在 `GL_ES` 下将 `CRT.fs` 的 `BLOOM_AMT` 从 `3`（7×7 = **49 次纹理采样**）降至 `1`（3×3 = **9 次采样**），减少 **82%** 的后处理带宽开销，并消除四角暗角畸变实现无黑边铺满。
   - **自适应内部渲染分辨率上限**：Android 端默认将渲染短边限制在 `960px`（`G.SETTINGS.mobile_render_cap = 960`），在 3× DPR 手机上降低约 **50%–65%** 填充率压力，触摸坐标仍与窗口逻辑像素 1:1 对应。
   - **CRT 零开销直通**：当设置中 CRT 强度为 `0` 且关闭 Bloom 时，完全跳过 CRT 着色器直出画面。
   - **GLSL ES 3 精度补丁**：为 `gold_seal.fs`、`skew.fs`、`vortex.fs` 自动注入 `highp/mediump` 精度限定符，避免 Mali / Pixel / Adreno GPU 着色器编译崩溃。
   - **智能帧率与生命周期省电**：默认 `60 FPS` 节流（支持设置页切换 `60 / 90 / 120 FPS`）、退后台立即存档并暂停音频+休眠 `0.1s`、收到 `love.lowmemory()` 主动 GC 防止系统查杀。
   - **零 CPU 音频/贴图流式打包**：`.ogg`/`.png` 使用 ZIP `STORE`（不压缩），避免启动和播放时的解压 CPU 消耗。

## 移动端与折叠屏交互设计

- **挖孔安全区适配**：`BalatroActivity` 显式启用 `setImmersiveMode(true)` 与 `LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS`（API 30+），确保 `love.window.getSafeArea()` 返回真实挖孔/刘海边距，左侧 HUD 自动避让、背景无黑边铺满。
- **全品牌折叠屏自适应与原生悬停控制台**：
  - 接入 `androidx.window:window-java:1.2.0` 监听真实 `FoldingFeature` 姿态与铰链像素边界，支持华为/荣耀（Mate X / X3 / X5 / X6 / Pocket / Pura X / Magic V）、三星 Fold/Flip、小米 MIX Fold/Flip、OPPO Find N、vivo X Fold。
  - **外屏 / 常规窄屏直板手机**：直板手机自动锁定横屏，折叠屏始终保持自由方向。
  - **展开态方屏内屏**（`w/h <= 1.25`）：放大 `fit_factor` 提升卡牌占比，并在垂直空间充裕时微提顶排小丑/消耗牌区，零重叠充分利用大屏。
  - **悬停态分体控制台（`HALF_OPENED + HORIZONTAL`）**：上半屏完整呈现牌桌与手牌，下半屏自动渲染原生高对比度触控台（实时牌型/倍率/剩余次数状态栏 + 大号 **`出牌` / `弃牌`** + **`点数` / `花色` / `取消选牌` / `牌组` / `选项` / `整屏`**）；点击「整屏」后右上角保留一键恢复胶囊，亦可随时在「移动」设置页开关 `折叠悬停`。
- **设置面板「移动」专页**：在游戏原生设置弹窗新增「移动」分页，可随时切换 `FPS 上限`（60/90/120）、`画质模式`（低 720P / 均衡 960P / 高清）、`滑动出牌/弃牌`、`出售保护`、`触觉震动`、`折叠悬停` 与 `显示性能信息`。
- **手势与微触感**：
  - 同帧快点不丢不反（修复 `love.run()` 与 `L_cursor_release` 的 press/release 倒序）。
  - **滑动出牌 / 弃牌**：选中手牌后，单指**上滑 ≥95px 出牌、下滑 ≥95px 弃牌**（带矢量箭头浮层指示，横向拖拽仍保留理牌拖动）。
  - **出售防误触二次确认**：首次点击出售弹出提示「再次点击确认出售」，2.5 秒内再次点击同一张卡才真正出售。
  - 单击手牌/小丑牌固定说明框（防手指遮挡），**长按 ≥ 320ms** 纯看牌不误选/不误买。
  - **双指轻点** 一键取消全部选牌。
  - **三指轻点**（或桌面 `F3`）切换实时原生性能监视浮窗（FPS / Lua upd & drw ms / DC / 显存 / GC）。
  - 原生返回键分层关闭（说明框 → 牌组预览 → 弹窗 → 暂停菜单 → 主菜单双击退出并弹窗提示）。
  - 轻量触觉反馈（`love.system.vibrate`，限流防连震，可通过 `G.SETTINGS.mobile_haptics = false` 关闭）。

## 目录结构

```text
native-mobile/
├── build_love.mjs                     # 纯 Node 22 打包脚本 -> dist/game.love
├── lua/
│   ├── mobile_boot.lua                # 原生 LÖVE 11.5 移动优化与交互层
│   └── mobile_bench.lua               # 自动化性能基准与触控交互验证驱动 (--bench)
├── android-overlay/                   # love-android 11.x 定制覆盖层（BalatroActivity、Manifest、文案）
└── scripts/
    └── apply_love_android_overlay.mjs # 将 overlay 与 game.love 合并入 love-android 工程
```

## 构建与本地测试

### 1. 打包 `game.love`
```bash
node native-mobile/build_love.mjs
```

### 2. 使用 LÖVE 11.5 本地模拟手机/折叠屏运行与测速
```bash
lovec.exe native-mobile/dist/game.love --bench --mobile --safe-insets=72,0,0,0 --bench-out=bench.json --shot-dir=shots
```

### 3. 构建原生 Android APK
推送到 `feat/native-love-mobile` 分支后，GitHub Actions（`.github/workflows/native-love-apk.yml`）会自动拉取 `love2d/love-android` (`11.x`)、嵌入 `game.love` 并产出 **`Balatro-native-love-android-debug`** Artifact。
