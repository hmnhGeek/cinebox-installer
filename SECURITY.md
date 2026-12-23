# Security policy

## Reporting a vulnerability

Please do not post exploit details in a public issue.

1. Use GitHub's **Report a vulnerability** button on this repository's Security tab (private vulnerability reporting).
2. If that button is not available, open an issue that says only that you have a security report, with no technical detail, and the owner will arrange a private channel.

Please include the version, what you did and what happened. You will get a reply as soon as the owner can, usually within a week.

## Scope and safe use

- CineBox is a personal, self-hosted app. It answers only the computer it runs on until LAN mode is turned on from the tray menu. Other devices must then enter a one-time code shown on that computer.
- Everyone signs in with an account. Administrators can do everything the app can; members can watch only the collections they are given. LAN mode uses plain HTTP, so someone who can read your network traffic could copy a password, a code or a cookie. Use it only on a network you trust and do not expose it to the internet.
- The assistant and TMDB keys are entered in the app and stored by the server. Never share your database or its key file.
- Download releases only from the official repositories (see `BRAND.md`). Builds from other places are not supported.

## Supported versions

Only the latest release receives fixes.
