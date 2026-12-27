#!/bin/zsh

# Description: Lite macOS Update Reminder reminds users to install an available macOS update before its enforcement deadline.
# The deadline comes from Apple's Declarative Device Management (DDM), so DDM software update enforcement
# must be present on the Mac. The script reads the DDM declaration from /var/log/install.log.
# If the user chooses to open Software Update, it will launch the Software Update preference pane.
# If no updates are available, the Mac already meets the DDM version, no DDM deadline is found,
# or the deadline has passed, the script exits without displaying a dialog.

# Requirements: - DDM software update enforcement deployed to the Mac through your MDM.
#               - SwiftDialog installed before running this script https://github.com/swiftDialog/swiftDialog.
#               - Optional banner image (USE_BANNER): BRAND_IMAGE_PATH (local file) and/or
#                 BRAND_IMAGE_URL (https link to a png/jpg).

# Scheduling: The script must run on an ongoing (recurring) basis, ideally once per day.
#             In Jamf, set the policy's execution frequency to "Once every day".

# Created by: Kiril Rakov

# Disclaimer: This script is free for anyone to use, modify, and share.
#             It is provided "as is", without warranties of any kind. Use it at your own risk. 
#             Review and test it in a non-production environment before deploying it. 
#             The author accepts no responsibility or liability for consequences arising from its use. Use it at your own risk,
#             and test it in a non-production environment before deploying it.

##############################################################################
# DIALOG APPEARANCE - how to customize the window (optional)
##############################################################################
# To change the look or wording, edit the swiftDialog options in the "Display dialog"
# section at the bottom of this script.
#
#   --message "..."        Dialog text. Supports Markdown (## heading, **bold**) and \n for new lines.
#                          Keep ${deadlineMessage} where "on <date and time>" should appear.
#   --messagefont "..."    Text size and color, e.g. "size=15" or "size=18,colour=#00A4C7".
#   --width / --height     Window size in points (current: 870 x 390). Increase if text is cut off.
#   --appearance           light or dark. Remove the line to follow the user's macOS setting.
#   --title "none"         Replace "none" with text to show a title.
#   --blurscreen           Blurs the screen behind the dialog. Remove the line to disable.
#   --button1text          Label of the button that opens Software Update.
#   --button2text          Label of the "remind me later" button.
#   --bannerimage          Set through USE_BANNER, BRAND_IMAGE_PATH and BRAND_IMAGE_URL below.
#                          A wide image (about 850x150) works best.
#
# Each option line must end with "\". To disable an option, delete the whole line;
# commenting it out breaks the command.
# Set TEST_MODE=true to preview your changes.
# All options: https://github.com/swiftDialog/swiftDialog/wiki or run: dialog --help



##############################################################################
# ADMIN SETTINGS - edit the values in this block. (required)
##############################################################################

# --- Banner image ---
# Set to false to show the dialog without a banner. The banner settings below are then ignored.
USE_BANNER=true
# Full path to a local png/jpg. Also used as the fallback if the URL fails.
BRAND_IMAGE_PATH="" 
# https link to a png/jpg. Optional: takes priority over BRAND_IMAGE_PATH.
BRAND_IMAGE_URL="" # Test URL: https://placehold.co/850x150/1f4e79/ffffff.png?text=TEST+BANNER+-+850x150

# --- Jamf policy custom event triggers ---
# Installs swiftDialog. Runs when DIALOG_BIN is missing.
JAMF_EVENT_SWIFT_DIALOG=""
# Installs the banner image to BRAND_IMAGE_PATH. Runs when no URL is set and the image is missing.
JAMF_EVENT_BRAND_IMAGE=""

# --- Testing ---
# Set to true to skip the OS update and DDM deadline checks and show the dialog with a mock date.
TEST_MODE=false

# --- Tool paths (change only if installed elsewhere) ---
DIALOG_BIN="/usr/local/bin/dialog"
JAMF_BIN="/usr/local/bin/jamf" # Default Jamf bin location, do not change unless Jamf is installed elsewhere.

