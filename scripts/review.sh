#!/usr/bin/env bash
# usage: review.sh [<owner>/<repo>...], shows what changed in the latest release of each mod (all those of registry.txt
# when none is named) since the one reviewed, and once told it's fine names it in registry.txt, for registry.sh to publish
set -euo pipefail
export LC_ALL=C
MOD=$(dirname "$(dirname "$(realpath "$0")")")
REGISTRY=$MOD/registry.txt
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# the asset the game installs of a release, and its files in a folder of the same name: get <repo> <tag> <name>
get() {
  local file
  file=$(gh release view "$2" -R "$1" --json assets \
    -q '[.assets[].name | select(. == "mod.zip" or . == "mod.lua")] | sort | last // ""')
  [ -n "$file" ] || { echo "$1 $2 has no mod.zip or mod.lua" >&2; return 1; }
  gh release download "$2" -R "$1" -p "$file" -O "$WORK/$3.asset"
  if [ "$file" = mod.zip ]; then python3 -m zipfile -e "$WORK/$3.asset" "$WORK/$3"; else cp "$WORK/$3.asset" "$WORK/$3/init.lua"; fi
  # a zip made of one folder holding everything loses that folder, as in the game
  [ -f "$WORK/$3/init.lua" ] || { mv "$WORK/$3" "$WORK/$3.top"; mv "$WORK/$3.top"/* "$WORK/$3"; }
}

# the hash of the files of a folder, which the game (digest() in phigrospp/lua/mods.lua) and the site find again
digest() { (cd "$1"; find . -type f -printf '%P\0' | sort -z | xargs -0 sha512sum -- | sha512sum | cut -d' ' -f1); }

[ $# -gt 0 ] || mapfile -t repos < <(grep -oE '^[a-z0-9-]+/[a-z0-9._-]+' "$REGISTRY")
for repo in "${@:-${repos[@]}}"; do
  name=${repo//./\\.}
  line=$(grep -E "^$name( |$)" "$REGISTRY") || { echo "$repo isn't in registry.txt" >&2; exit 1; }
  read -r _ reviewed known <<< "$line"
  tag=$(gh release view -R "$repo" --json tagName -q .tagName)
  [[ $tag =~ ^[A-Za-z0-9._+-]+$ ]] || { echo "$repo: unusable tag $tag" >&2; exit 1; }
  rm -rf "${WORK:?}"/*
  mkdir "$WORK/old" "$WORK/new"
  get "$repo" "$tag" new
  hash=$(digest "$WORK/new")
  if [ "$hash" = "$known" ]; then
    echo "$repo $tag is reviewed"
    continue
  fi
  # a release's files can be replaced on github, and diff doesn't show what is in a file that was a folder
  [ -z "$reviewed" ] || { get "$repo" "$reviewed" old && [ "$(digest "$WORK/old")" = "$known" ] &&
    ! grep -q ' while ' < <(diff -rq "$WORK/old" "$WORK/new"); } || {
    echo "$repo $tag can't be compared with $reviewed as reviewed, so all of it shows"
    rm -rf "$WORK/old" && mkdir "$WORK/old"
  }
  # a phone takes names that differ by case or by invisible characters for the same file
  names=$(cd "$WORK/new" && find . -mindepth 1 -printf '%P\n')
  if grep -P '[^ -~]|\.(?!lua$)(?i:lua)$' <<< "$names" || sort -f <<< "$names" | uniq -di | grep .; then
    echo "$repo $tag has names a phone reads differently" >&2
    continue
  fi
  # diff only names a file it takes for a binary
  grep -rlaP --include='*.lua' '\x00' "$WORK/new" && { echo "$repo $tag hides code from diff" >&2; continue; }
  # cat -v shows what could hide code: backspaces, escape codes, text written backwards. the sizes tell the empty files
  (cd "$WORK" && { echo "$repo ${reviewed:-new} -> $tag"; diff -ruN old new || true; find new -type f -printf '%s %P\n'; }) | cat -v | less
  read -rp "$repo $tag is fine? [y/N] " answer
  [ "$answer" = y ] || continue
  sed -i -E "s|^$name( .*)?$|$repo $tag $hash|" "$REGISTRY"
done
