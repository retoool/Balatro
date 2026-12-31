#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

echo "==> 同步 Lua bundle 与 web/ 镜像资源..."
python3 "$ROOT_DIR/scripts/sync_mobile_assets.py"

if [[ -z "${ANDROID_HOME:-}" && -z "${ANDROID_SDK_ROOT:-}" && ! -f "$ROOT_DIR/android/local.properties" ]]; then
  echo "错误：未检测到 ANDROID_HOME / ANDROID_SDK_ROOT，且缺少 android/local.properties。" >&2
  echo "请先安装 Android SDK，或参考 android/local.properties.example 进行配置。" >&2
  exit 1
fi

if [[ -x "$ROOT_DIR/android/gradlew" ]]; then
  GRADLE_CMD="$ROOT_DIR/android/gradlew"
elif command -v gradle >/dev/null 2>&1; then
  GRADLE_CMD="$(command -v gradle)"
else
  echo "错误：未找到 gradle 或 android/gradlew，请先安装 Gradle 8.10+。" >&2
  exit 1
fi

echo "==> 开始构建 Debug APK..."
(cd "$ROOT_DIR/android" && "$GRADLE_CMD" assembleDebug)

APK_PATH="$ROOT_DIR/android/app/build/outputs/apk/debug/app-debug.apk"
if [[ -f "$APK_PATH" ]]; then
  echo "==> 构建完成：$APK_PATH"
else
  echo "警告：Gradle 执行结束，但未在预期路径找到 APK：$APK_PATH" >&2
  exit 1
fi