##############################################################################
# END OF ADMIN SETTINGS - below this line, edit only the dialog appearance options (optional)
##############################################################################

loggedInUser=""

# DDM Resolution Configuration
DDM_PADDED_DATE_WAIT_SECONDS=300
DDM_PADDED_DATE_CHECK_INTERVAL=10

# DDM Resolution State Variables
ddmResolverStatus=""
ddmResolverReason=""
ddmResolverSuppressionType=""
ddmVersionString=""
ddmBuildVersionString=""
ddmEnforcedInstallDate=""
ddmEnforcedInstallDateEpoch=""
ddmDeclarationLogTimestamp=""
ddmResolverFailureMarker=""
ddmResolvedPaddedEpoch=""
typeset -ga ddmRecentInstallLogWindow=()

parseDateToEpoch() {
    local rawDate="$1"
    local normalizedDate
    local epoch

    [[ -z "${rawDate}" ]] && return 1

    normalizedDate="$(/usr/bin/printf '%s' "${rawDate}" | /usr/bin/sed -E \
        -e 's/\.([0-9]+)(Z|[+-][0-9]{2}:[0-9]{2}|[+-][0-9]{4})$/\2/' \
        -e 's/\.([0-9]+)$//' \
        -e 's/Z$/+0000/' \
        -e 's/([+-][0-9]{2}):([0-9]{2})$/\1\2/')"

    for format in "%Y-%m-%dT%H:%M:%S%z" "%Y-%m-%dT%H:%M:%S" "%a %b %d %H:%M:%S %Y"; do
        epoch=$(LC_ALL=C /bin/date -jf "${format}" "${normalizedDate}" "+%s" 2>/dev/null) && {
            echo "${epoch}"
            return 0
        }
    done

    return 1
}

formatEpochForDisplay() {
    local epoch="$1"
    local formatted

    formatted=$(LC_ALL=C /bin/date -jf "%s" "${epoch}" "+%a, %d-%b-%Y, %-l:%M %p" 2>/dev/null) || return 1
    formatted=${formatted// AM/ a.m.}
    formatted=${formatted// PM/ p.m.}
    echo "${formatted}"
}

# Validate DDM version string format (e.g., 15.3.1 or 15.3)
isValidDDMVersionString() {
    local value="$1"
    local ddmVersionRegex='^[0-9]{1,3}\.[0-9]{1,3}(\.[0-9]{1,3})?$'

    [[ -z "${value}" ]] && return 1
    [[ "${value}" =~ ${ddmVersionRegex} ]] && return 0
    return 1
}

# Get priority for DDM declaration source type
ddmSourcePriority() {
    local sourceType="$1"

    case "${sourceType}" in
        currentApplicableDeclaration) echo 4 ;;
        defaultApplicableDeclaration) echo 3 ;;
        foundDdmEnforcedInstall)      echo 2 ;;
        genericEnforcedInstallDate)   echo 1 ;;
        *)                            echo 0 ;;
    esac
}

# Load only the DDM-related lines from the whole current install.log, oldest first
loadDDMLogLines() {
    local matchingLines

    ddmRecentInstallLogWindow=()

    matchingLines=$(LC_ALL=C /usr/bin/grep -aF \
        -e "EnforcedInstallDate:" \
        -e "Found DDM enforced install (" \
        -e "declarationFromKeys]:" \
        -e "setPastDuePaddedEnforcementDate is set: " \
        -e "requestedPMV=" \
        -e "MADownloadNoMatchFound" \
        -e "pallasNoPMVMatchFound=true" \
        -e "No available updates found. Please try again later." \
        /var/log/install.log 2>/dev/null)

    [[ -z "${matchingLines}" ]] && return 1
    ddmRecentInstallLogWindow=( ${(f)matchingLines} )
    return 0
}

