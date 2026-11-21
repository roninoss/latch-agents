# Latch for Agents

Latch for Agents is a macOS menu bar app that hides selected app windows until you authenticate. It gives a trusted local agent short access to a protected app without sharing your Latch for Agents passcode. Agents can use a scoped token from the login Keychain with `latchctl`. The app runs inside a signed in macOS desktop session and leaves the Mac lock screen to macOS.

**Status:** 0.1.0 is a source preview for a trusted macOS account. Keep using the macOS lock screen for unattended access.

## Build and install

Use macOS 14 or later, Xcode 16 or later with Swift 6, and Python 3.9 or later. Select that Xcode installation, then clone and build the source.

```sh
git clone https://github.com/roninoss/latch-agents.git
cd latch-agents
swift build
swift test
./scripts/build.sh
```

The build script creates a locally signed `dist/Latch for Agents.app` and `dist/latchctl`. Source builds use ad hoc signing. Open the app from `dist` to try it, or run `./scripts/install.sh` from a logged in desktop session to install it under `~/Applications`, put `latchctl` in `~/.local/bin`, and start it at login. Use a dedicated macOS account if you already have Latch for Agents installed. The installer refuses to replace an existing app or command.

Open Latch for Agents, set a passcode, and check the protected app list. Messages is selected on first setup. Use authenticated settings to add or remove apps, change the inactivity timeout, and manage agent access. Use the bundle identifier reported by `status`.

```sh
~/.local/bin/latchctl status
~/.local/bin/latchctl unlock com.apple.MobileSMS --seconds 120
~/.local/bin/latchctl lock com.apple.MobileSMS
```

Run the commands on the same Mac as Latch for Agents. The interactive unlock prompts for the passcode without echoing it. A command grants access for up to five minutes, with inactivity able to end the grant sooner. It leaves app launch and activation to the caller.

## Agent access

1. In authenticated Latch for Agents settings, open **Remote access** and create a token. The token covers the apps protected at issuance. Use the shortest lifetime that fits the task.
2. In Keychain Access, create a generic password in the **login** Keychain. Set the item name to **Latch for Agents Token**, the account to your macOS short username, and the password to the token. If macOS asks for approval, run `latchctl token-check --authorize` locally and authorize only the intended `latchctl` executable. Ordinary reads never prompt.
3. Run the following commands for a bounded task. Relock the app when finished, including on errors.

```sh
~/.local/bin/latchctl token-check
~/.local/bin/latchctl unlock com.apple.MobileSMS --token-keychain --seconds 120
~/.local/bin/latchctl lock com.apple.MobileSMS
```

`token-check` verifies readability and format. The unlock request checks expiry and app scope. Rotate or revoke the token in Latch for Agents settings. When rotating, replace the corresponding Keychain value yourself. Keep the passcode and token out of arguments, environment variables, shell history, and agent logs.

### Optional Messages bridge

Build with `./scripts/build-access.sh`. Add `--install` to install the helper on a dedicated test account. Open **Latch for Agents Access**, grant Accessibility to that app in System Settings, and run `~/.local/bin/latch-access permissions`. The bridge operates on Messages after a separate Latch for Agents unlock. It supports bounded inspection, focusing Messages, and native search and row selection. It has no send command. Inspection can return private text and search terms are command arguments. Keep both out of shared logs and transcripts. Close the helper and remove its Accessibility permission when you no longer need it.

## Security boundary

Latch for Agents hides windows in the active desktop session and coordinates with the optional bridge. The local control socket checks the macOS user account and opens no network listener. The main app stores a salted passcode verifier and a token digest in Keychain. The client reads only the separately configured token item.

Run Latch for Agents and any agent under an account whose programs you trust. A program under the same account can invoke a Keychain approved client, and the socket authenticates the account rather than an individual binary. Latch for Agents does not encrypt protected app data, prevent access through other automation, hide notification previews, or protect against an administrator. The bridge checks access before and after operations. An operation in progress can race revocation. See [SECURITY.md](SECURITY.md) for reporting and version support.

See [CONTRIBUTING.md](CONTRIBUTING.md) for test instructions and [CHANGELOG.md](CHANGELOG.md) for release notes. Copyright 2026 Ronin Technologies LLC. Distributed under the [Apache License, Version 2.0](LICENSE).
