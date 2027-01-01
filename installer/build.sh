#!/bin/bash -e
# Build the Shunt 3D installer for the current platform.
#
#   installer/build.sh
#
# Downloads the matching Godot editor and export templates into .godot-ci/
# (or uses $GODOT / $GODOT_TEMPLATES_TPZ if set), exports the release build,
# then packages it: a signed + notarized .pkg on macOS, a signed Inno Setup
# installer on Windows, a tar.gz on Linux. Results land in bin/.
#
# Signing is optional and skipped when the credentials are absent:
#   macOS:   APPLICATION / INSTALLER (base64 .p12), APPLE_USER / APPLE_PASS
#   Windows: AZURE_TENANT_ID / AZURE_CLIENT_ID / AZURE_CLIENT_SECRET
set -x

cd "$(dirname "$0")/.."
ROOT=$(pwd)

GAME="Shunt 3D"          # app / exe name
SHORT="Shunt3D"          # file-name-safe name
BUNDLE_ID="com.socalabs.shunt3d"
GODOT_VER="${GODOT_VER:-4.6.1}"
VERSION=$(cat "$ROOT/VERSION")
VERSION4="${VERSION}.0"

if [ "$(uname)" = "Darwin" ]; then
  PLATFORM="macOS"
elif [ "$(expr substr "$(uname -s)" 1 5)" = "Linux" ]; then
  PLATFORM="linux"
else
  PLATFORM="win"
fi

DL="$ROOT/.godot-ci"
mkdir -p "$DL"
BASE="https://github.com/godotengine/godot-builds/releases/download/${GODOT_VER}-stable"

fetch () {  # url dest
  if [ ! -f "$2" ]; then
    curl -sSL --retry 3 -o "$2" "$1"
  fi
}

extract () {  # zip dest-dir [members...]
  local zip="$1" dest="$2"
  shift 2
  if command -v unzip >/dev/null 2>&1; then
    unzip -q -o "$zip" "$@" -d "$dest"
  else
    7z x -y -o"$dest" "$zip" "$@" >/dev/null
  fi
}

############################################################
# Godot editor + export templates
############################################################
ROOT_NATIVE="$ROOT"
case "$PLATFORM" in
  macOS)
    if [ -z "${GODOT:-}" ]; then
      fetch "$BASE/Godot_v${GODOT_VER}-stable_macos.universal.zip" "$DL/godot.zip"
      [ -x "$DL/Godot.app/Contents/MacOS/Godot" ] || extract "$DL/godot.zip" "$DL"
      GODOT="$DL/Godot.app/Contents/MacOS/Godot"
    fi
    TEMPLATES_DIR="$HOME/Library/Application Support/Godot/export_templates/${GODOT_VER}.stable"
    TEMPLATE_MEMBERS=("templates/macos.zip")
    ;;
  linux)
    if [ -z "${GODOT:-}" ]; then
      fetch "$BASE/Godot_v${GODOT_VER}-stable_linux.x86_64.zip" "$DL/godot.zip"
      [ -x "$DL/Godot_v${GODOT_VER}-stable_linux.x86_64" ] || extract "$DL/godot.zip" "$DL"
      GODOT="$DL/Godot_v${GODOT_VER}-stable_linux.x86_64"
      chmod +x "$GODOT"
    fi
    TEMPLATES_DIR="$HOME/.local/share/godot/export_templates/${GODOT_VER}.stable"
    TEMPLATE_MEMBERS=("templates/linux_release.x86_64" "templates/linux_debug.x86_64")
    ;;
  win)
    ROOT_NATIVE=$(cygpath -m "$ROOT")
    if [ -z "${GODOT:-}" ]; then
      fetch "$BASE/Godot_v${GODOT_VER}-stable_win64.exe.zip" "$DL/godot.zip"
      [ -f "$DL/Godot_v${GODOT_VER}-stable_win64_console.exe" ] || extract "$DL/godot.zip" "$DL"
      GODOT="$DL/Godot_v${GODOT_VER}-stable_win64_console.exe"
    fi
    APPDATA_U=$(cygpath "$APPDATA")
    TEMPLATES_DIR="$APPDATA_U/Godot/export_templates/${GODOT_VER}.stable"
    TEMPLATE_MEMBERS=("templates/windows_release_x86_64.exe" "templates/windows_debug_x86_64.exe"
                      "templates/windows_release_x86_64_console.exe" "templates/windows_debug_x86_64_console.exe")
    # rcedit lets Godot stamp the icon and version resources into the exe.
    fetch "https://github.com/electron/rcedit/releases/download/v2.0.0/rcedit-x64.exe" "$DL/rcedit-x64.exe"
    mkdir -p "$APPDATA_U/Godot"
    ES="$APPDATA_U/Godot/editor_settings-${GODOT_VER%.*}.tres"
    if [ ! -f "$ES" ] || ! grep -q "export/windows/rcedit" "$ES"; then
      printf '[gd_resource type="EditorSettings" format=3]\n\n[resource]\nexport/windows/rcedit = "%s"\n' \
             "$(cygpath -m "$DL/rcedit-x64.exe")" > "$ES"
    fi
    ;;
