# Lite macOS Update Reminder

This guide explains how to configure and deploy `lite_macOS_update_reminder.sh` with Jamf Pro and how the reminder behaves.

> **Required:** The script is designed for macOS software update enforcement deployed through a Jamf Pro Blueprint's **Software Updates** component using Apple's Declarative Device Management (DDM). It does not configure the Blueprint, download or install updates, or enforce deadlines.

## Dialog preview

This is a test-mode preview. It uses a placeholder banner and a mock deadline; it is not a live DDM deadline.

![macOS update reminder dialog preview](images/reminder-dialog-preview.png)

## Requirements

- Jamf Pro with Blueprints and the **Software Updates** component available.
- Target Macs enrolled in Jamf Pro and in scope for the deployed Blueprint. The script checks for a pending macOS update/DDM enforcement and exits without showing a dialog when none is found.
- swiftDialog installed at `/usr/local/bin/dialog` by default. If it is installed elsewhere, update `DIALOG_BIN`; to install it automatically when missing, configure `JAMF_EVENT_SWIFT_DIALOG` with the custom trigger for its Jamf installer policy.
- A logged-in user to see the dialog.

Check Jamf's [Software Updates component documentation](https://learn.jamf.com/r/en-US/jamf-pro-blueprints-configuration-guide/Configuring_the_Software_Updates_Component) for current Jamf Pro and macOS requirements.

## 1. Configure DDM enforcement in a Blueprint

1. In Jamf Pro, create or edit a Blueprint.
2. Add the **Software Updates** component.
3. Choose an enforcement option available in your environment, such as a specific OS version and time or the latest OS version with an enforcement period.
4. Configure the target version and deadline according to your organization's update policy.
5. Scope the Blueprint to a pilot group of eligible Macs and deploy it.
6. Confirm the Blueprint and its DDM declaration have reached a test Mac before testing the reminder.

Configure the Blueprint's **Software Updates** component with the target macOS version and enforcement deadline. The script reads those values from the Mac's DDM logs. The separate **Software Update Settings** component does not affect this script.

## 2. Configure the script

Edit the **ADMIN SETTINGS** block near the top of `lite_macOS_update_reminder.sh`, then upload the edited script to Jamf Pro.

| Setting | What to configure |
|---|---|
| `USE_BANNER` | `true` to enable banner handling; `false` to disable the banner. |
| `BRAND_IMAGE_PATH` | Optional local PNG/JPG path on the Mac. |
| `BRAND_IMAGE_URL` | Optional HTTPS image URL. The script tries this before the local path. |
| `JAMF_EVENT_SWIFT_DIALOG` | Custom trigger for a Jamf policy that installs swiftDialog if it is missing. Set this if you want the script to install the app automatically when needed. |
| `JAMF_EVENT_BRAND_IMAGE` | Custom trigger for a policy that installs the local image if it is missing and no URL is configured. |
| `TEST_MODE` | Set to `true` to preview using a mock deadline. Set back to `false` for normal operation. |
| `DIALOG_BIN` | Path to the swiftDialog executable. |
| `JAMF_BIN` | Path to the Jamf binary used to invoke custom-trigger policies. |

### Banner behavior

- Set `USE_BANNER=false` to show the dialog without an image.
- If `USE_BANNER=true` and `BRAND_IMAGE_URL` is set and returns an image, the script uses the URL.
- If the URL cannot be used, the script falls back to `BRAND_IMAGE_PATH` if that file exists; otherwise it shows the reminder without a banner.
- If no URL is set, the script uses the local image if it exists. If it is missing and both `BRAND_IMAGE_PATH` and `JAMF_EVENT_BRAND_IMAGE` are set, the script invokes that Jamf policy.
- A banner is optional. Leave the image settings and image-install policy event empty if you do not need one.

The sample URL in the script is only a placeholder for testing; replace it with an approved image or clear it before deployment.

### Installer policies

The script checks for the swiftDialog executable at `DIALOG_BIN` on every run. If it is present, the script continues. If it is missing, the script runs the policy named by `JAMF_EVENT_SWIFT_DIALOG` and checks again. To install or restore swiftDialog automatically, create a Jamf policy that installs it, assign a **Custom** trigger, and set `JAMF_EVENT_SWIFT_DIALOG` to that exact trigger name. If the app is missing and the event is empty or the policy does not install it, the script exits with an error.

For a local banner, create a policy that installs the image at `BRAND_IMAGE_PATH`, assign it a **Custom** trigger, and enter that name in `JAMF_EVENT_BRAND_IMAGE`. The image policy is only invoked when the URL is not set and the local image is missing.

