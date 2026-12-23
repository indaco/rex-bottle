#!/bin/sh
# Installs or updates rex-bottle. Everything is in main(), so a partial
# download runs nothing.
set -eu

main() {
  repo=https://github.com/indaco/rex-bottle
  url=${REX_BOTTLE_URL:-}
  version=
  rexdir=${XDG_CONFIG_HOME:-$HOME/.config}/rex
  data=${XDG_DATA_HOME:-$HOME/.local/share}/rex-bottle
  dest=$rexdir/plugins/rex-bottle
  init=$rexdir/init.lua
  backup=$init.rex-bottle.bak

  for tool in curl tar rex; do
    command -v "$tool" >/dev/null 2>&1 || fail "$tool is not on your PATH."
  done

  # Install the newest release, not the work in progress on main.
  if [ -z "$url" ]; then
    version=$(latest_version "$repo")
    [ -n "$version" ] || fail "Cannot find a release. Check your connection and $repo/tags"
    url=$repo/archive/refs/tags/$version.tar.gz
  fi

  # A second copy would add every command twice.
  if [ -f "$init" ] && grep -v '^[[:space:]]*--' "$init" | grep -q 'rex-bottle/init\.lua'; then
    fail "$init already loads a copy of rex-bottle. Remove that line first."
  fi

  if [ -e "$dest/.git" ]; then
    fail "$dest is a git clone. Update it with git."
  elif [ -e "$dest" ] && [ ! -f "$dest/bottle.lua" ]; then
    fail "$dest exists and is not rex-bottle."
  fi

  # Download next to the old copy, which stays until Rex accepts the new one.
  mkdir -p "$rexdir/plugins"
  work=$(mktemp -d "$rexdir/plugins/.rex-bottle.XXXXXX")
  trap 'rm -rf "${work:?}"' EXIT
  mkdir "$work/new"
  curl -fsSL "$url" -o "$work/plugin.tar.gz" || fail "The download failed: $url"
  tar -xzf "$work/plugin.tar.gz" -C "$work/new" --strip-components=1
  [ -f "$work/new/bottle.lua" ] || fail "The download is not rex-bottle."
  [ ! -e "$dest" ] || mv "$dest" "$work/old"
  mv "$work/new" "$dest"

  had_init=false
  if [ -f "$init" ]; then had_init=true; fi
  added=false
  if ! $had_init || ! grep -v '^[[:space:]]*--' "$init" | grep -q 'plugins\.rex-bottle'; then
    if $had_init; then cp "$init" "$backup"; fi
    printf '\nrequire("plugins.rex-bottle").setup()\n' >>"$init"
    added=true
  fi

  if ! rex config check >/dev/null 2>&1; then
    if $added; then
      if $had_init; then cp "$backup" "$init"; else rm -f "$init"; fi
    fi
    mv "$dest" "$work/bad"
    [ ! -e "$work/old" ] || mv "$work/old" "$dest"
    fail "Rex rejects the configuration, so nothing changed. Run: rex config check"
  fi

  # A running recorder has the old code. Ask it to stop, so the reload starts
  # the new one.
  if [ -d "$data" ]; then
    echo stop >"$data/owner"
    rm -f "$data/heartbeat"
  fi

  if [ -z "${REX_BOTTLE_NO_RELOAD:-}" ]; then
    rex config reload >/dev/null || fail "Installed, but the reload failed. Run: rex config reload"
  fi
  echo "rex-bottle ${version:+$version }is installed. Open the command palette and type: Bottle"
}

# The highest vX.Y.Z tag, from the list that git itself reads. No git needed,
# and no API rate limit.
latest_version() {
  curl -fsSL "$1.git/info/refs?service=git-upload-pack" |
    LC_ALL=C tr -d '\000' |
    LC_ALL=C sed -n 's|.* refs/tags/v\([0-9]*\.[0-9]*\.[0-9]*\)$|\1|p' |
    sort -t. -k1,1n -k2,2n -k3,3n |
    tail -n 1 |
    sed 's/^./v&/'
}

fail() {
  echo "rex-bottle: $1" >&2
  exit 1
}

main "$@"
