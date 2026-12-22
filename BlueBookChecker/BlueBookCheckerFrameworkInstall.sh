#!/bin/bash

# Bluebook Exams Version Check Framework installer.
# This script is designed to run from JAMF School's scripting Module. It installs
# 2 files:
# - /Library/Scripts/BlueBookVersionCheck.sh - This is the script that checks the version
# - /Library/LaunchDaemons/com.jamf.bluebook-check.plist - Launchdaemon that checks daily
# at 2:00 AM computer time.  This time can be changed to whenever, I just picked that time
# as it's while the device is probably not being used.  This can be changed.
#
# Installation logs for the script and launchdaemon go to /Library/Logs/BluebookFrameworkInstall.log
#
# Script runtime logs go to /Library/logs/BlueBookversioncheck.log AND /var/log/BlueBookvershioncheck.log

set -e

# Configuration
SCRIPT_DIR="/Library/Scripts"
UPDATE_SCRIPT_NAME="BlueBookVersionCheck.sh"
SETUP_SCRIPT_NAME="InstallBlueBookVersionCheck.sh"
DAEMON_DIR="/Library/LaunchDaemons"
DAEMON_LABEL="com.jamf.bluebook-check"
DAEMON_PLIST="$DAEMON_LABEL.plist"
LOG_FILE="/Library/Logs/BluebookFrameworkInstall.log"

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') $*" | tee -a "$LOG_FILE"
}

# Create the main script
log "Adding version check script..."
cat > "$SCRIPT_DIR/$UPDATE_SCRIPT_NAME" << 'SCRIPT_EOF'
#!/bin/bash

# Bluebook Exams Version Check & Jamf Refresh
# This script checks if Bluebook Exams needs updating and refreshes via Jamf School

# Change these values
INSTANCE=""
APP_NAME="Bluebook.app"
BUNDLE_ID="1645016851"
NETWORK_ID=""
API_KEY="" # Only needs the Add permission
LOG_FILE="/Library/Logs/BlueBookversioncheck.log"

#========================================#
# DO NOT MODIFY ANYTHING BELOW THIS LINE #
#========================================#

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') $*" | tee -a "$LOG_FILE"
}

# Get local app path
APP_PATH=$(mdfind "kMDItemFSName == \"${APP_NAME}\"" | head -1)

if [[ -z $APP_PATH ]]; then
    log "$APP_NAME not found - exiting"
    exit 1
fi

log "Found $APP_NAME at: $APP_PATH"

# Get local installed version
LOCAL_VERSION=$(defaults read "$APP_PATH/Contents/Info" CFBundleShortVersionString 2>/dev/null)

if [[ -z $LOCAL_VERSION ]]; then
    LOCAL_VERSION=$(mdls -name kMDItemVersion "$APP_PATH" 2>/dev/null | awk '{print $NF}')
fi

if [[ -z $LOCAL_VERSION ]]; then
    log "Error: Could not determine local version - exiting"
    exit 1
fi

log "Local Version: $LOCAL_VERSION"

# Get remote version from iTunes
REMOTE_VERSION=$(curl -s "https://itunes.apple.com/lookup?id=$BUNDLE_ID&country=US" | jq -r '.results[0].version' 2>/dev/null)

if [[ -z $REMOTE_VERSION ]] || [[ "$REMOTE_VERSION" == "null" ]]; then
    log "Error: Could not fetch remote version - exiting"
    exit 1
fi

log "Remote Version: $REMOTE_VERSION"

# Compare versions
if [[ "$LOCAL_VERSION" == "$REMOTE_VERSION" ]]; then
    log "✓ Versions match - no action needed"
    exit 0
else
    log "✗ Version mismatch detected - removing $APP_NAME"
    rm -rf "$APP_PATH"

    if [[ ! -d "$APP_PATH" ]]; then
        log "Successfully removed $APP_NAME"
    else
        log "Error: Failed to remove $APP_NAME - exiting"
        exit 1
    fi
fi

# Wait for removal to complete
sleep 5

if [[ -z $INSTANCE ]] || [[ "$INSTANCE" == "null" ]]; then
	log "✗ No JAMF School Instance name specified.  Inventory command NOT sent"
elif  [[ -z $API_KEY ]] || [[ "$API_KEY" == "null" ]]; then
	log "✗ No API Key specified.  Inventory command NOT sent"
elif  [[ -z $NETWORK_ID ]] || [[ "NETWORK_ID" == "null" ]]; then
	log "✗ No API Key specified.  Inventory command NOT sent"
else

	# Get Device UDID
	DEVICE_UDID=$(system_profiler SPHardwareDataType | awk '/UUID/ { print $3; }')

	log "Device UDID: $DEVICE_UDID"

	# Make the request to refresh the device
	log "Sending refresh request to Jamf School..."
	RESULT=$(curl -su "${NETWORK_ID}":"${API_KEY}" -X POST https://${INSTANCE}.jamfcloud.com/api/devices/${DEVICE_UDID}/refresh)

	log "Jamf Response: $RESULT"
fi

log "Script complete"
SCRIPT_EOF


# Create the launch daemon plist
log "Adding launch daemon plist..."
cat > "$DAEMON_DIR/$DAEMON_PLIST" << 'PLIST_EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.jamf.bluebook-check</string>

    <key>ProgramArguments</key>
    <array>
        <string>/bin/bash</string>
        <string>/Library/Scripts/BlueBookVersionCheck.sh</string>
    </array>

    <key>StartCalendarInterval</key>
    <dict>
        <key>Hour</key>
        <integer>02</integer>
        <key>Minute</key>
        <integer>00</integer>
    </dict>

    <key>StandardOutPath</key>
    <string>/var/log/BlueBookVersionCheck.log</string>

    <key>StandardErrorPath</key>
    <string>/var/log/BlueBookVersionCheck.log</string>

    <key>RunAtLoad</key>
    <true/>
</dict>
</plist>
PLIST_EOF

chmod 644 "$DAEMON_DIR/$DAEMON_PLIST"

# Installing the framework
log "Installing the framework..."
log "Installing Bluebook Version Check daemon..."

# Unload daemon if it's already running
if launchctl list "$DAEMON_LABEL" &>/dev/null; then
    log "Unloading existing daemon..."
    launchctl bootout system "$DAEMON_DIR/$DAEMON_PLIST" 2>/dev/null || true
fi

# Set proper permissions
log "Setting permissions..."
chmod 755 $SCRIPT_DIR/$UPDATE_SCRIPT_NAME
chmod 644 "$DAEMON_DIR/$DAEMON_PLIST"

# Load the daemon
log "Loading daemon..."
launchctl bootstrap system "$DAEMON_DIR/$DAEMON_PLIST"

# Verify installation
if launchctl list "$DAEMON_LABEL" &>/dev/null; then
    log "✓ Daemon installed successfully"
else
    echo "✗ Warning: Daemon may not have loaded correctly"
    log 1
fi

log "Installation complete"
exit 0
