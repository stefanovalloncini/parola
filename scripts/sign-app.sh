#!/bin/bash
# Signs a Release Parola.app from the inside out, with the hardened runtime and a secure timestamp.
# Usage: scripts/sign-app.sh <Parola.app> <identity SHA-1> [team ID] [provisioning profile]
# With a profile the app gets the rights to iCloud and to pushes, which macOS grants only to an app that carries one.
# Without a team ID the identity is a certificate of our own, for a preview (RELEASING.md, Without a Developer ID certificate).
set -euo pipefail

app="${1:?usage: scripts/sign-app.sh <Parola.app> <identity SHA-1> [team ID]}"
identity="${2:?usage: scripts/sign-app.sh <Parola.app> <identity SHA-1> [team ID]}"
team="${3:-}"
profile="${4:-}"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
buddy=/usr/libexec/PlistBuddy
groups=":com.apple.security.application-groups"

sign() {
  codesign --force --options runtime --timestamp --sign "$identity" "$@" 2>&1 | { grep -v ': replacing existing signature$' || true; }
}

# Signs $1 with the entitlements the build gave it; the shared container's name starts with the team that signs.
sign_with_rights() {
  local item="$1" rights="$work/rights.plist" group
  shift
  codesign -d --entitlements - --xml "$item" > "$rights" 2>/dev/null
  if [ ! -s "$rights" ]; then
    sign "$@" "$item"
    return
  fi
  if $buddy -c "Print $groups" "$rights" >/dev/null 2>&1; then
    $buddy -c "Delete $groups" "$rights"
    if [ -n "$team" ]; then
      group="$($buddy -c "Print :ParolaAppGroupName" "$item/Contents/Info.plist")"
      $buddy -c "Add $groups array" -c "Add $groups:0 string $team.$group" "$rights"
    fi
  fi
  if [ -z "$team" ] && [ "$item" = "$app" ]; then allow_own_frameworks "$rights"; fi
  if [ -n "$profile" ] && [ "$item" = "$app" ]; then allow_sync "$rights"; fi
  sign --entitlements "$rights" "$@" "$item"
}

# The hardened runtime loads only frameworks of the same team, and a certificate of our own has none.
allow_own_frameworks() {
  $buddy -c "Add :com.apple.security.cs.disable-library-validation bool true" "$1" >/dev/null
}

allow_sync() {
  local held="$work/profile.plist" info="$app/Contents/Info.plist" container id pushes environment=Production
  security cms -D -i "$profile" -o "$held"
  container="$($buddy -c "Print :ParolaCloudContainer" "$info")"
  id="$($buddy -c "Print :CFBundleIdentifier" "$info")"
  pushes="$($buddy -c "Print :Entitlements:com.apple.developer.aps-environment" "$held")"
  [ "$pushes" = production ] || environment=Development
  [ -n "$container" ] || { echo "✘ The app names no iCloud container, so it needs no profile." >&2; exit 1; }
  if [ "$($buddy -c "Print :Entitlements:com.apple.application-identifier" "$held")" != "$team.$id" ]; then
    echo "✘ The profile is for another app than $team.$id." >&2
    exit 1
  fi
  $buddy -c "Add :com.apple.application-identifier string $team.$id" \
    -c "Add :com.apple.developer.team-identifier string $team" \
    -c "Add :com.apple.developer.aps-environment string $pushes" \
    -c "Add :com.apple.developer.icloud-container-environment string $environment" \
    -c "Add :com.apple.developer.icloud-services array" -c "Add :com.apple.developer.icloud-services:0 string CloudKit" \
    -c "Add :com.apple.developer.icloud-container-identifiers array" \
    -c "Add :com.apple.developer.icloud-container-identifiers:0 string $container" "$1"
  cp "$profile" "$app/Contents/embedded.provisionprofile"
}

xattr -cr "$app"

sparkle="$app/Contents/Frameworks/Sparkle.framework"
# The commands from Sparkle's guide: only the downloader keeps its entitlements.
sign "$sparkle/Versions/B/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$sparkle/Versions/B/XPCServices/Downloader.xpc"
sign "$sparkle/Versions/B/Autoupdate"
sign "$sparkle/Versions/B/Updater.app"
sign "$sparkle"
sign "$app/Contents/Frameworks/llama.framework"

sign_with_rights "$app/Contents/Helpers/parola"
sign_with_rights "$app/Contents/Helpers/parola-mcp"

helper="$app/Contents/XPCServices/ParolaHelper.xpc"
if [ -n "$team" ]; then
  sign "$helper"
else
  echo '<plist version="1.0"><dict/></plist>' > "$work/helper.plist"
  allow_own_frameworks "$work/helper.plist"
  sign --entitlements "$work/helper.plist" "$helper"
  # Without a team the widgets have no container to read from.
  rm -rf "$app/Contents/PlugIns/ParolaWidgets.appex"
fi

for extension in "$app"/Contents/PlugIns/*.appex; do sign_with_rights "$extension"; done

if [ -n "$team" ]; then
  sign_with_rights "$app"
else
  # macOS ties permissions and saved keys to this rule. It also accepts the Developer ID to come, so they outlive the change.
  id="$($buddy -c "Print :CFBundleIdentifier" "$app/Contents/Info.plist")"
  developer_id='anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] and certificate leaf[field.1.2.840.113635.100.6.1.13]'
  sign_with_rights "$app" -r="designated => identifier \"$id\" and (certificate leaf = H\"$identity\" or ($developer_id and certificate leaf[subject.CN] = \"Developer ID Application: Stefano Valloncini\"*))"
fi

codesign --verify --deep --strict "$app"
