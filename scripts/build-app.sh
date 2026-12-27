#!/usr/bin/env bash
set -euo pipefail

# LaunchNova 构建、组装 .app、代码签名、可选安装及分架构 DMG 打包脚本
cd "$(dirname "$0")/.."

UNIVERSAL=0
INSTALL=0
MAKE_DMG=0
TARGET_ARCH=""
VERSION="$(plutil -extract CFBundleShortVersionString raw -o - Resources/Info.plist)"

while [ $# -gt 0 ]; do
    case "$1" in
        --universal)
            UNIVERSAL=1
            shift
            ;;
        --arch)
            if [ $# -lt 2 ]; then
                echo "错误：--arch 需要指定架构（arm64 或 x86_64）" >&2
                exit 1
            fi
            TARGET_ARCH="$2"
            shift 2
            ;;
        --arch=*)
            TARGET_ARCH="${1#--arch=}"
            shift
            ;;
        --install)
            INSTALL=1
            shift
            ;;
        --dmg)
            MAKE_DMG=1
            shift
            ;;
        *)
            echo "未知参数：$1（支持 --arch arm64|x86_64 --universal --install --dmg）" >&2
            exit 1
            ;;
    esac
done

APP_NAME="LaunchNova"
APP_DIR="dist/${APP_NAME}.app"
if [ -n "${SIGN_IDENTITY:-}" ]; then
    IDENTITY="$SIGN_IDENTITY"
else
    AUTO_ID="$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 '"Apple Development:' | sed -E 's/.*"([^"]+)".*/\1/' || true)"
    IDENTITY="${AUTO_ID:--}"
fi

# 确保图标已生成
if [ ! -f "Resources/AppIcon.icns" ]; then
    if [ -f "Resources/icon-1024.png" ]; then
        bash "scripts/make-icon.sh"
    else
        echo "错误：缺少 Resources/AppIcon.icns 与 Resources/icon-1024.png" >&2
        exit 1
    fi
fi

ARCH_SUFFIX=""
if [ "$UNIVERSAL" -eq 1 ]; then
    echo "==> 开始编译 ${APP_NAME} (release, universal: arm64 + x86_64)..."
    swift build -c release --arch arm64 --arch x86_64
    BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
    BIN="${BIN_DIR}/${APP_NAME}"
    ARCH_SUFFIX="-universal"
elif [ -n "$TARGET_ARCH" ]; then
    echo "==> 开始编译 ${APP_NAME} (release, ${TARGET_ARCH})..."
    swift build -c release --arch "$TARGET_ARCH"
    BIN_DIR="$(swift build -c release --arch "$TARGET_ARCH" --show-bin-path)"
    BIN="${BIN_DIR}/${APP_NAME}"
    ARCH_SUFFIX="-${TARGET_ARCH}"
else
    echo "==> 开始编译 ${APP_NAME} (release, native)..."
    swift build -c release
    BIN_DIR="$(swift build -c release --show-bin-path)"
    BIN="${BIN_DIR}/${APP_NAME}"
fi

if [ ! -f "$BIN" ]; then
    echo "错误：未找到编译产物 $BIN" >&2
    exit 1
fi

echo "==> 组装应用包 ${APP_DIR}..."
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$BIN" "$APP_DIR/Contents/MacOS/${APP_NAME}"
chmod +x "$APP_DIR/Contents/MacOS/${APP_NAME}"
cp "Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
cp "Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
cp -R "Resources/en.lproj" "$APP_DIR/Contents/Resources/"
cp -R "Resources/zh-Hans.lproj" "$APP_DIR/Contents/Resources/"
printf 'APPL????' > "$APP_DIR/Contents/PkgInfo"

# SwiftPM 为本地调试添加的绝对框架目录不应留在分发包中。
EXECUTABLE="$APP_DIR/Contents/MacOS/$APP_NAME"
while IFS= read -r path; do
    case "$path" in
        /*/.build/*) install_name_tool -delete_rpath "$path" "$EXECUTABLE" ;;
    esac
done < <(otool -l "$EXECUTABLE" | awk '/cmd LC_RPATH/{getline; getline; sub(/^ *path /,""); sub(/ \(offset [0-9]+\)$/,""); print}' | sort -u)

# 保留框架内的符号链接，从内到外签名，保留下载服务自己的权限。
FRAMEWORK="$APP_DIR/Contents/Frameworks/Sparkle.framework"
SPARKLE="$FRAMEWORK/Versions/B"
mkdir -p "$APP_DIR/Contents/Frameworks"
ditto "$BIN_DIR/Sparkle.framework" "$FRAMEWORK"
cp .build/artifacts/*/Sparkle/LICENSE "$APP_DIR/Contents/Resources/Sparkle-LICENSE.txt"
codesign --force --options runtime --sign "$IDENTITY" "$SPARKLE/XPCServices/Installer.xpc"
codesign --force --options runtime --preserve-metadata=entitlements --sign "$IDENTITY" "$SPARKLE/XPCServices/Downloader.xpc"
codesign --force --options runtime --sign "$IDENTITY" "$SPARKLE/Autoupdate"
codesign --force --options runtime --sign "$IDENTITY" "$SPARKLE/Updater.app"
codesign --force --options runtime --sign "$IDENTITY" "$FRAMEWORK"

echo "==> 使用证书签名：${IDENTITY}"
codesign --force --options runtime \
    --entitlements "Resources/LaunchNova.entitlements" \
    --sign "$IDENTITY" \
    "$APP_DIR"

echo "==> 校验代码签名与架构..."
codesign --verify --deep --strict "$APP_DIR"
lipo -archs "$APP_DIR/Contents/MacOS/${APP_NAME}"

if [ "$INSTALL" -eq 1 ]; then
    echo "==> 安装到 /Applications/${APP_NAME}.app ..."
    pkill -x "$APP_NAME" 2>/dev/null || true
    sleep 0.3
    rm -rf "/Applications/${APP_NAME}.app"
    ditto "$APP_DIR" "/Applications/${APP_NAME}.app"
    echo "已安装到 /Applications/${APP_NAME}.app"
fi

if [ "$MAKE_DMG" -eq 1 ]; then
    DMG_PATH="dist/${APP_NAME}-${VERSION}${ARCH_SUFFIX}.dmg"
    DMG_ROOT="dist/dmgroot"
    echo "==> 打包 DMG：${DMG_PATH}"
    rm -rf "$DMG_ROOT" "$DMG_PATH"
    mkdir -p "$DMG_ROOT"
    ditto "$APP_DIR" "$DMG_ROOT/${APP_NAME}.app"
    ln -s /Applications "$DMG_ROOT/Applications"
    hdiutil create -volname "$APP_NAME" -srcfolder "$DMG_ROOT" -format UDZO -ov "$DMG_PATH"
    rm -rf "$DMG_ROOT"
    echo "已生成 DMG：${DMG_PATH}"
fi

echo "==> 完成！产物路径：${APP_DIR}"
