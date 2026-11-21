# Desktop tests

Run with Xcode 16 or later on an unlocked macOS desktop in a dedicated local test account. The suite drives the mouse and keyboard through XCTest. Approve Xcode's test automation prompt if macOS presents one. Leave the desktop idle during the run. Use an account with no release instance of Latch for Agents running.

```sh
./scripts/e2e.sh
```

The script regenerates the Xcode project, builds an isolated test app and two fixture apps, registers them for discovery, and runs the tests in series. Each test starts with fixture credentials, an empty app list, and a fresh vault and socket under the temporary directory. The test runner entitlement is scoped to the current user's test directory. The script leaves installed Latch for Agents services alone. Logs and result bundles under `.build/e2e-results` may include desktop screenshots. Review them privately.

The real Messages window regression is skipped by default. To include it, use a disposable macOS account signed out of Messages and run:

```sh
LATCH_E2E_INCLUDE_MESSAGES=1 ./scripts/e2e.sh
```

The suite checks window hiding, authentication, app and settings grants, timeouts, cooldowns, and token expiry and rotation. It checks biometric availability but requires a person and supported hardware to verify biometric authentication. Exercise the optional Accessibility helper separately on a test account.
