# ipa-repo

GitHub Releases + AltStore source for **SmasH / SH-Reversed**.

- `apps.json` — the AltStore source (apps: Roblox SH-Reversed ipa, Cartool, lara-f2, Rental).
  Source URL: https://smashz.github.io/ipa-repo/apps.json
- Releases are created by `release-ipa` (`~/.local/bin/release-ipa`, same file as
  `release-git.sh` in SH-Reversed): `.ipa` -> release `v<NNN>` + `apps.json` update;
  `.deb` -> release `deb-<version>` + `sh-reversed.json` update on smashz.github.io.
  With `-main` the release goes to `smashz/smashz.github.io` instead.
- `release-ipa.sh` — copy of the release script.
- `apps.json` is kept in sync by the release script — don't edit it by hand.
