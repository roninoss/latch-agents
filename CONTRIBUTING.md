# Contributing

For bugs, include the Latch for Agents version, macOS version, a minimal reproduction, and expected and observed behavior. Use fixture data. Report security issues privately through [SECURITY.md](SECURITY.md).

Keep changes focused. Run `swift build` and `swift test` on macOS. The full Swift suite uses temporary Keychain entries with generated names. On runners without an unlocked login Keychain, set `LATCH_SKIP_KEYCHAIN_TESTS=1` to skip those integration tests explicitly.

Use the [desktop test instructions](E2E/README.md) for window or interaction changes. For changes in authorization, cover denial, expiry, or revocation where relevant. Keep generated apps, private configuration, and diagnostic output out of commits.
