#!/usr/bin/env bash
# Builds the Apolo release APK signed so that EVERY existing install can update
# in place, without uninstalling:
#   - v0.0.1 was signed with the Android *debug* key (legacy key).
#   - v0.0.2 / v0.0.3 were signed with a key whose password was lost
#     (android/keys_archive/apolo-release-0.0.2.jks). Those installs must be
#     uninstalled ONE last time; their backup is restored automatically.
#   - v0.0.4+ are signed with the permanent key android/app/apolo-upload.jks.
# The APK is re-signed with APK Signature Scheme v3 key rotation (legacy debug
# -> permanent, proven by a lineage file), so 0.0.1 installs on Android 9+
# update in place. Android 7/8 use the v2 signature (legacy key).
#
# Required (never commit them; back them up somewhere safe):
#   android/key.properties              -> official key (storeFile, passwords, alias)
#   android/apolo-legacy-debug.keystore -> copy of ~/.android/debug.keystore
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ANDROID="$ROOT/android"
PROPS="$ANDROID/key.properties"
LEGACY_KS="$ANDROID/apolo-legacy-debug.keystore"
LINEAGE="$ANDROID/apolo-signing.lineage"
SDK="${ANDROID_HOME:-$HOME/Android/Sdk}"
APKSIGNER="$(ls -d "$SDK"/build-tools/*/apksigner | sort -V | tail -1)"

# SHA-256 of the certificates already shipped to users. Do not change these.
OFFICIAL_SHA256="29fe610381ab32e68975bc7c6457eb6bbab5a8f2dcc063ce5f8ecab81e187d45"
LEGACY_SHA256="a1b3c74fba3d793151120a51794b869d84ea8730f086aa102438db278eb19549"

die() { echo "ERROR: $*" >&2; exit 1; }
prop() { grep -E "^$1=" "$PROPS" | head -1 | cut -d= -f2-; }

[[ -f "$PROPS" ]] || die "Falta $PROPS"
[[ -f "$LEGACY_KS" ]] || die "Falta $LEGACY_KS (copia de ~/.android/debug.keystore)"

STORE_FILE="$(prop storeFile)"
STORE_PASS="$(prop storePassword)"
KEY_PASS="$(prop keyPassword)"
KEY_ALIAS="$(prop keyAlias)"
if [[ -f "$ANDROID/app/$STORE_FILE" ]]; then KS="$ANDROID/app/$STORE_FILE"
elif [[ -f "$ANDROID/$STORE_FILE" ]]; then KS="$ANDROID/$STORE_FILE"
elif [[ -f "$STORE_FILE" ]]; then KS="$STORE_FILE"
else die "No se encontró el keystore '$STORE_FILE'"; fi

cert_sha() { # keystore storepass alias
  keytool -exportcert -keystore "$1" -storepass "$2" -alias "$3" 2>/dev/null \
    | sha256sum | cut -d' ' -f1
}

GOT="$(cert_sha "$KS" "$STORE_PASS" "$KEY_ALIAS")" \
  || die "No se pudo abrir $KS (¿contraseña o alias incorrectos?)"
[[ "$GOT" == "$OFFICIAL_SHA256" ]] || die "El keystore $KS NO es la llave oficial de Apolo.
  esperado: $OFFICIAL_SHA256
  obtenido: $GOT
Firmar con otra llave rompe las actualizaciones. Corrige android/key.properties."
[[ "$(cert_sha "$LEGACY_KS" android androiddebugkey)" == "$LEGACY_SHA256" ]] \
  || die "$LEGACY_KS no es la llave debug con la que se firmó la v0.0.1"

OFFICIAL_SIGNER=(--ks "$KS" --ks-pass "pass:$STORE_PASS" --ks-key-alias "$KEY_ALIAS" --key-pass "pass:$KEY_PASS")
LEGACY_SIGNER=(--ks "$LEGACY_KS" --ks-pass pass:android --ks-key-alias androiddebugkey --key-pass pass:android)

if [[ ! -f "$LINEAGE" ]]; then
  echo "==> Creando linaje de rotación (debug -> oficial)"
  "$APKSIGNER" rotate --out "$LINEAGE" --old-signer "${LEGACY_SIGNER[@]}" --new-signer "${OFFICIAL_SIGNER[@]}"
fi

echo "==> flutter build apk --release"
cd "$ROOT"
flutter build apk --release

VERSION="$(grep -E '^version:' pubspec.yaml | awk '{print $2}' | cut -d+ -f1)"
IN="$ROOT/build/app/outputs/flutter-apk/app-release.apk"
mkdir -p "$ROOT/dist"
OUT="$ROOT/dist/apolo-music-v$VERSION.apk"

echo "==> Firmando con rotación de llave"
"$APKSIGNER" sign "${LEGACY_SIGNER[@]}" --next-signer "${OFFICIAL_SIGNER[@]}" \
  --lineage "$LINEAGE" --rotation-min-sdk-version 28 --out "$OUT" "$IN"
rm -f "$OUT.idsig"

echo "==> Verificando"
"$APKSIGNER" verify -v --print-certs "$OUT" | grep -E "Verified using v[23] |SHA-256"
"$APKSIGNER" verify --print-certs "$OUT" | grep -q "$OFFICIAL_SHA256" \
  || die "El APK final no está firmado con la llave oficial"
echo
echo "Listo: $OUT"
