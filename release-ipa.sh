#!/usr/bin/env bash
# release-ipa.sh - upload an IPA to the GitHub Releases of smashz/ipa-repo.
#
# Run:  /home/smash/iOS/ipa-repo/release-ipa.sh
# It asks where the IPA is (WSL path, Windows path, or drag the file in), then:
#   [n] new release  - you type the release name/title, version tag, file name
#   [u] update       - you pick an existing release and which of its files to replace
# Size and md5 are shown, and nothing is uploaded until you confirm.
# The Releases page is the version store. After the upload it also updates apps.json
# (AltStore source) in the git repo, commits and pushes it.
#   https://github.com/smashz/ipa-repo/releases
#
# Run it from the folder that holds the IPA: a single .ipa there is used directly,
# several are listed to pick from, and if the folder has none it asks for the path.
# Built-in command `release-ipa` works from any folder (installed in ~/.local/bin).

set -euo pipefail
REPO="smashz/ipa-repo"
APPS_REPO="${SH_IPA_REPO:-/home/smash/iOS/ipa-repo}"   # git repo whose apps.json (AltStore source) is updated

die() { printf '\nERROR: %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'EOF'
Usage: release-ipa.sh [IPA] [options]

  IPA                 path to the .ipa (WSL or Windows path). Omitted: the .ipa in
                      the current folder is used (one = directly, several = pick).
  -t, --tag TAG       new: the version tag to create (default v<NNN> from the file name)
                      update: the existing release to update
      --title TITLE   release title (default: file name without .ipa)
      --asset NAME    file name inside the release (default: the .ipa's own name;
                      update: default = the existing file in that release)
  -m, --notes TEXT    release notes (default: md5, size, date, for a new release)
  -y, --yes           don't ask (new release unless the tag already exists)
  -h, --help          this text

You are asked whether this is a new release (name/title, tag, file name) or an
update of an existing release (which release, which file to replace).
EOF
}

