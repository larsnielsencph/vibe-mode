# VibeMode 1.1

VibeMode is a native menu bar app for Apple Silicon MacBook Air, targeting macOS 14 and later. It helps keep terminals, coding agents and local servers running with the lid closed. The app builds locally with Swift 6, Apple frameworks and ad hoc signing.

[Dansk installationsguide](INSTALL-DA.md) · [Brand assets](Branding/README.md) · [MIT license](LICENSE)

## Build and update

Use full Xcode with Swift 6 and the macOS SDK. The development build was checked with Xcode 27.3. The OS requirement for your Xcode version may be higher than the app's minimum. From the directory containing `VibeMode.xcodeproj` run the following.

```sh
./scripts/test.sh
./scripts/install-local.sh
```

The test command does not install or launch VibeMode. The installer builds an arm64 Release app, checks its signature, stages a copy in Applications, keeps the previous version and opens the new one. Switch the existing app to Normal, confirm sleep and quit before upgrading. An existing process or a pending 1.1 recovery marker blocks installation.

The main Xcode project contains the battery and temperature checks from Cursor commit `9d53b07` together with the GitHub project and artwork. A second clone is unnecessary.

## Using Vibe

- Join Wi-Fi or a hotspot first. VibeMode tries to maintain Wi-Fi power if it was already on. Connectivity and job progress are not guaranteed.
- Review the quit list. Only regular applications outside the allowlist can receive a normal Quit request and may display a save dialog. Accessory apps (including menu bar helpers), Finder, protected system processes and apps directly listening on local TCP ports are excluded. Add your editor or terminal explicitly if a child process runs the server. An incomplete port scan leaves all apps open.
- The default allowlist includes ChatGPT/Codex, Claude, Cursor, Grok Bot, Gemini, Perplexity, Terminal, iTerm2, Warp and Ghostty. Use Settings → Allowlist to edit it. Removed defaults stay removed after migration.
- Vibe refuses to start at or below your battery limit while unplugged (15% by default) or under critical thermal pressure. During a session either condition triggers a return to Normal. The battery slider takes effect immediately.
- Keep the Mac on a stable, ventilated surface. Avoid running it inside a closed bag. macOS and hardware protections can still sleep or throttle it. See [Apple's temperature guidance](https://support.apple.com/en-ie/102336).

## Power and permissions

**Temporary only** uses a private IOKit lid override and an idle sleep assertion. It changes no persistent permissions. The private API can stop working after system updates. Cancelling an administrator prompt cancels activation.

**Install helper** explicitly grants the current account password-free access to exactly two actions on a root-owned utility. Review [the installer](scripts/install-passwordless-pmset.sh) before approving. Other processes under that account can invoke those actions. Touch ID protects manual changes inside the app. If biometrics are unavailable, macOS device authentication is used. Automatic recovery does not prompt.

Installing the helper replaces the older VibeMode sudoers file and boot job. Upgrading the app alone leaves those files unchanged. To migrate or remove a legacy rule use Settings → Power. The app is unsandboxed and intended for local builds.

The helper records ownership under `/private/var/db/dk.lars.vibemode.active` before setting `SleepDisabled` from 0 to 1. It only clears a marked session and verifies the reset before removing the marker. When sleep was already disabled by another tool, VibeMode leaves that setting alone. The boot job is scheduled for the next boot. It only attempts recovery of a marked session.

**Sleep restoration unconfirmed** means the Mac may still be awake. Check Settings → Power and use **Retry sleep restoration**. The app also checks for interrupted sessions on launch. Version 1.0 did not reliably track ownership. Verify an old session manually before resetting another tool's settings.

```sh
pmset -g
# Only to enable system-wide sleep deliberately
sudo pmset -a disablesleep 0
pmset -g
```

## Verification

The shared Xcode scheme runs unhosted XCTest cases against the app sources without its entry point. The tests use simulated power changes. [GitHub Actions](.github/workflows/test.yml) runs the same [local checks](scripts/test.sh) on pushes and pull requests, including the helper with a fake power utility, network fixtures, tests and a signed Release build.

Before distribution, test installation, first authorization, cancellation, Touch ID, helper replacement and removal, a restart with and without a pending marker, real lid closure, power changes and hotspot reconnection on a dedicated Mac. Verify the actual sleep flag, menu state and a harmless job before and after each transition. Use simulated heat for thermal tests.
