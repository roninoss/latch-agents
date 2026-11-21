# Latch for Agents security policy

## Supported versions

Security fixes target the latest published 0.1.x source preview. Earlier development builds are unsupported.

## Report a vulnerability privately

Email [dan@danstepanov.com](mailto:dan@danstepanov.com) with the affected version, macOS version, impact, and reproduction details using synthetic data. Please keep passcodes, tokens, and protected app content out of the report. Use email or [GitHub private vulnerability reporting](https://github.com/roninoss/latch-agents/security/advisories/new) when enabled. Public issues are for ordinary bugs.

If you suspect a token was exposed, revoke it in authenticated Latch for Agents settings and remove its saved login Keychain item.

## Supported threat model

Latch for Agents is a cooperative window lock for a trusted macOS user account. It does not enforce app data isolation or caller identity within that account. The source describes the local socket, command schema, grant checks, and public Keychain item names. Credentials are generated or chosen per installation. Keep the operating system's protections in place and use the macOS lock screen when leaving the computer.
