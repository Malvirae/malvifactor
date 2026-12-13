#!/usr/bin/env bash
# Builds an unsigned Release .ipa of MalviFactor for SideStore / AltStore sideloading.
# Must be run on macOS with Xcode & CocoaPods installed.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
FRONTEND_DIR="$REPO_ROOT/frontend"
IOS_DIR="$FRONTEND_DIR/ios"
OUTPUT_DIR="$FRONTEND_DIR/build/ios/ipa"
IPA_NAME="MalviFactor-ios-unsigned.ipa"
IPA_PATH="$OUTPUT_DIR/$IPA_NAME"

for tool in flutter pod zip; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "Erreur : outil requis '$tool' introuvable dans le PATH." >&2
    exit 1
  fi
done

echo "==> [1/4] flutter pub get"
cd "$FRONTEND_DIR"
flutter pub get

echo "==> [2/4] pod install (iOS)"
cd "$IOS_DIR"
pod install || pod install --repo-update

echo "==> [3/4] flutter build ios --release --no-codesign"
cd "$FRONTEND_DIR"
flutter build ios --release --no-codesign

RUNNER_APP="$FRONTEND_DIR/build/ios/iphoneos/Runner.app"
if [ ! -d "$RUNNER_APP" ]; then
  echo "Erreur : bundle introuvable dans $RUNNER_APP" >&2
  exit 1
fi

echo "==> [4/4] Packaging $IPA_NAME"
rm -rf "$OUTPUT_DIR"
mkdir -p "$OUTPUT_DIR"

STAGING_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGING_DIR"' EXIT

mkdir -p "$STAGING_DIR/Payload"
cp -R "$RUNNER_APP" "$STAGING_DIR/Payload/Runner.app"
rm -rf "$STAGING_DIR/Payload/Runner.app/_CodeSignature"

(
  cd "$STAGING_DIR"
  zip -qry "$IPA_PATH" Payload
)

SIZE_BYTES="$(wc -c < "$IPA_PATH" | tr -d '[:space:]')"
SHA256="$(shasum -a 256 "$IPA_PATH" | awk '{print $1}')"

echo "IPA non signé généré avec succès :"
echo "  Chemin : $IPA_PATH"
echo "  Taille : $SIZE_BYTES octets"
echo "  SHA256 : $SHA256"
