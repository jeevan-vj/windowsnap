#!/usr/bin/env bash
set -euo pipefail

# Universal Binary Build Script for WindowSnap
# Builds for both Apple Silicon (ARM64) and Intel (x86_64)

APP_NAME="WindowSnap"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/.build"
UNIVERSAL_DIR="$BUILD_DIR/universal"
RELEASE_CONFIG="release"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

echo -e "${BLUE}════════════════════════════════════════════════════════${NC}"
echo -e "${BLUE}   WindowSnap Universal Binary Build Script${NC}"
echo -e "${BLUE}   Building for Apple Silicon (ARM64) + Intel (x86_64)${NC}"
echo -e "${BLUE}════════════════════════════════════════════════════════${NC}"
echo ""

cd "$ROOT_DIR"
source "$ROOT_DIR/scripts/sparkle.sh"

echo -e "${YELLOW}[1/6]${NC} Preparing universal build outputs..."
ARM64_BINARY="$UNIVERSAL_DIR/$APP_NAME-arm64"
X86_64_BINARY="$UNIVERSAL_DIR/$APP_NAME-x86_64"
UNIVERSAL_BINARY="$UNIVERSAL_DIR/$APP_NAME"
mkdir -p "$UNIVERSAL_DIR"
rm -f "$ARM64_BINARY" "$X86_64_BINARY" "$UNIVERSAL_BINARY"
rm -rf "$UNIVERSAL_DIR/Sparkle.framework"

build_and_stage() {
    local arch="$1" destination="$2" bin_dir
    local -a flags=(-c "$RELEASE_CONFIG" --arch "$arch" --product "$APP_NAME")

    swift build "${flags[@]}"
    bin_dir="$(swift build "${flags[@]}" --show-bin-path)"
    if [[ -z "$bin_dir" || ! -f "$bin_dir/$APP_NAME" ]]; then
        echo "Missing $arch binary: $bin_dir/$APP_NAME" >&2
        return 1
    fi

    # Swift Build can reuse the same product directory for both architectures.
    cp "$bin_dir/$APP_NAME" "$destination"
    if [[ "$arch" == arm64 ]] && sparkle_enabled; then
        ditto "$bin_dir/Sparkle.framework" "$UNIVERSAL_DIR/Sparkle.framework"
    fi
}

echo -e "${YELLOW}[2/6]${NC} Building for Apple Silicon (ARM64)..."
build_and_stage arm64 "$ARM64_BINARY"

echo -e "${YELLOW}[3/6]${NC} Building for Intel (x86_64)..."
build_and_stage x86_64 "$X86_64_BINARY"

echo -e "${YELLOW}[4/6]${NC} Creating universal binary..."

# Combine binaries
if lipo -create \
    "$ARM64_BINARY" \
    "$X86_64_BINARY" \
    -output "$UNIVERSAL_BINARY"; then
    echo -e "${GREEN}✓${NC} Universal binary created successfully"
else
    echo -e "${RED}✗${NC} Failed to create universal binary"
    exit 1
fi

# Make executable
chmod +x "$UNIVERSAL_BINARY"

# Sign the binary (required for Accessibility permissions to appear in System Settings)
echo -e "${YELLOW}[5/6]${NC} Signing binary with entitlements..."
ENTITLEMENTS_FILE="$ROOT_DIR/WindowSnap.entitlements"
if [[ -f "$ENTITLEMENTS_FILE" ]]; then
    # Ad-hoc sign with entitlements (works for local testing)
    codesign --force --sign "-" \
        --entitlements "$ENTITLEMENTS_FILE" \
        "$UNIVERSAL_BINARY" 2>/dev/null || true
    echo -e "${GREEN}✓${NC} Binary signed with entitlements"
else
    echo -e "${YELLOW}⚠${NC}  Entitlements file not found, signing without it"
    codesign --force --sign "-" "$UNIVERSAL_BINARY" 2>/dev/null || true
fi
echo ""

# Verify the universal binary
echo -e "${YELLOW}[6/6]${NC} Verifying universal binary..."
echo ""
echo -e "${BLUE}Binary Information:${NC}"
echo -e "  Location: ${GREEN}$UNIVERSAL_BINARY${NC}"
echo ""

# Show architectures
echo -e "${BLUE}Supported Architectures:${NC}"
lipo -info "$UNIVERSAL_BINARY" | sed 's/^/  /'
echo ""

# Show detailed architecture info
echo -e "${BLUE}Detailed Architecture Info:${NC}"
lipo -detailed_info "$UNIVERSAL_BINARY" | sed 's/^/  /'
echo ""

# Show file size
ARM64_SIZE=$(du -h "$ARM64_BINARY" | cut -f1)
X86_64_SIZE=$(du -h "$X86_64_BINARY" | cut -f1)
UNIVERSAL_SIZE=$(du -h "$UNIVERSAL_BINARY" | cut -f1)

echo -e "${BLUE}Binary Sizes:${NC}"
echo -e "  ARM64 only:     ${YELLOW}$ARM64_SIZE${NC}"
echo -e "  x86_64 only:    ${YELLOW}$X86_64_SIZE${NC}"
echo -e "  Universal:      ${YELLOW}$UNIVERSAL_SIZE${NC}"
echo ""

# Success message
echo -e "${GREEN}════════════════════════════════════════════════════════${NC}"
echo -e "${GREEN}✓ Universal binary build complete!${NC}"
echo -e "${GREEN}════════════════════════════════════════════════════════${NC}"
echo ""
echo -e "${BLUE}Next Steps:${NC}"
echo -e "  1. Test on Apple Silicon Mac:"
echo -e "     ${YELLOW}$UNIVERSAL_BINARY${NC}"
echo ""
echo -e "  2. Test on Intel Mac:"
echo -e "     ${YELLOW}$UNIVERSAL_BINARY${NC}"
echo ""
echo -e "  3. Create app bundle:"
echo -e "     ${YELLOW}./scripts/build_bundle.sh${NC}"
echo ""
echo -e "  4. Code sign (optional):"
echo -e "     ${YELLOW}CODESIGN_ID='Developer ID' ./scripts/build_bundle.sh${NC}"
echo ""