# Parse DDM declaration fields from a log line
parseDDMDeclarationFromLine() {
    local logLine="$1"

    parsedDDMSourceType=""
    parsedDDMLogTimestamp=""
    parsedDDMEnforcedInstallDate=""
    parsedDDMVersionString=""
    parsedDDMBuildVersionString=""

    # Determine source type
    if [[ "${logLine}" == *"declarationFromKeys]: Found currently applicable declaration"* ]]; then
        parsedDDMSourceType="currentApplicableDeclaration"
    elif [[ "${logLine}" == *"declarationFromKeys]: Falling back to default applicable declaration"* ]]; then
        parsedDDMSourceType="defaultApplicableDeclaration"
    elif [[ "${logLine}" == *"Found DDM enforced install ("* ]]; then
        parsedDDMSourceType="foundDdmEnforcedInstall"
    elif [[ "${logLine}" == *"EnforcedInstallDate:"* ]]; then
        parsedDDMSourceType="genericEnforcedInstallDate"
    else
        return 1
    fi

    # Extract timestamp from log line
    parsedDDMLogTimestamp=$(/usr/bin/printf '%s\n' "${logLine}" | /usr/bin/sed -E 's/^([0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}[+-][0-9]{2}).*/\1/')
    [[ -z "${parsedDDMLogTimestamp}" || "${parsedDDMLogTimestamp}" == "${logLine}" ]] && return 1

    # Extract DDM fields using parameter expansion
    parsedDDMEnforcedInstallDate="${${logLine##*|EnforcedInstallDate:}%%|*}"
    parsedDDMVersionString="${${logLine##*|VersionString:}%%|*}"
    parsedDDMBuildVersionString="${${logLine##*|BuildVersionString:}%%|*}"

    # Validate required fields
    [[ -z "${parsedDDMEnforcedInstallDate}" || -z "${parsedDDMVersionString}" || -z "${parsedDDMBuildVersionString}" ]] && return 1
    return 0
}

# Check if this Mac already meets the version (and build, if given) required by DDM
isDDMRequirementInstalled() {
    local requiredVersion="$1"
    local requiredBuild="$2"
    local installedVersion installedBuild

    autoload -Uz is-at-least
    installedVersion=$(/usr/bin/sw_vers -productVersion)
    installedBuild=$(/usr/bin/sw_vers -buildVersion)

    is-at-least "${requiredVersion}" "${installedVersion}" || return 1
    # A newer version satisfies the requirement regardless of build
    is-at-least "${installedVersion}" "${requiredVersion}" || return 0
    [[ -z "${requiredBuild}" || "${requiredBuild}" == "(null)" ]] && return 0
    is-at-least "${requiredBuild}" "${installedBuild}"
}

# Check if candidate version has a no-match failure in logs
candidateHasNoMatchScanFailure() {
    local candidateVersion="$1"
    local segmentActive="NO"
    local currentLine

    ddmResolverFailureMarker=""

    for currentLine in "${ddmRecentInstallLogWindow[@]}"; do
        # Track which version's segment we're in
        if [[ "${currentLine}" == *"requestedPMV="* ]]; then
            if [[ "${currentLine}" == *"requestedPMV=${candidateVersion},"* || "${currentLine}" == *"requestedPMV=${candidateVersion})"* ]]; then
                segmentActive="YES"
                # Only the latest scan counts, so an old failure can't block the reminder
                ddmResolverFailureMarker=""
            else
                segmentActive="NO"
            fi
            continue
        fi

        [[ "${segmentActive}" != "YES" ]] && continue

        # Check for failure markers
        if [[ "${currentLine}" == *"MADownloadNoMatchFound"* ]]; then
            ddmResolverFailureMarker="MADownloadNoMatchFound"
        elif [[ "${currentLine}" == *"pallasNoPMVMatchFound=true"* ]]; then
            ddmResolverFailureMarker="pallasNoPMVMatchFound=true"
        elif [[ "${currentLine}" == *"No available updates found. Please try again later."* ]]; then
            ddmResolverFailureMarker="No available updates found"
        fi
    done

    [[ -n "${ddmResolverFailureMarker}" ]]
}

