#!/usr/bin/env bash
set -euo pipefail

# -----------------------------------------------------------------------------
# scripts/package_release.sh
# Empaquetador canónico e instalador local en modo Release para Dictado ApliArte
# -----------------------------------------------------------------------------

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

APP_NAME="DictadoApliArte"
BUNDLE_ID="com.apliarte.dictado"
APP_VERSION="${DICTADO_APP_VERSION:-1.1.0}"
BUILD_NUMBER="${DICTADO_BUILD_NUMBER:-1}"
OUTPUT_DIR="${DICTADO_OUTPUT_DIR:-$REPO_ROOT/build}"
BUNDLE_DIR="$OUTPUT_DIR/${APP_NAME}.app"
TARGET_DIR="${HOME}/Applications"
SKIP_INSTALL=0
if [ "${CI:-false}" = "true" ] || [ "${DICTADO_SKIP_INSTALL:-0}" = "1" ] || [ -n "${DICTADO_OUTPUT_DIR:-}" ]; then
    SKIP_INSTALL=1
fi

echo "==> [1/5] Compilando binario optimizado en modo Release..."
swift build -c release

RELEASE_BIN="$REPO_ROOT/.build/release/${APP_NAME}"
if [ ! -f "$RELEASE_BIN" ]; then
    echo "ERROR: No se encontró el binario compilado en $RELEASE_BIN" >&2
    exit 1
fi

echo "==> [2/5] Generando icono canónico macOS (AppIcon.icns)..."
if [ ! -f "AppIcon.icns" ]; then
    swift scripts/generate_icon.swift
    iconutil -c icns AppIcon.iconset -o AppIcon.icns
    rm -rf AppIcon.iconset
fi

echo "==> [3/5] Creando estructura del bundle macOS (.app)..."
rm -rf "$BUNDLE_DIR"
mkdir -p "$BUNDLE_DIR/Contents/MacOS"
mkdir -p "$BUNDLE_DIR/Contents/Resources"

cp "$RELEASE_BIN" "$BUNDLE_DIR/Contents/MacOS/${APP_NAME}"
chmod +x "$BUNDLE_DIR/Contents/MacOS/${APP_NAME}"
cp "AppIcon.icns" "$BUNDLE_DIR/Contents/Resources/AppIcon.icns"

cat << EOF > "$BUNDLE_DIR/Contents/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>DictadoApliArte</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleName</key>
    <string>Dictado ApliArte</string>
    <key>CFBundleDisplayName</key>
    <string>Dictado ApliArte</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIconName</key>
    <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>Dictado ApliArte requiere acceso al micrófono para grabar y transcribir voz directamente al cursor activo.</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>El reconocimiento de voz de Apple es opcional; el dictado local no depende de este permiso.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>Dictado ApliArte requiere control de eventos para inyectar texto sin alterar el foco de la ventana activa.</string>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
</dict>
</plist>
EOF

echo "==> Firmando bundle con firma estable..."
if [ "${CI:-false}" = "true" ] || [ "${DICTADO_ADHOC_SIGN:-0}" = "1" ]; then
    DEV_ID=""
else
    DEV_ID=$(security find-identity -v -p codesigning 2>/dev/null | grep "Apple Development" | head -n 1 | awk -F '"' '{print $2}' || true)
fi
if [ -n "$DEV_ID" ]; then
    echo "==> Usando identidad Apple Development: $DEV_ID"
    codesign --force --deep -s "$DEV_ID" "$BUNDLE_DIR"
else
    echo "==> Usando firma ad-hoc con requerimiento de identificador..."
    codesign --force --deep -s - -r="designated => identifier \"$BUNDLE_ID\"" "$BUNDLE_DIR"
fi

if [ "$SKIP_INSTALL" = "1" ]; then
    echo "==> [4/5] Omitiendo instalación en /Applications (modo CI / salida personalizada)."
    echo "==> [5/5] Verificando bundle generado…"
    ls -ld "$BUNDLE_DIR"
    file "$BUNDLE_DIR/Contents/MacOS/${APP_NAME}"
    codesign --verify --deep --strict "$BUNDLE_DIR"
    echo "Bundle generado: $BUNDLE_DIR"
    exit 0
fi

echo "==> [4/5] Instalando bundle…"
if [ -w "/Applications" ]; then
    INSTALL_DIR="/Applications"
else
    INSTALL_DIR="$TARGET_DIR"
    mkdir -p "$INSTALL_DIR"
fi

INSTALLED_APP="$INSTALL_DIR/${APP_NAME}.app"
rm -rf "$INSTALLED_APP"
cp -R "$BUNDLE_DIR" "$INSTALLED_APP"
touch "$INSTALLED_APP"

/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$INSTALLED_APP" 2>/dev/null || true

echo "==> [5/5] Verificando instalación…"
ls -ld "$INSTALLED_APP"
file "$INSTALLED_APP/Contents/MacOS/${APP_NAME}"
echo "Ubicación instalada: $INSTALLED_APP"
