# Lite macOS Update Reminder

Lite macOS Update Reminder is a script for deployment through Jamf Pro. It displays a swiftDialog reminder for a macOS update deadline declared by a Jamf Pro Blueprint using Apple's Declarative Device Management (DDM).

> **Required workflow:** This script is designed for DDM software update enforcement deployed through a Jamf Pro Blueprint's **Software Updates** component. It does not configure the Blueprint, create a DDM declaration, download or install the update, or enforce the deadline. Other update-enforcement workflows are not supported by this project.

## What it does

The script checks for an available macOS update and reads DDM-related entries in `/var/log/install.log` to determine the target version and enforcement deadline. If an update is pending and the deadline can be resolved, it displays the deadline in a swiftDialog window with the screen behind it blurred. The user can choose **Open Software Update** or **Remind Me Tomorrow**.

The script does not display a reminder if no applicable update/deadline is found, the Mac already meets the resolved DDM version and build, or the enforcement deadline has passed without a usable future padded deadline. See [Behavior and limitations](#behavior-and-limitations).

## Requirements

- Jamf Pro with Blueprints and the **Software Updates** component available and configured.
- Target Macs enrolled in Jamf Pro, eligible for the selected DDM update, and in scope for the deployed Blueprint.
- swiftDialog installed at `/usr/local/bin/dialog` by default. If it is installed elsewhere, update `DIALOG_BIN`; to install it automatically when missing, configure `JAMF_EVENT_SWIFT_DIALOG` with the custom trigger for its Jamf installer policy.
- A logged-in user to display the dialog.

Blueprint availability, eligibility requirements, and supported enforcement options can vary by Jamf Pro and macOS version. Check Jamf's current [Software Updates component documentation](https://learn.jamf.com/r/en-US/jamf-pro-blueprints-configuration-guide/Configuring_the_Software_Updates_Component) for requirements specific to your environment.

## Deployment

### 1. Configure and deploy the DDM Blueprint

Configure DDM enforcement before deploying the reminder script:

1. In Jamf Pro, create or edit a Blueprint.
2. Add the **Software Updates** component.
3. Choose an enforcement option available in your environment, such as a specific OS version and time or the latest OS version with an enforcement period.
4. Configure the target version and enforcement timing according to your organization's update policy.
5. Scope the Blueprint to a pilot group of eligible Macs and deploy it.
6. Confirm the Blueprint is deployed to a test Mac and that its DDM declaration is active before testing this script.

**Software Updates is required.** Configure it to specify the target macOS version and the deadline for installing it. The script reads this DDM declaration to show the deadline reminder.

The **Software Update Settings** component is unrelated to this script. Configure it independently according to your organization's needs; the script does not read or depend on it directly.

### 2. Configure the script

Before uploading `OS_update_reminder.sh` to Jamf Pro, edit the **ADMIN SETTINGS** section near the top of the file:

| Variable | Configuration |
|---|---|
| `USE_BANNER` | Set to `true` to enable optional banner handling, or `false` to disable it. |
| `BRAND_IMAGE_PATH` | Optional local PNG or JPG path. Used if no URL is configured, or as fallback when the URL cannot be used. |
| `BRAND_IMAGE_URL` | Optional HTTPS URL for a PNG or JPG image. When set, the script tries it before the local file. |
| `JAMF_EVENT_SWIFT_DIALOG` | Custom trigger for a Jamf policy that installs swiftDialog when it is missing. Leave empty if swiftDialog is already installed. |
| `JAMF_EVENT_BRAND_IMAGE` | Optional custom trigger for a Jamf policy that installs the local image at `BRAND_IMAGE_PATH`. |
| `TEST_MODE` | Set to `true` for a mock-deadline preview; set to `false` for normal operation. |
| `DIALOG_BIN` | Path to the swiftDialog executable. |
| `JAMF_BIN` | Path to the Jamf binary used to invoke custom-trigger policies. |

#### Banner behavior

- Set `USE_BANNER=false` to skip banner setup and show the dialog without an image.
- With `USE_BANNER=true` and a usable URL, the URL image is used.
- If the URL is unavailable or does not return an image, the script uses `BRAND_IMAGE_PATH` if that local file exists. Otherwise, it continues without a banner.
- When `BRAND_IMAGE_URL` is empty, the script uses the local image if it exists. If the file is missing and both `BRAND_IMAGE_PATH` and `JAMF_EVENT_BRAND_IMAGE` are set, it runs the corresponding Jamf custom-trigger policy to install the image. If no image is available afterward, the reminder appears without a banner.
- All banner settings and the banner installer event can be left empty when the banner is disabled or not needed.

#### Optional installer policies

If swiftDialog is not preinstalled, create a Jamf policy that installs it and assign the policy a **Custom** trigger. Put the exact trigger name in `JAMF_EVENT_SWIFT_DIALOG`. If swiftDialog is missing and this variable is empty, the script exits with an error.

For a local banner, an optional Jamf policy can install the image at `BRAND_IMAGE_PATH`. Assign it a **Custom** trigger and put that exact trigger name in `JAMF_EVENT_BRAND_IMAGE`.

### 3. Create the reminder policy

1. Upload the configured script to Jamf Pro.
2. Create a computer policy and add the script in its **Scripts** payload.
3. In **General**, select **Recurring Check-in** as the trigger.
4. Set the execution frequency to **Once every day**.
5. Scope the policy to the pilot Macs that receive the DDM Blueprint.
6. Enable the policy and inspect its execution logs after the Macs check in.

The policy runs at an eligible recurring check-in, not at a guaranteed exact time. See Jamf's [policy creation documentation](https://learn.jamf.com/r/en-US/jamf-pro-documentation-current/Creating_a_Policy).

## Testing

### Preview the dialog

1. Set `TEST_MODE=true` and deploy to a test Mac with a logged-in user.
2. Verify the dialog text, layout, buttons, and optional banner.
3. Set `TEST_MODE=false` and update the Jamf policy before normal deployment.

Test mode skips the update-availability and DDM-deadline checks and uses a mock deadline. It does **not** test whether the Blueprint is deployed or whether a real DDM deadline can be read. The script still checks swiftDialog, handles the banner settings, and waits for a logged-in user.

## Behavior and limitations

- After checking that swiftDialog is installed, the script checks for a macOS update before handling the banner or logged-in user. If no macOS update title is found, it tries to resolve a DDM declaration from the log; if neither check identifies a pending update, it exits without showing a reminder. `TEST_MODE=true` skips these update and DDM checks.
- The script reads matching DDM-related lines from the current `/var/log/install.log`. It does not read rotated or archived install logs.
- A deployed Blueprint alone does not guarantee that the script can resolve a deadline. The declaration must apply to the Mac and produce log entries that the script recognizes.
- If the deadline has passed, the script checks for a future padded enforcement date in the current log. It waits up to approximately five minutes for one to appear; without a usable future date, it exits without showing the dialog.
- A Mac that meets the resolved DDM version/build does not receive a reminder.
- The script waits up to four hours for a logged-in user.
- swiftDialog is required even if the banner is disabled.

## Customizing the dialog

The **DIALOG APPEARANCE** notes near the top of the script describe the swiftDialog options in the **Display dialog** section near the bottom. That section controls the message, message font size/color, appearance, window dimensions, and button labels. Keep `${deadlineMessage}` in the message where the resolved deadline should appear.

See the [swiftDialog documentation](https://github.com/swiftDialog/swiftDialog/wiki) for its supported options.

## Disclaimer

This script is free to use, modify, and share. It is provided “as is,” without warranties of any kind. Use it at your own risk. Review and test it in a non-production environment before deploying it. The author accepts no responsibility or liability for consequences arising from its use.