# Resolve padded enforcement date for post-deadline scenarios
resolvePaddedEnforcementDateForCandidate() {
    local elapsedSeconds=0
    local currentLine lineTimestamp latestPaddedLine latestPaddedDateRaw paddedEpoch nowEpoch
    local conflictDetected="NO"

    ddmResolvedPaddedEpoch=""

    while (( elapsedSeconds < DDM_PADDED_DATE_WAIT_SECONDS )); do
        loadDDMLogLines
        latestPaddedLine=""
        conflictDetected="NO"

        for currentLine in "${ddmRecentInstallLogWindow[@]}"; do
            [[ "${currentLine}" == *"EnforcedInstallDate:"* || "${currentLine}" == *"setPastDuePaddedEnforcementDate is set: "* ]] || continue
            lineTimestamp=$(/usr/bin/printf '%s\n' "${currentLine}" | /usr/bin/sed -E 's/^([0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}[+-][0-9]{2}).*/\1/')
            [[ -z "${lineTimestamp}" || "${lineTimestamp}" == "${currentLine}" ]] && continue
            [[ "${lineTimestamp}" < "${ddmDeclarationLogTimestamp}" ]] && continue

            # Check for conflicting newer declarations
            if [[ "${currentLine}" == *"EnforcedInstallDate:"* ]] && parseDDMDeclarationFromLine "${currentLine}"; then
                if [[ "${parsedDDMEnforcedInstallDate}|${parsedDDMVersionString}|${parsedDDMBuildVersionString}" != "${ddmEnforcedInstallDate}|${ddmVersionString}|${ddmBuildVersionString}" ]]; then
                    conflictDetected="YES"
                    break
                fi
            fi

            # Look for setPastDuePaddedEnforcementDate
            if [[ "${currentLine}" == *"setPastDuePaddedEnforcementDate is set: "* ]]; then
                latestPaddedLine="${currentLine}"
            fi
        done

        if [[ "${conflictDetected}" == "YES" ]]; then
            echo "WARNING: Conflicting declaration detected during padded date resolution" >&2
            return 1
        fi

        if [[ -n "${latestPaddedLine}" ]]; then
            latestPaddedDateRaw="${latestPaddedLine#*setPastDuePaddedEnforcementDate is set: }"
            paddedEpoch=$(/bin/date -jf "%a %b %d %H:%M:%S %Y" "${latestPaddedDateRaw}" "+%s" 2>/dev/null)

            if [[ -z "${paddedEpoch}" ]]; then
                echo "WARNING: Unable to parse padded enforcement date: ${latestPaddedDateRaw}" >&2
                return 1
            fi

            nowEpoch=$(/bin/date +%s)
            if (( paddedEpoch > nowEpoch )); then
                ddmResolvedPaddedEpoch="${paddedEpoch}"
                echo "Accepted padded enforcement date: ${latestPaddedDateRaw}" >&2
                return 0
            fi
            echo "WARNING: Padded enforcement date is in the past: ${latestPaddedDateRaw}" >&2
        else
            if (( elapsedSeconds == 0 )); then
                echo "No padded enforcement date found yet, waiting up to $((DDM_PADDED_DATE_WAIT_SECONDS/60)) minutes..." >&2
            fi
        fi

        sleep "${DDM_PADDED_DATE_CHECK_INTERVAL}"
        (( elapsedSeconds += DDM_PADDED_DATE_CHECK_INTERVAL ))
    done

    echo "WARNING: Timed out waiting for padded enforcement date after ${DDM_PADDED_DATE_WAIT_SECONDS} seconds" >&2
    return 1
}

