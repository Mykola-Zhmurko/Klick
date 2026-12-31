#!/usr/bin/env bash
# Generate / refresh appcast.xml with a new Sparkle release item.
#
# Pulls version + build from the project, signs the DMG with the Sparkle
# EdDSA private key (stored in the login keychain by `sign_update --generate`),
# and writes a single-item appcast.xml pointing at a downloadable URL.
#
# Usage:
#   scripts/generate-appcast.sh dist/OpenClicky-1.1.0-7.dmg
#   scripts/generate-appcast.sh dist/OpenClicky-1.1.0-7.dmg \
#       https://github.com/jasonkneen/openclicky/releases/download/v1.1.0/OpenClicky-1.1.0-7.dmg
#
# If you omit the URL, the script uses a GitHub Releases convention based
# on the version tag.

set -euo pipefail

cd "$(dirname "$0")/.."

EXPECTED_DOWNLOAD_HOST="github.com"

xml_escape() {
    printf '%s' "$1" | sed \
        -e 's/&/\&amp;/g' \
        -e 's/</\&lt;/g' \
        -e 's/>/\&gt;/g' \
        -e 's/"/\&quot;/g' \
        -e "s/'/\\&apos;/g"
}

validate_download_url() {
    local url="$1"
    if [[ -z "$url" || "$url" =~ [[:space:][:cntrl:]\"\'\<\>] ]]; then
        echo "ERROR: Invalid DOWNLOAD_URL rejected." >&2
        return 1
    fi

    local pattern='^https://([A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?\.)+[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?/[^[:space:][:cntrl:]]+$'
    if [[ ! "$url" =~ $pattern ]]; then
        echo "ERROR: DOWNLOAD_URL must be a valid https:// URL without userinfo or custom port." >&2
        return 1
    fi

    local remainder="${url#https://}"
    local host="${remainder%%[/?#]*}"
    local host_lower
    host_lower=$(printf '%s' "$host" | tr '[:upper:]' '[:lower:]')

    if [[ "$host_lower" != "$EXPECTED_DOWNLOAD_HOST" ]]; then
        echo "ERROR: DOWNLOAD_URL host must be ${EXPECTED_DOWNLOAD_HOST}, got: ${host}" >&2
        return 1
    fi
    return 0
}

# Resolve Sparkle's sign_update binary from fixed explicit paths only.
# Never search DerivedData or PATH.
resolve_sign_update() {
    if [[ -n "${SPARKLE_SIGN_UPDATE:-}" ]]; then
        local candidate="$SPARKLE_SIGN_UPDATE"
        if [[ "$candidate" == /* && -f "$candidate" && -x "$candidate" ]]; then
            echo "$candidate"
            return 0
        fi
        echo "ERROR: SPARKLE_SIGN_UPDATE must point to an absolute executable file." >&2
        return 1
    fi

    local fixed_path
    for fixed_path in /opt/homebrew/bin/sign_update /usr/local/bin/sign_update; do
        if [[ -f "$fixed_path" && -x "$fixed_path" ]]; then
            echo "$fixed_path"
            return 0
        fi
    done

    echo "ERROR: Could not find Sparkle's sign_update tool at /opt/homebrew/bin/sign_update or /usr/local/bin/sign_update." >&2
    echo "       Install via: brew install --cask sparkle" >&2
    echo "       Or set SPARKLE_SIGN_UPDATE to an explicit absolute path." >&2
    return 1
}

DMG_PATH="${1:-}"
DOWNLOAD_URL="${2:-}"

if [[ -z "$DMG_PATH" || ! -f "$DMG_PATH" ]]; then
    echo "Usage: $0 <dmg-path> [download-url]" >&2
    exit 64
fi

PROJECT="cursor-buddy.xcodeproj/project.pbxproj"
VERSION=$(grep -m1 "MARKETING_VERSION" "$PROJECT" | sed -E 's/.*MARKETING_VERSION = ([^;]+);.*/\1/' | tr -d ' ')
BUILD=$(xcrun agvtool what-version -terse 2>/dev/null | tail -1 | tr -d ' ')
MINIMUM_MACOS=$(grep -m1 "MACOSX_DEPLOYMENT_TARGET" "$PROJECT" | sed -E 's/.*MACOSX_DEPLOYMENT_TARGET = ([^;]+);.*/\1/' | tr -d ' ')

if [[ -z "$DOWNLOAD_URL" ]]; then
    DOWNLOAD_URL="https://github.com/jasonkneen/openclicky/releases/download/v${VERSION}/$(basename "$DMG_PATH")"
fi

if ! validate_download_url "$DOWNLOAD_URL"; then
    exit 1
fi

SIGN_UPDATE=$(resolve_sign_update) || exit 1

echo "==> Using sign_update: $SIGN_UPDATE"
SIG_OUTPUT=$("$SIGN_UPDATE" "$DMG_PATH")
ED_SIG=$(echo "$SIG_OUTPUT" | grep -oE 'sparkle:edSignature="[^"]+"' | sed -E 's/.*"([^"]+)".*/\1/')
LENGTH=$(echo "$SIG_OUTPUT" | grep -oE 'length="[0-9]+"' | sed -E 's/.*"([0-9]+)".*/\1/')

if [[ -z "$ED_SIG" || -z "$LENGTH" ]]; then
    echo "ERROR: sign_update did not return a usable signature. Raw output:" >&2
    echo "$SIG_OUTPUT" >&2
    echo "" >&2
    echo "If this is your first release, generate the keypair once:" >&2
    echo "  $SIGN_UPDATE --generate-keypair" >&2
    echo "Then update SUPublicEDKey in cursor-buddy/Info.plist with the printed public key." >&2
    exit 1
fi

PUB_DATE=$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')

VERSION_XML=$(xml_escape "$VERSION")
BUILD_XML=$(xml_escape "$BUILD")
MINIMUM_MACOS_XML=$(xml_escape "$MINIMUM_MACOS")
DOWNLOAD_URL_XML=$(xml_escape "$DOWNLOAD_URL")
LENGTH_XML=$(xml_escape "$LENGTH")
ED_SIG_XML=$(xml_escape "$ED_SIG")
PUB_DATE_XML=$(xml_escape "$PUB_DATE")

echo "==> Writing appcast.xml"
cat > appcast.xml <<XML
<?xml version="1.0" standalone="yes"?>
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0">
    <channel>
        <title>OpenClicky Updates</title>
        <link>https://github.com/jasonkneen/openclicky</link>
        <description>OpenClicky direct-distribution updates.</description>
        <language>en</language>
        <item>
            <title>OpenClicky ${VERSION_XML}</title>
            <pubDate>${PUB_DATE_XML}</pubDate>
            <sparkle:version>${BUILD_XML}</sparkle:version>
            <sparkle:shortVersionString>${VERSION_XML}</sparkle:shortVersionString>
            <sparkle:minimumSystemVersion>${MINIMUM_MACOS_XML}</sparkle:minimumSystemVersion>
            <enclosure
                url="${DOWNLOAD_URL_XML}"
                length="${LENGTH_XML}"
                type="application/octet-stream"
                sparkle:edSignature="${ED_SIG_XML}"/>
        </item>
    </channel>
</rss>
XML

echo "Done."
echo ""
echo "appcast.xml now points at: ${DOWNLOAD_URL}"
echo ""
echo "Next steps:"
echo "  1. Upload ${DMG_PATH} to the GitHub release v${VERSION} (or whatever host the URL points at)."
echo "  2. git add appcast.xml cursor-buddy.xcodeproj/project.pbxproj"
echo "  3. git commit -m \"Release ${VERSION} (build ${BUILD})\""
echo "  4. git tag v${VERSION} && git push && git push --tags"