## 3. Create the reminder policy

1. In Jamf Pro, create a computer policy and add `lite_macOS_update_reminder.sh` in the **Scripts** payload.
2. In **General**, select **Recurring Check-in** as the trigger.
3. Set the execution frequency to **Once every day**.
4. Scope the policy to the pilot Macs that receive the DDM Blueprint.
5. Enable the policy and review its execution logs after the Macs check in.

The policy runs at an eligible recurring check-in, not at a guaranteed exact time. See Jamf's [policy creation documentation](https://learn.jamf.com/r/en-US/jamf-pro-documentation-current/Creating_a_Policy).

## What happens when the policy runs

1. The script checks for swiftDialog every time it runs. If the executable is missing, it invokes `JAMF_EVENT_SWIFT_DIALOG` if configured, then verifies that swiftDialog was installed.
2. Unless `TEST_MODE=true`, it runs `softwareupdate -l` and looks for a macOS update. If no macOS update title is found, it tries to resolve a DDM declaration from the log. If neither check indicates an applicable pending update, it exits without a dialog.
3. It resolves the target version/build and enforcement date from matching entries in the current `/var/log/install.log`.
4. If the Mac already meets the resolved version/build, it exits without a reminder.
5. If the deadline is in the future, it prepares the dialog. If the deadline has passed, it looks for a future padded enforcement date, waiting up to about five minutes for one to appear. If no usable future date is found, it exits without displaying the dialog.
6. It selects the optional banner and waits for a logged-in user. The wait for a user can last up to four hours.
7. It displays the deadline and the **Open Software Update** and **Remind Me Tomorrow** buttons.

**Open Software Update** opens the macOS Software Update settings. **Remind Me Tomorrow** closes the current dialog; the next reminder depends on the Jamf policy's next eligible run.

## Test before broad deployment

### Preview the dialog

1. Set `TEST_MODE=true` and deploy to a test Mac with a logged-in user.
2. Check the dialog layout, wording, buttons, and banner.
3. Set `TEST_MODE=false` and update the Jamf policy before production use.

Test mode skips the update-availability and DDM-deadline checks and uses a mock deadline. It does not verify the Blueprint or real deadline detection. swiftDialog, banner handling, and the logged-in user check still apply.

### Validate actual DDM behavior

On a pilot Mac that has received the Blueprint:

1. Run the policy with `TEST_MODE=false`.
2. Confirm the detected deadline matches the DDM enforcement configured for that Mac.
3. Test both dialog buttons and inspect the Jamf policy log.
4. Confirm the reminder stops after the Mac meets the DDM target version/build.

Test with the Jamf Pro and macOS versions used in your environment before expanding scope.

## Troubleshooting

| Symptom | Check |
|---|---|
| No reminder appears | Confirm an update is applicable, the Blueprint is deployed to the Mac, and the current `/var/log/install.log` contains DDM entries the script can parse. |
| `No DDM deadline found` | Verify the Blueprint declaration applies to the Mac and has reached it; inspect the Jamf policy log and current install log. |
| swiftDialog installation error | Confirm `JAMF_EVENT_SWIFT_DIALOG` matches the install policy's Custom trigger and that the policy installs swiftDialog at `DIALOG_BIN`. |
| No banner | Confirm `USE_BANNER=true` and check the URL, local path, and optional image-policy trigger. The reminder can continue without an image. |
| No logged-in user | The script waits up to four hours; run the policy when a user session is available. |

## Limitations

- The script reads matching DDM lines from the current `/var/log/install.log`; it does not search rotated or archived logs.
- A Blueprint being scoped to a Mac does not guarantee that the declaration is active or that the script can parse a deadline. Verify the declaration and behavior on a pilot Mac.
- The script checks the first matching macOS update title from `softwareupdate -l`; if that title is a Background Security Improvement, it exits without showing the reminder.
- The script is intended for the Blueprint/DDM workflow described above. Other enforcement workflows are not supported.

## Customize the dialog

Edit the swiftDialog options in the **Display dialog** section near the bottom of the script to change the message, font size/color, appearance, window dimensions, or button labels. Keep `${deadlineMessage}` in the message where the resolved deadline should appear.

See the [swiftDialog documentation](https://github.com/swiftDialog/swiftDialog/wiki) for its supported options.

## Disclaimer

This script is free to use, modify, and share. It is provided “as is,” without warranties of any kind. Use it at your own risk. Review and test it in a non-production environment before deploying it. The author accepts no responsibility or liability for consequences arising from its use.
