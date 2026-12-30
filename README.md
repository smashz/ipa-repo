# ipa-repo

GitHub Releases + AltStore source for **SmasH / SH-Reversed**.

- `apps.json` — the AltStore source (apps: Roblox SH-Reversed ipa, Cartool, lara-f2, Rental).
  Source URL: https://smashz.github.io/ipa-repo/apps.json
- Releases are created by `release-git.sh` (`SH-Reversed/release-git.sh`): `.ipa` -> release `v<NNN>` + `apps.json` update;
  `.deb` -> release `deb-<version>` + `sh-reversed.json` update on smashz.github.io.
  With `-main` the release goes to `smashz/smashz.github.io` instead.
- `release-ipa.sh` — older copy of the release script (now `release-git.sh`).
- `apps.json` is kept in sync by the release script — don't edit it by hand.