esac

if [ ! -f "$TEMPLATES_DIR/version.txt" ]; then
  TPZ="${GODOT_TEMPLATES_TPZ:-$DL/templates.tpz}"
  fetch "$BASE/Godot_v${GODOT_VER}-stable_export_templates.tpz" "$TPZ"
  rm -Rf "${DL:?}/tpl"
  extract "$TPZ" "$DL/tpl" "templates/version.txt" "${TEMPLATE_MEMBERS[@]}"
  mkdir -p "$TEMPLATES_DIR"
  cp "$DL/tpl/templates/"* "$TEMPLATES_DIR/"
fi

############################################################
# Stamp the version into the presets, import, export
############################################################
cd "$ROOT"
cp export_presets.cfg "$DL/export_presets.cfg.orig"
trap 'cp "$DL/export_presets.cfg.orig" "$ROOT/export_presets.cfg"' EXIT
sed -i.bak \
  -e "s|^application/short_version=.*|application/short_version=\"$VERSION\"|" \
  -e "s|^application/version=.*|application/version=\"$VERSION\"|" \
  -e "s|^application/file_version=.*|application/file_version=\"$VERSION4\"|" \
  -e "s|^application/product_version=.*|application/product_version=\"$VERSION4\"|" \
  export_presets.cfg
rm -f export_presets.cfg.bak

rm -Rf "${ROOT:?}/installer/${PLATFORM:?}/bin" "${ROOT:?}/bin"
mkdir -p "$ROOT/installer/$PLATFORM/bin" "$ROOT/bin"

"$GODOT" --headless --path "$ROOT_NATIVE" --import

export_release () {  # preset out-path
  "$GODOT" --headless --path "$ROOT_NATIVE" --export-release "$1" "$2"
  [ -e "$2" ] || { echo "Export of preset '$1' produced nothing at $2"; exit 1; }
}

############################################################
# macOS — pkgbuild + productbuild, install to /Applications
############################################################
if [ "$PLATFORM" = "macOS" ]; then
  TEAM_ID="${TEAM_ID:-3FS7DJDG38}"
  DEV_APP_ID="${DEV_APP_ID:-Developer ID Application: Roland Rabien (${TEAM_ID})}"
  DEV_INST_ID="${DEV_INST_ID:-Developer ID Installer: Roland Rabien (${TEAM_ID})}"

  # Bootstrap a temp keychain from base64-encoded p12 secrets when running in CI.
  if [ -n "${APPLICATION:-}" ] && [ -n "${INSTALLER:-}" ]; then
    KC_PASS="${KEYCHAIN_PASSWORD:-nr4aGPyz}"
    P12_PASS="${P12_PASSWORD:-aym9PKWB}"

    security create-keychain -p "$KC_PASS" Keys.keychain || true

    echo "$APPLICATION" | base64 -D -o /tmp/Application.p12
    echo "$INSTALLER"   | base64 -D -o /tmp/Installer.p12

    security import /tmp/Application.p12 -t agg -k Keys.keychain -P "$P12_PASS" -A -T /usr/bin/codesign
    security import /tmp/Installer.p12   -t agg -k Keys.keychain -P "$P12_PASS" -A -T /usr/bin/productsign

    security list-keychains -s Keys.keychain
    security default-keychain -s Keys.keychain
    security unlock-keychain -p "$KC_PASS" Keys.keychain
    security set-keychain-settings -l -u -t 13600 Keys.keychain
    security set-key-partition-list -S apple-tool:,apple: -s -k "$KC_PASS" Keys.keychain
  fi

  STAGE="$ROOT/installer/macOS/bin/stage"
  PKG_DIR="$ROOT/installer/macOS/bin/pkgs"
  mkdir -p "$STAGE/app" "$PKG_DIR"

  export_release "macOS" "$STAGE/app/$GAME.app"

  if security find-identity -v -p codesigning | grep -q "$DEV_APP_ID"; then
    codesign -s "$DEV_APP_ID" --options=runtime --timestamp --force --deep \
             --entitlements "$ROOT/installer/macOS/entitlements.plist" -v "$STAGE/app/$GAME.app"
  else
    echo "Skipping codesign — Developer ID Application not in keychain"
  fi

  pkgbuild --root "$STAGE/app" \
           --install-location "/Applications" \
           --identifier "${BUNDLE_ID}.app.pkg" \
           --version "$VERSION" \
           --scripts "$ROOT/installer/macOS/scripts" \
           "$PKG_DIR/app.pkg"

  cp "$ROOT/installer/macOS/welcome.txt" "$PKG_DIR/welcome.txt"

  PKG_OUT="$ROOT/installer/macOS/bin/${SHORT}.pkg"

  productbuild --distribution "$ROOT/installer/macOS/distribution.xml" \
               --package-path "$PKG_DIR" \
               --resources "$PKG_DIR" \
               --version "$VERSION" \
               "$PKG_OUT.unsigned"

  PKG_SIGNED=0
  if security find-identity -v | grep -q "$DEV_INST_ID"; then
    productsign --sign "$DEV_INST_ID" "$PKG_OUT.unsigned" "$PKG_OUT"
    rm "$PKG_OUT.unsigned"
    PKG_SIGNED=1
  else
    echo "Skipping productsign — Developer ID Installer not in keychain"
    mv "$PKG_OUT.unsigned" "$PKG_OUT"
  fi

  if [ "$PKG_SIGNED" != "1" ]; then
    echo "Skipping notarization — package is not signed"
  elif [ -n "${APPLE_USER:-}" ] && [ -n "${APPLE_PASS:-}" ]; then
    xcrun notarytool submit --verbose \
      --apple-id "$APPLE_USER" --password "$APPLE_PASS" --team-id "$TEAM_ID" \
      --wait --timeout 30m "$PKG_OUT"
    xcrun stapler staple "$PKG_OUT"
  else
    echo "Skipping notarization — APPLE_USER / APPLE_PASS not set"
  fi

  cp "$PKG_OUT" "$ROOT/bin/"

