<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="Glance icon">
</p>

<h1 align="center">Glance</h1>

<p align="center">
  <a href="https://github.com/JaviGoni/glance/actions/workflows/tests.yml"><img src="https://github.com/JaviGoni/glance/actions/workflows/tests.yml/badge.svg?branch=main" alt="Tests"></a>
  <a href="https://github.com/JaviGoni/glance/releases/latest"><img src="https://img.shields.io/github/v/release/JaviGoni/glance?label=release&color=e05d44" alt="Release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/JaviGoni/glance?label=license&color=007ec6" alt="License"></a>
</p>

Native macOS menu bar app that shows what's left of your Claude Code and Codex 5-hour and weekly limits.

- **Menu bar:** remaining 5-hour and weekly percentage, with orange and red thresholds. The logo spins while Claude Code or Codex is working.
- **Several accounts:** one per config folder (`~/.claude*`, `~/.codex*`), each with its own thresholds if you want.
- **Pace forecast:** when you'll run out if you keep going like this.
- **Notifications:** low limits, resets, pace, expiring sessions and a daily summary.
- **Statistics:** 7- or 30-day history, tokens per model, estimated Claude cost at API prices and active sessions.
- **English and Spanish**, with Liquid Glass on macOS 27.

## Requirements

- macOS 15 or later
- Claude Code and/or Codex, already signed in
- To install the download: a Mac with Apple silicon
- To build it: Xcode with Swift 6

## Install

1. Download the zip from the [latest release](https://github.com/JaviGoni/glance/releases/latest) and unzip it.
2. Move Glance to your Applications folder, replacing the old one if you have it.
3. Glance is signed ad hoc, not notarized, so macOS blocks it until you run this in Terminal:

```bash
xattr -dr com.apple.quarantine /Applications/Glance.app
```

From then on, Glance [updates itself](#updates) when you ask it to.

## Build

```bash
./build.sh
```

This runs the tests and creates `build/Glance.app`. Move it to your Applications folder and open it.

## Updates

Glance checks this repository's latest release when it opens and once a day. If there is a newer build, it sends a notification, adds an icon to the menu bar item and shows an install button in the panel; it never installs by itself. Before replacing the app it checks the SHA-256 published by GitHub, the bundle, its build number and its code signature. Updates are not signed with a developer key, so they are as trustworthy as this GitHub account.

To publish one:

1. Set the version in `build.sh`, raise `BUILD_NUMBER`, add what's new to `WhatsNew.swift`, commit and push.
2. Run `./release.sh`, which tests, builds and creates `build/Glance-<version>-<build>.zip`.
3. Create a draft [release](https://github.com/JaviGoni/glance/releases/new) tagged `<version>`, attach that zip without renaming it, and publish it as the latest one. Without the zip, Glance doesn't announce it.

## What it reads and where it goes

Glance has no server, analytics or telemetry. It talks to Anthropic and OpenAI, with the sessions you already have on your Mac, and asks GitHub once a day for new versions and [model prices](data/prices.json), without sending anything about you.

- **Claude:** reads Claude Code's session from the Keychain or `.credentials.json`. When it expires, Glance renews it, updates Claude Code's copy and keeps its own in `~/Library/Application Support/Glance`, readable only by your user.
- **Codex:** reads the session in `auth.json` and never changes it.
- **Session logs:** read locally for the statistics, and never uploaded.

The usage endpoints are not public APIs, so they can change without notice and break Glance until it's updated.

## Feedback

[Report a problem](https://github.com/JaviGoni/glance/issues/new?template=bug.yml) or [suggest an idea](https://github.com/JaviGoni/glance/issues/new?template=idea.yml), here or from Settings → About. Issues are public, so leave out tokens, emails and anything from your company.

## Disclaimer

Glance is an unofficial project, not affiliated with or endorsed by Anthropic or OpenAI. Claude, Codex and their logos are trademarks of their respective owners and are not covered by this project's license.

## License

[MIT](LICENSE)
