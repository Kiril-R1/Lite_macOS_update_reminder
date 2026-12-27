# Lite macOS Update Reminder

A lightweight [swiftDialog](https://github.com/swiftDialog/swiftDialog) reminder for Macs managed with Jamf Pro. It shows users their macOS update deadline and gives them a shortcut to Software Update.

**Jamf Pro sets the deadline. This script only displays it.** The script requires a Jamf Pro Blueprint that uses the **Software Updates** component to enforce an update through Apple's Declarative Device Management (DDM). It does not download, install, or enforce macOS updates.

**The Jamf Pro policy controls how often the script runs.** For daily reminders, set the policy's execution frequency to **Once every day**.

[View the script](./lite_macOS_update_reminder.sh) · [Deployment guide and troubleshooting](https://github.com/Kiril-R1/Lite_macOS_update_reminder/wiki) · [Dialog preview](./wiki/images/reminder-dialog-preview.png)

## What users see

![macOS update reminder showing a sample deadline and the Remind Me Tomorrow and Open Software Update buttons](./wiki/images/reminder-dialog-preview.png)

When an update is pending and the script finds a future enforcement deadline, it displays the date and time with two options:

- **Open Software Update** opens **System Settings > General > Software Update**.
- **Remind Me Tomorrow** closes the dialog without changing the deadline. The next reminder depends on the Jamf policy schedule, not a timer in the script.

## Deploy with Jamf Pro

1. **Set the update deadline.** In a Jamf Pro Blueprint, configure the [Software Updates component](https://learn.jamf.com/r/en-US/jamf-pro-blueprints-configuration-guide/Configuring_the_Software_Updates_Component) with the target macOS version and enforcement deadline. Deploy the Blueprint to a pilot group of enrolled Macs.
2. **Prepare swiftDialog.** Create a Jamf policy that installs swiftDialog and assign it a **Custom** trigger. Enter that trigger name in `JAMF_EVENT_SWIFT_DIALOG` so the script can install or restore swiftDialog when needed.
3. **Configure the script.** Review **ADMIN SETTINGS** in [lite_macOS_update_reminder.sh](./lite_macOS_update_reminder.sh), then upload the script to Jamf Pro.
4. **Schedule the reminder.** Create a computer policy, add the script to the **Scripts** payload, and scope it to the same pilot group. Set the trigger to **Recurring Check-in** and the execution frequency to **Once every day**.
5. **Verify before expanding the scope.** Run the policy on a pilot Mac with a logged-in user and a pending update. Compare the displayed deadline with the Blueprint and confirm that reminders stop after the Mac meets the target version and build.

## Configuration

The script checks for swiftDialog on every run. If the executable is missing, it runs the configured installer policy and checks again. If no trigger is configured or installation fails, the script exits with an error.

| Setting | Default | Purpose |
| --- | --- | --- |
| `JAMF_EVENT_SWIFT_DIALOG` | Empty | Custom trigger for the swiftDialog installer policy. |
| `DIALOG_BIN` | `/usr/local/bin/dialog` | Change only if swiftDialog is installed elsewhere. |
| `JAMF_BIN` | `/usr/local/bin/jamf` | Change only if the Jamf binary is installed elsewhere. |
| `TEST_MODE` | `false` | Set to `true` to preview the dialog with a mock deadline. |
| `USE_BANNER` | `true` | Set to `false` to skip all banner handling. |
| `BRAND_IMAGE_URL` | Empty | HTTPS URL for a banner image. Takes priority over the local file. |
| `BRAND_IMAGE_PATH` | Empty | Full path to a local PNG or JPG on the Mac. |
| `JAMF_EVENT_BRAND_IMAGE` | Empty | Custom trigger for a policy that installs the local banner. |

### Optional banner

If the URL is unavailable or does not return an image, the script tries the existing local file. It runs the banner installer policy **only when no URL is configured** and the specified local file is missing. If no image is available, the reminder still appears without a banner.

### Preview and customize the dialog

Set `TEST_MODE=true` on a test Mac to preview the wording, buttons, and banner. Test mode skips the update and DDM checks but still checks for swiftDialog and waits for a logged-in user.

To change the layout or wording, follow the **DIALOG APPEARANCE** notes in the script. Keep `${deadlineMessage}` where the deadline should appear. See the [swiftDialog documentation](https://github.com/swiftDialog/swiftDialog/wiki) for supported options.

**Restore `TEST_MODE=false` before testing a real deadline or deploying to users.**

## When no reminder appears

- **No pending update:** If `softwareupdate -l` lists no macOS update, the script checks for an applicable DDM declaration before exiting. It also skips reminders if the Mac already meets the target version and build or if the first matching update is a Background Security Improvement.
- **Missing or conflicting deadline:** The script reads only the current `/var/log/install.log`, not rotated or archived logs. If it cannot identify a valid deadline, it does not display a reminder.
- **Past deadline:** The script waits up to five minutes for a revised enforcement date in the log. If it finds no future date, it exits without showing the dialog.
- **No logged-in user:** The script waits up to four hours for a user to log in before exiting with an error.

Check the Jamf policy log and the [troubleshooting guide](https://github.com/Kiril-R1/Lite_macOS_update_reminder/wiki#troubleshooting) if you expected a reminder.

## Inspiration

This script was inspired by Dan K. Snelson's **DDM OS Reminder**, a more robust project with an MDM-agnostic workflow.

**DDM OS Reminder:** [Blog post](https://snelson.us/2026/10/ddm-os-reminder-5-0-0/) · [GitHub repository](https://github.com/dan-snelson/DDM-OS-Reminder)

I needed a lighter-weight, simpler solution tailored to Jamf Pro, so I wrote this script.

## License

Copyright (c) 2026 Kiril Rakov. This project is licensed under the [MIT License](./LICENSE). Include the copyright and permission notices when distributing copies or substantial portions of the software.

## Disclaimer

This script is provided “as is,” without express or implied warranties, including warranties of merchantability, fitness for a particular purpose, and non-infringement.

To the fullest extent permitted by applicable law, the author disclaims liability for damages arising from the use, modification, deployment, or inability to use this script, including data loss, system failures, unintended restarts, service interruptions, and business disruption.

**Use at your own risk.** You are responsible for reviewing and testing the script in a non-production environment before deployment and for complying with applicable laws and your organization's policies. Verify the displayed deadline against the Jamf Pro Blueprint before deploying broadly.

Compatibility with current or future versions of macOS, Jamf Pro, and swiftDialog is not guaranteed. The author has no obligation to provide maintenance, updates, or technical support.

This is an independent community project. It is not affiliated with, endorsed by, or supported by Apple, Jamf, or the developers of swiftDialog.