# Main DDM deadline resolution function
resolveDDMEnforcementFromInstallLog() {
    local line candidateKey index latestIndex
    local latestTimestamp="" highestPriority=0 currentPriority
    local distinctCandidateCount=0

    local -a candidateSourceTypes=()
    local -a candidateTimestamps=()
    local -a candidateEnforcedDates=()
    local -a candidateVersions=()
    local -a candidateBuilds=()
    local -a candidateRawLines=()
    local -a filteredIndexes=()
    typeset -A seenCandidateIndexes=()

    # Reset state
    ddmResolverStatus=""
    ddmResolverReason=""
    ddmResolverSuppressionType=""
    ddmVersionString=""
    ddmBuildVersionString=""
    ddmEnforcedInstallDate=""
    ddmDeclarationLogTimestamp=""
    ddmResolverFailureMarker=""

    # Load install.log window
    if ! loadDDMLogLines; then
        ddmResolverStatus="missing"
        ddmResolverReason="No DDM entries found in install.log"
        return 1
    fi

    # Collect all DDM declaration candidates
    for line in "${ddmRecentInstallLogWindow[@]}"; do
        if ! parseDDMDeclarationFromLine "${line}"; then
            continue
        fi

        candidateKey="${parsedDDMSourceType}|${parsedDDMEnforcedInstallDate}|${parsedDDMVersionString}|${parsedDDMBuildVersionString}"

        # Deduplicate: keep latest timestamp for each unique declaration
        if [[ -n "${seenCandidateIndexes[${candidateKey}]}" ]]; then
            index="${seenCandidateIndexes[${candidateKey}]}"
            if [[ "${parsedDDMLogTimestamp}" > "${candidateTimestamps[$index]}" ]]; then
                candidateTimestamps[$index]="${parsedDDMLogTimestamp}"
                candidateRawLines[$index]="${line}"
            fi
            continue
        fi

        candidateSourceTypes+=( "${parsedDDMSourceType}" )
        candidateTimestamps+=( "${parsedDDMLogTimestamp}" )
        candidateEnforcedDates+=( "${parsedDDMEnforcedInstallDate}" )
        candidateVersions+=( "${parsedDDMVersionString}" )
        candidateBuilds+=( "${parsedDDMBuildVersionString}" )
        candidateRawLines+=( "${line}" )
        seenCandidateIndexes[${candidateKey}]="${#candidateSourceTypes[@]}"
    done

    if [[ ${#candidateSourceTypes[@]} -eq 0 ]]; then
        ddmResolverStatus="missing"
        ddmResolverReason="No DDM declaration candidates found in install.log"
        return 1
    fi

    # Find latest timestamp
    latestTimestamp="${candidateTimestamps[1]}"
    for (( index = 2; index <= ${#candidateTimestamps[@]}; index++ )); do
        if [[ "${candidateTimestamps[$index]}" > "${latestTimestamp}" ]]; then
            latestTimestamp="${candidateTimestamps[$index]}"
        fi
    done

    # Filter to candidates with latest timestamp
    for (( index = 1; index <= ${#candidateSourceTypes[@]}; index++ )); do
        if [[ "${candidateTimestamps[$index]}" == "${latestTimestamp}" ]]; then
            filteredIndexes+=( "${index}" )
        fi
    done

    # Find highest priority among filtered
    for index in "${filteredIndexes[@]}"; do
        currentPriority=$(ddmSourcePriority "${candidateSourceTypes[$index]}")
        (( currentPriority > highestPriority )) && highestPriority="${currentPriority}"
    done

    # Filter to highest priority
    filteredIndexes=()
    for (( index = 1; index <= ${#candidateSourceTypes[@]}; index++ )); do
        if [[ "${candidateTimestamps[$index]}" == "${latestTimestamp}" ]]; then
            currentPriority=$(ddmSourcePriority "${candidateSourceTypes[$index]}")
            if (( currentPriority == highestPriority )); then
                filteredIndexes+=( "${index}" )
            fi
        fi
    done

    # Check for conflicts
    distinctCandidateCount="${#filteredIndexes[@]}"
    if (( distinctCandidateCount != 1 )); then
        ddmResolverStatus="suppressed"
        ddmResolverSuppressionType="conflict"
        ddmResolverReason="Conflicting DDM declarations detected"
        echo "ERROR: ${ddmResolverReason}" >&2
        for index in "${filteredIndexes[@]}"; do
            echo "  Conflict: ${candidateVersions[$index]} | ${candidateEnforcedDates[$index]} | ${candidateBuilds[$index]}" >&2
        done
        return 1
    fi

    # Get the winning candidate
    latestIndex="${filteredIndexes[1]}"
    ddmVersionString="${candidateVersions[$latestIndex]}"
    ddmBuildVersionString="${candidateBuilds[$latestIndex]}"
    ddmEnforcedInstallDate="${candidateEnforcedDates[$latestIndex]}"
    ddmDeclarationLogTimestamp="${candidateTimestamps[$latestIndex]}"

    # Validate version string
    if ! isValidDDMVersionString "${ddmVersionString}"; then
        ddmResolverStatus="suppressed"
        ddmResolverSuppressionType="invalidVersion"
        ddmResolverReason="Invalid DDM version string: ${ddmVersionString}"
        return 1
    fi

    # The declaration stays in install.log after the Mac has updated
    if isDDMRequirementInstalled "${ddmVersionString}" "${ddmBuildVersionString}"; then
        ddmResolverStatus="compliant"
        ddmResolverReason="Installed macOS already meets DDM requirement ${ddmVersionString}"
        echo "${ddmResolverReason}" >&2
        return 1
    fi

    # Check for no-match failures
    if candidateHasNoMatchScanFailure "${ddmVersionString}"; then
        ddmResolverStatus="suppressed"
        ddmResolverSuppressionType="noMatch"
        ddmResolverReason="DDM declaration does not map to available update (${ddmResolverFailureMarker})"
        return 1
    fi

    ddmResolverStatus="resolved"
    if [[ -n "${ddmBuildVersionString}" && "${ddmBuildVersionString}" != "(null)" ]]; then
        echo "Resolved DDM declaration: ${ddmVersionString} (${ddmBuildVersionString})" >&2
    else
        echo "Resolved DDM declaration: ${ddmVersionString}" >&2
    fi
    echo "Enforcement date: ${ddmEnforcedInstallDate}" >&2
    return 0
}

# Function to get DDM deadline information (main entry point)
getDDMDeadlineInfo() {
    local deadlineEpoch nowEpoch secondsRemaining
    local deadlineHumanReadable

    # Resolve DDM enforcement from install.log
    if ! resolveDDMEnforcementFromInstallLog; then
        case "${ddmResolverStatus}" in
            missing)
                echo "No deadline found"
                ;;
            suppressed)
                echo "NODM"
                ;;
            compliant)
                echo "COMPLIANT"
                ;;
        esac
        return 1
    fi

    # Parse enforcement date to epoch
    deadlineEpoch=$(parseDateToEpoch "${ddmEnforcedInstallDate}")
    if [[ -z "${deadlineEpoch}" ]]; then
        echo "NODM"
        return 1
    fi

    ddmEnforcedInstallDateEpoch="${deadlineEpoch}"
    nowEpoch=$(/bin/date +%s)
    secondsRemaining=$(( deadlineEpoch - nowEpoch ))

    # Handle post-deadline scenario with padded enforcement date
    if (( secondsRemaining <= 0 )); then
        echo "Deadline has passed, checking for padded enforcement date..." >&2
        if resolvePaddedEnforcementDateForCandidate; then
            deadlineEpoch="${ddmResolvedPaddedEpoch}"
            ddmEnforcedInstallDateEpoch="${deadlineEpoch}"
            secondsRemaining=$(( deadlineEpoch - nowEpoch ))
            if (( secondsRemaining <= 0 )); then
                echo "Deadline is OVERDUE"
                return 0
            fi
        else
            echo "Deadline is OVERDUE"
            return 0
        fi
    fi

    # Format deadline for display
    deadlineHumanReadable=$(formatEpochForDisplay "${deadlineEpoch}")
    echo "${deadlineHumanReadable}"
}

prerequisitesCheck() {
    
# Check if swiftDialog is installed
if [[ ! -x "${DIALOG_BIN}" ]]; then
    echo "Error: swiftDialog is not installed at ${DIALOG_BIN}"
    if [[ -z "${JAMF_EVENT_SWIFT_DIALOG}" ]]; then
        echo "Error: Set JAMF_EVENT_SWIFT_DIALOG to install swiftDialog automatically"
        exit 1
    fi
    echo "Installing swiftDialog..."
    if "${JAMF_BIN}" policy -event "${JAMF_EVENT_SWIFT_DIALOG}"; then
        echo "swiftDialog installed successfully"
    else
        echo "Failed to install swiftDialog"
        exit 1
    fi
    # Verify installation succeeded
    if [[ ! -x "${DIALOG_BIN}" ]]; then
        echo "Error: swiftDialog installation failed"
        exit 1
    fi
fi

# Check if OS updates are available (skip in test mode)
if [[ "${TEST_MODE}" != "true" ]]; then
    echo "Checking for macOS updates (this may take up to 60 seconds)..."
    local swuOutput
    local macOSUpdateTitle
    swuOutput=$(/usr/sbin/softwareupdate -l 2>&1)
    macOSUpdateTitle=$(/usr/bin/printf '%s\n' "${swuOutput}" | /usr/bin/grep -m 1 -E '^[[:space:]]*Title:[[:space:]]*macOS([[:space:]]|,)|^[[:space:]]*[*][[:space:]]*Label:[[:space:]]*macOS' | /usr/bin/sed -E 's/^[[:space:]]*Title:[[:space:]]*//; s/^[[:space:]]*[*][[:space:]]*Label:[[:space:]]*//')
    if [[ -z "${macOSUpdateTitle}" ]]; then
        if resolveDDMEnforcementFromInstallLog; then
            macOSUpdateTitle="DDM-enforced macOS ${ddmVersionString}"
            echo "softwareupdate did not list a macOS update; using the resolved DDM declaration"
        else
            echo "No macOS updates available"
            exit 0
        fi
    fi
    echo "Detected macOS update: ${macOSUpdateTitle}"
    if /usr/bin/printf '%s\n' "${macOSUpdateTitle}" | /usr/bin/grep -qi "Background Security Improvement"; then
        echo "Update is a Background Security Improvement. Exiting without showing dialog."
        exit 0
    fi
    echo "macOS update requiring reboot found"
else
    echo "TEST MODE: Skipping OS update check"
fi

# The banner is optional: problems with it never stop the reminder
brandImage=""
if [[ "${USE_BANNER}" != "true" ]]; then
    echo "Banner disabled"
elif [[ -n "${BRAND_IMAGE_URL}" ]]; then
    # A URL is set up, so the brand icons policy is never run
    local imageType
    imageType=$(/usr/bin/curl -fsSL --proto '=https' --max-time 10 -o /dev/null -w '%{content_type}' "${BRAND_IMAGE_URL}")
    if [[ $? -eq 0 && "${imageType}" == image/* ]]; then
        brandImage="${BRAND_IMAGE_URL}"
    elif [[ -f "${BRAND_IMAGE_PATH}" ]]; then
        echo "Brand image URL is unreachable or not an image, using the local file"
        brandImage="${BRAND_IMAGE_PATH}"
    else
        echo "Brand image URL is unreachable or not an image, continuing without a banner"
    fi
else
    if [[ -n "${BRAND_IMAGE_PATH}" && ! -f "${BRAND_IMAGE_PATH}" && -n "${JAMF_EVENT_BRAND_IMAGE}" ]]; then
        echo "Brand image not found. Installing icons..."
        "${JAMF_BIN}" policy -event "${JAMF_EVENT_BRAND_IMAGE}" || echo "Failed to install brand icons"
    fi
    if [[ -f "${BRAND_IMAGE_PATH}" ]]; then
        brandImage="${BRAND_IMAGE_PATH}"
    else
        echo "No image at BRAND_IMAGE_PATH '${BRAND_IMAGE_PATH}', continuing without a banner"
    fi
fi

# Get logged in user
loggedInUser=$(/usr/sbin/scutil <<< "show State:/Users/ConsoleUser" | /usr/bin/awk '/Name :/ && ! /loginwindow/ {print $3}')

# Wait for user to log in (timeout after 4 hours)
local loginWaitSeconds=0
local loginTimeout=14400
while [[ -z "${loggedInUser}" ]]; do
    if (( loginWaitSeconds >= loginTimeout )); then
        echo "Error: No user logged in after 4 hours, exiting"
        exit 1
    fi
    echo "No user logged in, waiting..."
    sleep 5
    (( loginWaitSeconds += 5 ))
    loggedInUser=$(/usr/sbin/scutil <<< "show State:/Users/ConsoleUser" | /usr/bin/awk '/Name :/ && ! /loginwindow/ {print $3}')
done

echo "User logged in: ${loggedInUser}"
}

############# Script Execution #############

prerequisitesCheck

# Get DDM deadline or use fallback
if [[ "${TEST_MODE}" == "true" ]]; then
    echo "TEST MODE: Using mock deadline"
    deadline="Mon, 30-Dec-2040, 5:00 p.m."
else
    deadline=$(getDDMDeadlineInfo)
    if [[ "${deadline}" == "COMPLIANT" ]]; then
        echo "No pending DDM deadline, exiting without showing dialog"
        exit 0
    fi
    if [[ "${deadline}" == "NODM" || "${deadline}" == "No deadline found" || -z "${deadline}" ]]; then
        # No DDM deadline is abnormal when updates are available
        echo "ERROR: No DDM deadline found (DDM not configured or logs missing), exiting"
        exit 1
    fi
fi

# Check if deadline is overdue
if [[ "${deadline}" == "Deadline is OVERDUE" ]]; then
    echo "ERROR: Deadline has passed but the device has not updated, exiting"
    exit 1
   
else
    deadlineMessage="on ${deadline}"
fi

# Display dialog and capture result (width/height optimized for banner image)
loggedInUID=$(/usr/bin/id -u "${loggedInUser}")
/bin/launchctl asuser "${loggedInUID}" "${DIALOG_BIN}" \
    --title "none" \
    --message "## **The latest OS software update is available for your Mac.** \n\n**We recommend updating as soon as possible to avoid potential security risks and to improve system stability.**\n\n**Please note that your device will automatically restart and update ${deadlineMessage}**\n\n\n**You can update your Mac at any time by: clicking on Apple menu → System Settings  → General → Software Update → Update Now.**" \
    --messagefont "size=15" \
    --appearance light \
    --icon "none" \
    --blurscreen \
    ${brandImage:+--bannerimage} ${brandImage:+"${brandImage}"} \
    --width 870 \
    --height 390 \
    --button1text "Open Software Update" \
    --button2text "Remind Me Tomorrow"

exitCode=$?

case "${exitCode}" in
    0)  # User clicked "Open Software Update"
        /bin/launchctl asuser "${loggedInUID}" /usr/bin/open "x-apple.systempreferences:com.apple.preferences.softwareupdate"
        ;;
    2)  # User clicked "Remind Me Tomorrow"
        exit 0
        ;;
    *)  # Other (dismissed, etc.)
        exit "${exitCode}"
        ;;
esac

exit 0