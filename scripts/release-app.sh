#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."

identity="${AUTOCOMPLETE_SIGNING_IDENTITY:-}"
if [[ "$identity" != "Developer ID Application: "* ]]; then
    print -u2 "Set AUTOCOMPLETE_SIGNING_IDENTITY to the full Developer ID Application certificate name."
    exit 1
fi
identities=$(security find-identity -v -p codesigning)
if ! grep -Fq "\"$identity\"" <<< "$identities"; then
    print -u2 "The requested Developer ID Application signing identity is missing or invalid."
    exit 1
fi

profile="${QUAERO_NOTARY_PROFILE:-quaero-notary}"
xcrun notarytool history --keychain-profile "$profile" --output-format json >/dev/null

mkdir -p dist
stage=$(mktemp -d "$PWD/dist/.quaero-release.XXXXXX")
trap 'rm -rf "$stage"' EXIT

QUAERO_BUILD_OUTPUT="$stage" ./scripts/build-app.sh --arch arm64 --arch x86_64
app="$stage/Quaero.app"
architectures=$(xcrun lipo -archs "$app/Contents/MacOS/Quaero")
if [[ " $architectures " != *" arm64 "* || " $architectures " != *" x86_64 "* ]]; then
    print -u2 "Expected a universal executable, found: $architectures"
    exit 1
fi
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
zip_name="Quaero-$version-macOS-universal.zip"

# Submit a ZIP, staple the ticket to the app, and package the stapled copy.
ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/submission.zip"
result="$stage/notary-result.json"
if ! xcrun notarytool submit "$stage/submission.zip" --keychain-profile "$profile" --wait --output-format json > "$result"; then
    cat "$result" >&2
    exit 1
fi
cat "$result"
status=$(plutil -extract status raw "$result")
if [[ "$status" != Accepted ]]; then
    submission=$(plutil -extract id raw "$result")
    xcrun notarytool log "$submission" --keychain-profile "$profile" >&2
    exit 1
fi

xcrun stapler staple "$app"
ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/$zip_name"
ditto -x -k "$stage/$zip_name" "$stage/verify"
verified_app="$stage/verify/Quaero.app"
xcrun stapler validate "$verified_app"
codesign --verify --deep --strict --verbose=2 "$verified_app"
spctl --assess --type execute --verbose=2 "$verified_app"
mv "$stage/$zip_name" "dist/$zip_name"
print "Ready for GitHub Releases: $PWD/dist/$zip_name"
