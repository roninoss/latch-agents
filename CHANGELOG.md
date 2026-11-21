# Latch for Agents 0.1.0

First source preview of Latch for Agents for macOS 14 or later.

- Protect selected app windows with a Latch for Agents passcode or supported biometrics. Lock again on inactivity or when the desktop session ends.
- Use `latchctl` to check status, relock, or request a bounded app grant. Optional agent tokens have their own lifetime and app scope and can be read directly from the login Keychain.
- Build the optional Latch for Agents Access helper for bounded Messages inspection and navigation under an existing grant.

Latch for Agents assumes a trusted macOS account. See the security boundary and build instructions in the README.
