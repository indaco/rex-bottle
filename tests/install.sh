#!/bin/sh
# sh tests/install.sh : runs install.sh in a temporary home, with a stand-in rex.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT

mkdir -p "$tmp/bin" "$tmp/src/rex-bottle-main"
cp "$root"/*.lua "$tmp/src/rex-bottle-main/"
pack() { tar -czf "$tmp/plugin.tar.gz" -C "$tmp/src" rex-bottle-main; }
pack

cat >"$tmp/bin/rex" <<'STUB'
#!/bin/sh
[ -z "${STUB_FAIL:-}" ]
STUB
chmod +x "$tmp/bin/rex"

export HOME="$tmp" XDG_CONFIG_HOME="$tmp/config" XDG_DATA_HOME="$tmp/data"
export PATH="$tmp/bin:$PATH" REX_BOTTLE_URL="file://$tmp/plugin.tar.gz"
init=$XDG_CONFIG_HOME/rex/init.lua
check() { "$@" || {
  echo "failed: $*" >&2; exit 1
}; }
lines() { grep -c 'plugins.rex-bottle' "$init"; }

check sh "$root/install.sh" >/dev/null
check test -f "$XDG_CONFIG_HOME/rex/plugins/rex-bottle/init.lua"
check test "$(lines)" = 1

# An update replaces the folder.
dest=$XDG_CONFIG_HOME/rex/plugins/rex-bottle
touch "$tmp/src/rex-bottle-main/added.lua"
pack
check sh "$root/install.sh" >/dev/null
check test "$(lines)" = 1
check test -f "$dest/added.lua"

# A rejected update keeps the old copy.
rm "$tmp/src/rex-bottle-main/added.lua"
pack
if STUB_FAIL=1 sh "$root/install.sh" 2>/dev/null; then
  echo "failed: accepted a bad update" >&2; exit 1
fi
check test -f "$dest/added.lua"
check test "$(ls -A "$XDG_CONFIG_HOME/rex/plugins")" = rex-bottle

# A rejected config is restored.
echo '-- mine' >"$init"
if STUB_FAIL=1 sh "$root/install.sh" 2>/dev/null; then
  echo "failed: accepted a bad config" >&2; exit 1
fi
check test "$(cat "$init")" = '-- mine'

# A copy loaded another way is not doubled.
echo 'dofile("/x/rex-bottle/init.lua")' >"$init"
if sh "$root/install.sh" 2>/dev/null; then
  echo "failed: added a second copy" >&2; exit 1
fi

# Without an override, the newest version tag is installed.
# The stand-in curl serves a tag list and notes which archive was asked for.
cat >"$tmp/bin/curl" <<'STUB'
#!/bin/sh
case $2 in
  *info/refs*) cat "$HOME/refs" ;;
  *)
    echo "$2" >"$HOME/asked"
    cp "$HOME/plugin.tar.gz" "$4"
    ;;
esac
STUB
chmod +x "$tmp/bin/curl"
rm "$init"
ref() { printf '003f0123456789012345678901234567890123456789 refs/%s\n' "$1"; }
{
  ref heads/main
  ref tags/v0.9.0
  ref tags/v0.10.0
  ref 'tags/v0.10.0^{}'
  ref tags/v0.11.0-rc1
  ref tags/nightly
} >"$tmp/refs"
unset REX_BOTTLE_URL
out=$(sh "$root/install.sh")
check test "$(cat "$tmp/asked")" = https://github.com/indaco/rex-bottle/archive/refs/tags/v0.10.0.tar.gz
check test "${out%% is installed*}" = 'rex-bottle v0.10.0'

ref heads/main >"$tmp/refs"
if sh "$root/install.sh" 2>/dev/null; then
  echo "failed: installed without a release" >&2
  exit 1
fi

echo "install tests passed"
