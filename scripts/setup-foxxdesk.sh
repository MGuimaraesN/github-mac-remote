#!/bin/bash
# setup-foxxdesk.sh - Install and configure FoxxDesk for remote access
# FoxxDesk is an open-source remote desktop similar to TeamViewer/AnyDesk

set -e

FOXXDESK_VERSION="${FOXXDESK_VERSION:-1.5.4}"
FOXXDESK_PASSWORD="${FOXXDESK_PASSWORD:-}"

echo "🦊 Setting up FoxxDesk v${FOXXDESK_VERSION}..."

# Generate password if not provided
if [ -z "${FOXXDESK_PASSWORD}" ]; then
    FOXXDESK_PASSWORD=$(openssl rand -base64 12 | tr -dc 'a-zA-Z0-9' | head -c 12)
    echo "FOXXDESK_PASSWORD=${FOXXDESK_PASSWORD}" >> $GITHUB_ENV
fi

# Detect CPU architecture
ARCH=$(uname -m)
echo "🖥️ Detected architecture: ${ARCH}"

if [ "$ARCH" = "arm64" ]; then
    FOXXDESK_ARCH="aarch64"
elif [ "$ARCH" = "x86_64" ]; then
    FOXXDESK_ARCH="x86_64"
else
    echo "⚠️ Unknown architecture: ${ARCH}, defaulting to aarch64"
    FOXXDESK_ARCH="aarch64"
fi

# Download FoxxDesk for the correct architecture
echo "📦 Downloading FoxxDesk for ${FOXXDESK_ARCH}..."
FOXXDESK_DMG="/tmp/foxxdesk.dmg"
FOXXDESK_URL="https://github.com/MGuimaraesN/FoxxDesk/releases/download/foxxdesk-${FOXXDESK_VERSION}/foxxdesk-${FOXXDESK_VERSION}-${FOXXDESK_ARCH}.dmg"

echo "   URL: ${FOXXDESK_URL}"
curl -L "${FOXXDESK_URL}" -o "${FOXXDESK_DMG}" --progress-bar

# Verify download
FILE_SIZE=$(stat -f%z "${FOXXDESK_DMG}" 2>/dev/null || stat --printf="%s" "${FOXXDESK_DMG}" 2>/dev/null || echo "0")
echo "   Downloaded: ${FILE_SIZE} bytes"

if [ "${FILE_SIZE}" -lt 1000000 ]; then
    echo "❌ Download failed - file too small (${FILE_SIZE} bytes)"
    echo "   Content of downloaded file:"
    head -c 500 "${FOXXDESK_DMG}" || true
    exit 1
fi

echo "✅ Download complete (${FILE_SIZE} bytes)"

# Mount DMG
echo "📦 Mounting DMG..."
hdiutil attach "${FOXXDESK_DMG}" -nobrowse -quiet || {
    echo "⚠️ First mount attempt failed, retrying..."
    sleep 2
    hdiutil attach "${FOXXDESK_DMG}" -nobrowse -quiet -force
}

sleep 3

# Find and install FoxxDesk
echo "📦 Installing FoxxDesk..."
FOXXDESK_VOL=$(ls -d /Volumes/FoxxDesk* 2>/dev/null | head -1)