IPA=""; TAG=""; TITLE=""; ASSET=""; NOTES=""; YES=0; MODE=""
TITLE_CLI=0; ASSET_CLI=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    -t|--tag)    [[ $# -ge 2 ]] || die "--tag needs a value";    TAG="$2"; shift 2 ;;
    --title)     [[ $# -ge 2 ]] || die "--title needs a value";  TITLE="$2"; TITLE_CLI=1; shift 2 ;;
    --asset)     [[ $# -ge 2 ]] || die "--asset needs a value";  ASSET="$2"; ASSET_CLI=1; shift 2 ;;
    -m|--notes)  [[ $# -ge 2 ]] || die "--notes needs a value";  NOTES="$2"; shift 2 ;;
    -y|--yes)    YES=1; shift ;;
    -*)          die "unknown option: $1  (try --help)" ;;
    *)           [[ -z "$IPA" ]] || die "only one IPA path can be given"; IPA="$1"; shift ;;
  esac
done

command -v gh >/dev/null 2>&1 || die "GitHub CLI (gh) not found in this WSL"
gh auth status >/dev/null 2>&1 || die "gh is not logged in - run: gh auth login"

trim() { local s="$1"; s="${s#"${s%%[![:space:]]*}"}"; s="${s%"${s##*[![:space:]]}"}"; printf '%s' "$s"; }

# ---- 1. where is the IPA? ------------------------------------------------
# Run from the IPA's folder: one .ipa here -> use it; several -> pick; none -> ask for a path.
if [[ -z "$IPA" ]]; then
  mapfile -t here < <(find . -maxdepth 1 -type f -iname '*.ipa' -printf '%f\n' 2>/dev/null | sort)
  if [[ ${#here[@]} -eq 0 ]]; then
    printf '\nNo .ipa in this folder (%s).\n' "$PWD"
    read -r -e -p "Where is the IPA? (drag the file in, or type its path): " IPA || die "no IPA given"
  elif [[ ${#here[@]} -eq 1 ]]; then
    IPA="./${here[0]}"
    printf '\nUsing %s from this folder.\n' "${here[0]}"
  else
    printf '\nIPAs in this folder (%s):\n' "$PWD"
    n=0
    for f in "${here[@]}"; do n=$((n+1)); printf '  %2d) %s\n' "$n" "$f"; done
    printf '\n'
    read -r -e -p "Pick a number, or drag/type another path [1]: " pick || pick=""
    pick="$(trim "$pick")"
    if [[ -z "$pick" ]]; then
      IPA="./${here[0]}"
    elif [[ "$pick" =~ ^[0-9]+$ ]]; then
      pick=$((10#$pick))
      (( pick >= 1 && pick <= ${#here[@]} )) || die "no IPA number $pick"
      IPA="./${here[$((pick-1))]}"
    else
      IPA="$pick"
    fi
  fi
fi

# trim spaces and surrounding quotes (a dragged file often arrives quoted)
IPA="${IPA#"${IPA%%[![:space:]]*}"}"
IPA="${IPA%"${IPA##*[![:space:]]}"}"
[[ ${#IPA} -ge 2 && "${IPA:0:1}" == '"'  && "${IPA: -1}" == '"'  ]] && IPA="${IPA:1:${#IPA}-2}"
[[ ${#IPA} -ge 2 && "${IPA:0:1}" == "'"  && "${IPA: -1}" == "'"  ]] && IPA="${IPA:1:${#IPA}-2}"
[[ -n "$IPA" ]] || die "no IPA path given"
[[ "$IPA" == file://* ]] && IPA="${IPA#file://}"

# Windows path (C:\... or C:/... or \\server\...) -> WSL path
if [[ "$IPA" =~ ^[A-Za-z]:[\\/] ]] || [[ "$IPA" == \\\\* ]]; then
  CONV="$(wslpath -u "$IPA" 2>/dev/null)" || die "could not convert Windows path: $IPA"
  IPA="$CONV"
fi

# a dropped folder holding exactly one .ipa is accepted
if [[ -d "$IPA" ]]; then
  mapfile -t found < <(find "$IPA" -maxdepth 1 -type f -iname '*.ipa' | sort)
  [[ ${#found[@]} -eq 1 ]] || die "that is a folder with ${#found[@]} .ipa files - give the .ipa file itself"
  IPA="${found[0]}"
fi
[[ -f "$IPA" ]] || die "IPA not found: $IPA"
[[ -r "$IPA" ]] || die "IPA not readable: $IPA"
IPA="$(readlink -f -- "$IPA")"
BASE="$(basename -- "$IPA")"
[[ "${BASE,,}" == *.ipa ]] || die "not a .ipa file: $BASE"

BYTES="$(stat -c %s -- "$IPA")"
HUMAN="$(numfmt --to=iec "$BYTES" 2>/dev/null || printf '%s B' "$BYTES")"
MD5="$(md5sum -- "$IPA" | awk '{print $1}')"

# default tag from the file name: ...VISION154... -> v154
derive_tag() {
  local stem="${BASE%.*}"
  if [[ "$stem" =~ VISION([0-9]+) ]]; then printf 'v%s' "${BASH_REMATCH[1]}"; return; fi
  stem="${stem#INSTALL-THIS-}"
  stem="$(printf '%s' "$stem" | tr -c 'A-Za-z0-9._-' '-' | sed 's/--*/-/g; s/^-//; s/-$//' | tr 'A-Z' 'a-z')"
  printf '%s' "${stem:-release}"
}
DEF_TAG="$(derive_tag)"
DEF_TITLE="${BASE%.ipa}"

rel_exists() { gh release view "$1" --repo "$REPO" >/dev/null 2>&1; }

# ---- 2. new IPA or update of an existing one? ----------------------------
if [[ -n "$TAG" ]]; then
  if rel_exists "$TAG"; then MODE=update; else MODE=new; fi
elif [[ $YES -eq 1 ]]; then
  MODE=new
else
  printf '\nIs this a new IPA, or an update of one already on %s?\n' "$REPO"
  printf '  [n] new release     - pick its name/title and version tag\n'
  printf '  [u] update a release - pick the release and which of its files to replace\n'
  read -r -p "Choose [n/u]: " ans || ans=""
  case "${ans,,}" in
    n|new) MODE=new ;;
    u|upd|update) MODE=update ;;
    q|quit|"") printf 'Cancelled - nothing uploaded.\n'; exit 0 ;;
    *) die "answer n or u" ;;
  esac
fi

# ---- 3. NEW: name/title, tag, file name ----------------------------------
if [[ "$MODE" == new ]]; then
  TITLE_IN=""
  if [[ $TITLE_CLI -eq 0 && $YES -ne 1 ]]; then
    read -r -p "Release name/title [${DEF_TITLE}]: " TITLE_IN || true
  fi
  TITLE="${TITLE:-${TITLE_IN:-$DEF_TITLE}}"

  while :; do
    if [[ -z "$TAG" && $YES -ne 1 ]]; then
      read -r -p "Version tag [${DEF_TAG}]: " TAG || true
    fi
    TAG="${TAG:-$DEF_TAG}"
    [[ -n "$TAG" ]] || die "tag cannot be empty"
    TAG="${TAG// /-}"
    rel_exists "$TAG" || break
    printf 'Release "%s" already exists on %s.\n' "$TAG" "$REPO"
    if [[ $YES -eq 1 ]]; then
      MODE=update
      [[ $TITLE_CLI -eq 1 ]] || TITLE=""
      break
    fi
    read -r -p "  [u]pdate that release instead   [c]hange the tag   [q]uit: " ans || exit 1
    case "${ans,,}" in
      u|update) MODE=update; [[ $TITLE_CLI -eq 1 ]] || TITLE=""; break ;;
      c|change) TAG=""; continue ;;
      q|quit) printf 'Cancelled - nothing uploaded.\n'; exit 0 ;;
      *) printf '  answer u, c or q.\n' ;;
    esac
  done
fi

# ---- 4. UPDATE: pick the release and the file to replace -----------------
CUR_TITLE=""
if [[ "$MODE" == update ]]; then
  if [[ -z "$TAG" ]]; then
    mapfile -t rows < <(gh release list --repo "$REPO" --limit 50 \
        --json tagName,name,isLatest,publishedAt \
        --jq '.[] | [.tagName, .name, (if .isLatest then "latest" else "" end), (.publishedAt[0:10] // "")] | @tsv')
    [[ ${#rows[@]} -gt 0 ]] || die "there are no releases on $REPO yet - run again and choose new"
    printf '\nReleases on %s:\n' "$REPO"
    n=0
    for r in "${rows[@]}"; do
      n=$((n+1))
      IFS=$'\t' read -r t nm lst dt <<< "$r"
      printf '  %2d) %-16s %s  %s  %s\n' "$n" "$t" "$nm" "$lst" "$dt"
    done
    printf '\n'
    read -r -p "Which release do you want to update? (number or tag): " pick || exit 1
    pick="$(trim "$pick")"
    if [[ "$pick" =~ ^[0-9]+$ ]]; then
      pick=$((10#$pick))
      (( pick >= 1 && pick <= ${#rows[@]} )) || die "no release number $pick"
      IFS=$'\t' read -r TAG _ <<< "${rows[$((pick-1))]}"
    else
      [[ -n "$pick" ]] || die "nothing chosen"
      TAG="${pick// /-}"
      rel_exists "$TAG" || die "release '$TAG' not found on $REPO"
    fi
  fi

  CUR_TITLE="$(gh release view "$TAG" --repo "$REPO" --json name --jq '.name' 2>/dev/null || true)"
  [[ -n "$TITLE" ]] || TITLE="$CUR_TITLE"
  [[ -n "$TITLE" ]] || TITLE="$TAG"
  if [[ $TITLE_CLI -eq 0 && $YES -ne 1 ]]; then
    read -r -p "Release name/title [${TITLE}]: " t_in || true
    [[ -n "${t_in:-}" ]] && TITLE="$t_in"
  fi

  mapfile -t assets < <(gh release view "$TAG" --repo "$REPO" --json assets --jq '.assets[].name')
  if [[ -z "$ASSET" && ${#assets[@]} -gt 0 ]]; then
    if [[ ${#assets[@]} -eq 1 ]]; then
      ASSET="${assets[0]}"
      printf 'Release %s contains one file: %s - it will be replaced.\n' "$TAG" "$ASSET"
    elif [[ $YES -eq 1 ]]; then
      die "release '$TAG' has several files - pass --asset NAME"
    else
      printf '\nFiles in release %s:\n' "$TAG"
      n=0
      for a in "${assets[@]}"; do n=$((n+1)); printf '  %2d) %s\n' "$n" "$a"; done
      printf '\n'
      while :; do
        read -r -p "Which file do you want to replace? (number or name): " pick || exit 1
        pick="$(trim "$pick")"
        if [[ "$pick" =~ ^[0-9]+$ ]]; then
          pick=$((10#$pick))
          if (( pick >= 1 && pick <= ${#assets[@]} )); then
            ASSET="${assets[$((pick-1))]}"
            break
          fi
          printf '  no file number %s - enter 1-%s or type its name.\n' "$pick" "${#assets[@]}"
          continue
        fi
        hit=0
        for a in "${assets[@]}"; do [[ "$a" == "$pick" ]] && hit=1; done
        if [[ $hit -eq 1 ]]; then ASSET="$pick"; break; fi
        printf '  "%s" is not a file in release %s - enter one from the list above.\n' "$pick" "$TAG"
      done
    fi
  elif [[ -z "$ASSET" ]]; then
    printf 'Release %s has no files yet - a new one will be added.\n' "$TAG"
  fi
fi

# ---- 5. file name inside the release (new release) -----------------------
if [[ "$MODE" == new ]]; then
  if [[ $ASSET_CLI -eq 0 && $YES -ne 1 ]]; then
    read -r -p "File name inside the release [${BASE}]: " a_in || true
    [[ -n "${a_in:-}" ]] && ASSET="$a_in"
  fi
fi
ASSET="${ASSET:-$BASE}"
ASSET="${ASSET//\//-}"; ASSET="${ASSET//#/-}"

[[ -n "$NOTES" ]] || NOTES="md5: $MD5
size: $BYTES bytes
uploaded: $(date -u +%Y-%m-%dT%H:%M:%SZ)"

# ---- 6. confirm ----------------------------------------------------------
printf '\n'
printf '  repo  : %s\n' "$REPO"
printf '  ipa   : %s\n' "$IPA"
printf '  size  : %s (%s bytes)\n' "$HUMAN" "$BYTES"
printf '  md5   : %s\n' "$MD5"
if [[ "$MODE" == update ]]; then
  printf '  action: UPDATE existing release "%s" - replaces its file "%s"\n' "$TAG" "$ASSET"
else
  printf '  action: NEW release\n'
fi
printf '  title : %s\n' "$TITLE"
printf '  tag   : %s\n' "$TAG"
printf '  file  : %s\n' "$ASSET"
printf '  source: %s/apps.json (updated, committed, pushed)\n' "$APPS_REPO"
printf '\n'

if [[ $YES -ne 1 ]]; then
  read -r -p "Upload to GitHub releases? [y/N] " ok || ok=""
  case "${ok,,}" in
    y|yes) ;;
    *) printf 'Cancelled - nothing uploaded.\n'; exit 0 ;;
  esac
fi

# >>> apps.json update (AltStore source) >>>
update_apps_json() {
  local json="$APPS_REPO/apps.json"
  if [[ ! -f "$json" ]]; then printf '\napps.json: %s not found - source not updated\n' "$json"; return 0; fi
  python3 - "$json" "$IPA" "$TAG" "$ASSET" "$TITLE" <<'PY' || return 1
import sys, os, json, zipfile, plistlib, datetime
json_path, ipa, tag, asset, title = sys.argv[1:6]
z = zipfile.ZipFile(ipa)
cand = [n for n in z.namelist() if n.endswith('.app/Info.plist') and n.count('/') == 2]
if not cand:
    sys.exit('apps.json: no Info.plist found in the IPA')
p = plistlib.loads(z.read(cand[0]))
bid = p.get('CFBundleIdentifier') or ''
name = p.get('CFBundleDisplayName') or p.get('CFBundleName') or os.path.splitext(os.path.basename(ipa))[0]
ver = p.get('CFBundleShortVersionString') or p.get('CFBundleVersion') or '0'
now = datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
url = 'https://github.com/smashz/ipa-repo/releases/download/%s/%s' % (tag, asset.replace(' ', '%20'))
with open(json_path, encoding='utf-8') as f:
    src = json.load(f)
apps = src.setdefault('apps', [])
cur = next((a for a in apps if a.get('bundleIdentifier') == bid), None)
e = dict(cur) if cur else {}
e.setdefault('name', name)
e['bundleIdentifier'] = bid
e.setdefault('developerName', name)
e.setdefault('subtitle', '')
e.setdefault('localizedDescription', name)
e['version'] = ver
e['versionDate'] = now
e['downloadURL'] = url
e['size'] = os.path.getsize(ipa)
e['versionDescription'] = title or tag
if cur is None:
    apps.append(e)
    act = 'added'
else:
    cur.clear(); cur.update(e)
    act = 'updated'
with open(json_path, 'w', encoding='utf-8') as f:
    json.dump(src, f, indent=2, ensure_ascii=False); f.write('\n')
print('apps.json: %s %s (%s) version %s' % (act, e['name'], bid, ver))
PY
  if git -C "$APPS_REPO" diff --quiet -- apps.json; then printf 'apps.json: no change\n'; return 0; fi
  git -C "$APPS_REPO" add apps.json || return 1
  local who gname gemail
  who="$(gh api user --jq '[.id, .login] | @tsv' 2>/dev/null || true)"
  if [[ "$who" == *$'\t'* ]]; then
    gemail="${who%%$'\t'*}+${who##*$'\t'}@users.noreply.github.com"
  else
    gemail="$(git -C "$APPS_REPO" config user.email 2>/dev/null || true)"
  fi
  gname="$(git -C "$APPS_REPO" config user.name 2>/dev/null || true)"
  [[ -n "$gname" ]] || gname=smashz
  git -C "$APPS_REPO" -c user.name="$gname" -c user.email="$gemail" commit -q -m "Update AltStore source: ${TITLE} ${TAG}" -- apps.json || return 1
  local perr
  if ! perr="$(git -C "$APPS_REPO" push origin HEAD:main 2>&1)"; then
    printf 'apps.json: committed locally, but push failed:\n%s\n' "$perr"
    return 1
  fi
  printf 'apps.json: committed and pushed (%s)\n' "$(git -C "$APPS_REPO" log -1 --format='%h %s')"
  return 0
}
# <<< apps.json update (AltStore source) <<<

# ---- 7. upload -----------------------------------------------------------
SPEC="$IPA"
[[ "$ASSET" == "$BASE" ]] || SPEC="$IPA#$ASSET"

if [[ "$MODE" == update ]]; then
  gh release upload "$TAG" "$SPEC" --repo "$REPO" --clobber
  if [[ "$TITLE" != "$CUR_TITLE" ]]; then
    gh release edit "$TAG" --repo "$REPO" --title "$TITLE"
  fi
else
  gh release create "$TAG" "$SPEC" --repo "$REPO" --title "$TITLE" --notes "$NOTES"
fi

# ---- 8. AltStore source: apps.json in the git repo -----------------------
if ! update_apps_json; then printf 'apps.json was NOT updated - the release itself is fine.
'; fi

URL="https://github.com/$REPO/releases/tag/$TAG"
DIRECT="https://github.com/$REPO/releases/download/$TAG/${ASSET// /%20}"
printf '\nUploaded: %s\n  release: %s\n  direct : %s\n  md5    : %s\n' "$ASSET" "$URL" "$DIRECT" "$MD5"