############################################################
# Linux — single executable with the pack embedded, tar.gz
############################################################
elif [ "$PLATFORM" = "linux" ]; then
  STAGE="$ROOT/installer/linux/bin/stage/$SHORT"
  mkdir -p "$STAGE"

  export_release "Linux" "$STAGE/$SHORT.x86_64"
  chmod +x "$STAGE/$SHORT.x86_64"
  cp "$ROOT/LICENSE" "$STAGE/"

  cd "$ROOT/installer/linux/bin/stage"
  tar -czf "$ROOT/bin/${SHORT}_Linux.tar.gz" "$SHORT"

############################################################
# Windows — Inno Setup, install to Program Files + Azure signing
############################################################
else
  STAGE="$ROOT/installer/win/bin"
  mkdir -p "$STAGE/app"

  export_release "Windows" "$(cygpath -m "$STAGE/app/$GAME.exe")"

  # Sign via Microsoft Trusted Signing.
  uuid_re='^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
  WIN_SIGN=0
  if [ -n "${AZURE_TENANT_ID:-}" ] || [ -n "${AZURE_CLIENT_ID:-}" ] || [ -n "${AZURE_CLIENT_SECRET:-}" ]; then
    if   [[ ! "${AZURE_TENANT_ID:-}" =~ $uuid_re ]]; then
      echo "ERROR: AZURE_TENANT_ID is not a valid GUID — set the secret on the repo or unset all three to skip signing."; exit 1
    elif [[ ! "${AZURE_CLIENT_ID:-}" =~ $uuid_re ]]; then
      echo "ERROR: AZURE_CLIENT_ID is not a valid GUID — set the secret on the repo or unset all three to skip signing."; exit 1
    elif [ -z "${AZURE_CLIENT_SECRET:-}" ]; then
      echo "ERROR: AZURE_CLIENT_SECRET is empty — set the secret on the repo or unset all three to skip signing."; exit 1
    else
      WIN_SIGN=1
    fi
  fi

  if [ "$WIN_SIGN" = "1" ]; then
    SIGNTOOL=$(ls -1 "/c/Program Files (x86)/Windows Kits/10/bin/"*/x64/signtool.exe 2>/dev/null | sort | tail -1)
    if [ -z "$SIGNTOOL" ]; then
      echo "signtool.exe not found in Windows Kits"; exit 1
    fi

    TOOLS_DIR="$STAGE/_signingtools"
    mkdir -p "$TOOLS_DIR"
    nuget install Microsoft.Trusted.Signing.Client -Version 1.0.86 \
                  -OutputDirectory "$TOOLS_DIR" -ExcludeVersion -NonInteractive
    DLIB="$TOOLS_DIR/Microsoft.Trusted.Signing.Client/bin/x64/Azure.CodeSigning.Dlib.dll"
    METADATA="$ROOT/installer/win/metadata.json"

    sign_file () {
      "$SIGNTOOL" sign -v -fd SHA256 \
        -tr "http://timestamp.acs.microsoft.com" -td SHA256 \
        -dlib "$DLIB" -dmdf "$METADATA" "$1"
    }

    sign_file "$STAGE/app/$GAME.exe"
  else
    echo "Skipping Windows binary signing — Azure secrets not set"
  fi

  cd "$ROOT/installer/win"
  ISCC="/c/Program Files (x86)/Inno Setup 6/ISCC.exe"
  if [ ! -f "$ISCC" ]; then
    ISCC="/c/Program Files/Inno Setup 6/ISCC.exe"
  fi
  # Leading `//` keeps MSYS from turning `/D...` into a drive path.
  "$ISCC" "//DGameVersion=$VERSION" "$ROOT/installer/win/Shunt3D.iss"

  EXE_OUT="$ROOT/installer/win/bin/${SHORT}.exe"

  if [ "$WIN_SIGN" = "1" ]; then
    sign_file "$EXE_OUT"
  fi

  cp "$EXE_OUT" "$ROOT/bin/"
fi

ls -la "$ROOT/bin"