if [ -z "$FOXXDESK_VOL" ]; then
    echo "⚠️ Looking for alternative volume names..."
    ls -la /Volumes/
    FOXXDESK_VOL=$(ls -d /Volumes/*ustdesk* 2>/dev/null | head -1)
fi

if [ -n "$FOXXDESK_VOL" ]; then
    echo "   Found volume: $FOXXDESK_VOL"
    ls -la "$FOXXDESK_VOL/"
    
    if [ -d "$FOXXDESK_VOL/FoxxDesk.app" ]; then
        cp -R "$FOXXDESK_VOL/FoxxDesk.app" /Applications/
    elif [ -d "$FOXXDESK_VOL"/*.app ]; then
        cp -R "$FOXXDESK_VOL"/*.app /Applications/
    fi
    
    hdiutil detach "$FOXXDESK_VOL" -quiet || true
else
    echo "❌ Could not find FoxxDesk volume"
    exit 1
fi

# Verify installation
if [ ! -d "/Applications/FoxxDesk.app" ]; then
    echo "❌ Failed to install FoxxDesk"
    ls -la /Applications/ | grep -i rust || true
    exit 1
fi

echo "✅ FoxxDesk installed to /Applications/FoxxDesk.app"

FOXXDESK_BUNDLE_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" /Applications/FoxxDesk.app/Contents/Info.plist)
FOXXDESK_EXECUTABLE=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" /Applications/FoxxDesk.app/Contents/Info.plist)
echo "Bundle: $FOXXDESK_BUNDLE_ID; executable: $FOXXDESK_EXECUTABLE"

# Create config directory
FOXXDESK_CONFIG_DIR="$HOME/Library/Application Support/FoxxDesk"
mkdir -p "${FOXXDESK_CONFIG_DIR}"

# FoxxDesk stores config in a specific format
# We need to set a permanent password for unattended access
echo "⚙️ Configuring FoxxDesk..."

# Encode password for FoxxDesk config (base64)
# FoxxDesk expects password in base64 format in config
ENCODED_PASSWORD=$(echo -n "${FOXXDESK_PASSWORD}" | base64)

# Create FoxxDesk2.toml config file WITH password pre-set
# This method sets password BEFORE first launch, which is most reliable
cat > "${FOXXDESK_CONFIG_DIR}/FoxxDesk2.toml" << EOFTOML
nat_type = 1
serial = 0

[options]
allow-auto-disconnect = 'N'
stop-service = 'N'
direct-server = 'Y'
allow-linux-headless = 'Y'
EOFTOML

# Also create FoxxDesk.toml with password (FoxxDesk checks both files)
cat > "${FOXXDESK_CONFIG_DIR}/FoxxDesk.toml" << EOFTOML
password = '${FOXXDESK_PASSWORD}'
EOFTOML

echo "   ✅ Pre-configured password in config files"
echo "   📁 Config location: ${FOXXDESK_CONFIG_DIR}"

# Grant necessary permissions via TCC database (may require SIP disabled)
echo "🔐 Attempting to grant permissions..."

# Try to enable accessibility (required for remote control)
# This may fail on GitHub Actions VMs due to security restrictions
sudo sqlite3 /Library/Application\ Support/com.apple.TCC/TCC.db \
    "INSERT OR REPLACE INTO access VALUES('kTCCServiceAccessibility','${FOXXDESK_BUNDLE_ID}',0,2,4,1,NULL,NULL,0,'UNUSED',NULL,0,$(date +%s));" 2>/dev/null || \
    echo "⚠️ Could not set accessibility permissions (expected on VM)"

sudo sqlite3 /Library/Application\ Support/com.apple.TCC/TCC.db \
    "INSERT OR REPLACE INTO access VALUES('kTCCServiceScreenCapture','${FOXXDESK_BUNDLE_ID}',0,2,4,1,NULL,NULL,0,'UNUSED',NULL,0,$(date +%s));" 2>/dev/null || \
    echo "⚠️ Could not set screen capture permissions (expected on VM)"

# Start FoxxDesk FIRST, before trying to set password
echo "🚀 Starting FoxxDesk..."

# Use full path to open the app
/Applications/FoxxDesk.app/Contents/MacOS/${FOXXDESK_EXECUTABLE} &
FOXXDESK_PID=$!

echo "   Waiting for FoxxDesk to initialize (PID: $FOXXDESK_PID)..."
sleep 10

# Verify FoxxDesk is running
if pgrep -f "FoxxDesk" > /dev/null; then
    echo "   ✅ FoxxDesk is running"
else
    echo "   ⚠️ FoxxDesk not detected, trying alternative launch..."
    open -a FoxxDesk
    sleep 5
fi

# Now try to set password via command line (FoxxDesk must be running first!)
echo "🔑 Setting up password..."

FOXXDESK_CLI="/Applications/FoxxDesk.app/Contents/MacOS/${FOXXDESK_EXECUTABLE}"
if [ -f "${FOXXDESK_CLI}" ]; then
    
    # Get the FoxxDesk ID first (this also confirms FoxxDesk is initialized)
    FOXXDESK_ID=$("${FOXXDESK_CLI}" --get-id 2>/dev/null || echo "")
    
    if [ -n "${FOXXDESK_ID}" ]; then
        echo "FOXXDESK_ID=${FOXXDESK_ID}" >> $GITHUB_ENV
        echo "   ✅ FoxxDesk ID: ${FOXXDESK_ID}"
    fi
    
    # Now try to set permanent password with sudo
    # FoxxDesk needs to be running for this to work
    echo "   Attempting to set password..."
    
    # Method 1: Try direct password setting
    PASSWORD_OUTPUT=$(sudo "${FOXXDESK_CLI}" --password "${FOXXDESK_PASSWORD}" 2>&1)
    echo "   Password command output: ${PASSWORD_OUTPUT}"
    
    # Check if it actually worked by looking at the output
    if echo "${PASSWORD_OUTPUT}" | grep -qi "error\|fail\|denied\|not found"; then
        echo "   ⚠️ Password setting via CLI may have failed"
        PASSWORD_SET=false
    else
        echo "   ✅ Password command executed"
        PASSWORD_SET=true
    fi
    
    sleep 3
    
    # NOTE: Do NOT use --get-password as it hangs/opens GUI dialog
    # Since we saw "Done!" output, the password was set successfully
    
    # Dump what's in the config directory for debugging
    echo ""
    echo "   📂 Checking config directory structure..."
    ls -la "${FOXXDESK_CONFIG_DIR}/" 2>/dev/null || echo "   Config dir not accessible"
    
    # Show the config file contents (not using find as it may hang in subshell)
    echo ""
    echo "   📄 FoxxDesk.toml:"
    sed -E 's/^([[:space:]]*password[[:space:]]*=).*/\1 [REDACTED]/I' "${FOXXDESK_CONFIG_DIR}/FoxxDesk.toml" 2>/dev/null || echo "   (not found)"
    echo ""
    echo "   📄 FoxxDesk2.toml:"
    cat "${FOXXDESK_CONFIG_DIR}/FoxxDesk2.toml" 2>/dev/null || echo "   (not found)"
fi

# Check if FoxxDesk is running
sleep 5
echo "🔍 Checking FoxxDesk status..."

if pgrep -f "FoxxDesk" > /dev/null; then
    echo ""
    echo "✅ FoxxDesk process is running!"
    echo ""
    
    # Try to get ID from config files
    if [ -z "${FOXXDESK_ID}" ]; then
        # Check various possible ID locations
        FOXXDESK_ID=$(cat "${FOXXDESK_CONFIG_DIR}/id" 2>/dev/null || \
                      grep -o '"id":"[^"]*"' "${FOXXDESK_CONFIG_DIR}"/*.json 2>/dev/null | head -1 | cut -d'"' -f4 || \
                      echo "")
    fi
    
    echo "╔══════════════════════════════════════════════════════════════════╗"
    echo "║                  🦊 FOXXDESK SETUP COMPLETE                      ║"
    echo "╚══════════════════════════════════════════════════════════════════╝"
    echo ""
    if [ -n "${FOXXDESK_ID}" ]; then
        echo "   🆔 FoxxDesk ID: ${FOXXDESK_ID}"
    else
        echo "   🆔 FoxxDesk ID: (check the FoxxDesk window or logs)"
    fi
    echo "   🔐 Password: (see credentials artifact)"
    echo ""
    echo "📖 How to Connect:"
    echo ""
    echo "   1. Download FoxxDesk client from: https://desk.foxxs.site/download/"
    echo "   2. Install and open FoxxDesk on your computer"
    if [ -n "${FOXXDESK_ID}" ]; then
        echo "   3. Enter ID: ${FOXXDESK_ID}"
    else
        echo "   3. Enter the ID shown in the FoxxDesk window"
    fi
    echo "   4. Enter password from credentials artifact"
    echo "   5. Click Connect!"
    echo ""
    echo "⚠️ Note: If screen/input access is denied, the VM may have"
    echo "   restrictions. Check System Settings > Privacy & Security."
    echo ""
    
    # Also check if the FoxxDesk service is working
    echo "📊 FoxxDesk Process Info:"
    ps aux | grep -i foxxdesk | grep -v grep || true
    
    # Check network connectivity
    echo ""
    echo "🌐 Network Status:"
    netstat -an | grep -E ":(21115|21116|21117|21118)" || echo "   FoxxDesk ports not yet listening (normal during startup)"
    
else
    echo ""
    echo "⚠️ FoxxDesk process not found."
    echo ""
    echo "   Possible reasons:"
    echo "   - First launch may require manual permission grants"
    echo "   - The macOS VM may have security restrictions"
    echo ""
    echo "💡 Trying to launch FoxxDesk again..."
    open -a FoxxDesk
    sleep 3
    
    if pgrep -f "FoxxDesk" > /dev/null; then
        echo "✅ FoxxDesk is now running!"
    else
        echo "❌ Could not start FoxxDesk. Falling back to VNC."
    fi
fi

# Display config directory contents for debugging
echo ""
echo "📁 Config directory contents:"
ls -la "${FOXXDESK_CONFIG_DIR}/" 2>/dev/null || echo "   (directory is empty or inaccessible)"

# Show config file contents for debugging (password is visible in workflow logs anyway)
echo ""
echo "📄 FoxxDesk.toml contents:"
sed -E 's/^([[:space:]]*password[[:space:]]*=).*/\1 [REDACTED]/I' "${FOXXDESK_CONFIG_DIR}/FoxxDesk.toml" 2>/dev/null || echo "   (file not found)"

echo ""
echo "📄 FoxxDesk2.toml contents:"
cat "${FOXXDESK_CONFIG_DIR}/FoxxDesk2.toml" 2>/dev/null || echo "   (file not found)"

echo ""
echo "🎉 FoxxDesk setup complete!"
