# Security policy

Friday hears your microphone, sees your screen, controls your Mac and keeps a local memory of what you do. A bug that leaks any of that is a security bug.

## Reporting

Please **don't open a public issue**. Report privately through GitHub's [security advisories](https://github.com/kristianvast/friday/security/advisories/new), or email kristian@agrointel.no.

Include what an attacker can reach, the steps to reproduce it, and the Friday version (menu bar → About). You'll get a reply within a week. Fixes ship in the next release, and you're credited in it unless you'd rather not be.

## In scope

- Audio, screen content, captured activity or memory leaving the Mac without the user turning that on.
- Another app, web page or MCP client reading Friday's memory or driving her tools without permission.
- Prompt injection from on-screen or captured content that makes Friday act without the user.
- Secret masking in `Capture.swift` that misses a password field or a token.
- Bypassing the Friday Cloud gateway (`server/`): sign-in, invite allowlist, quota, or reaching the server-held key.

## Supported versions

Only the latest release gets fixes.
