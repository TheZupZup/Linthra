#!/usr/bin/env bash
# Watch where the Linux app connects, from outside the app (#504).
#
#   bash scripts/linux_network_smoke.sh clean  <bundle/linthra>
#   bash scripts/linux_network_smoke.sh server <bundle/linthra>
#
# clean:  the build people install, started with an empty profile and left on
#         its first screen. It must open no network connection and look up no
#         name.
# server: a build of tool/linux_network_smoke.dart, which signs in to a server
#         on this machine, syncs it and plays a song from it. It must connect
#         to that server and to nothing else.
#
# strace sees every connection the process asks the kernel for, whichever
# language asked. What it can't tell is what a longer run, or a screen these
# two don't open, would do.
#
# Needs strace, xvfb-run and xwininfo. Never touches your own Linthra profile.
set -euo pipefail

mode="${1:-}"
app="${2:-}"
fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}
[[ "$mode" == clean || "$mode" == server ]] && [[ -x "$app" ]] ||
  fail 'usage: linux_network_smoke.sh clean|server <path to the linthra binary>'
for tool in strace xvfb-run xwininfo dbus-run-session; do
  command -v "$tool" >/dev/null || fail "$tool is not installed"
done

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -m 700 "$work/runtime"
# Everything the app keeps, and an address for a session bus of its own.
export HOME="$work" XDG_RUNTIME_DIR="$work/runtime"
export XDG_DATA_HOME="$work/data" XDG_CONFIG_HOME="$work/config" XDG_CACHE_HOME="$work/cache"
export trace="$work/trace" app mode
unset http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY

# shellcheck disable=SC2016
xvfb-run --auto-servernum --server-args='-screen 0 1280x800x24' \
  dbus-run-session -- bash -c '
    set -euo pipefail
    # Where a keyring is installed, a locked one holds the app back behind its
    # password dialog. This one is empty and goes away with the profile.
    if command -v gnome-keyring-daemon >/dev/null; then
      printf throwaway | gnome-keyring-daemon --unlock --components=secrets >/dev/null 2>&1
    fi
    watch=(strace -f -qq -s 256 -o "$trace" -e trace=connect,sendto,sendmsg,sendmmsg)
    if [[ "$mode" == server ]]; then
      exec timeout --kill-after=10 180 "${watch[@]}" "$app"
    fi
    "${watch[@]}" "$app" &
    watcher=$!
    for _ in $(seq 60); do
      xwininfo -root -tree 2>/dev/null | grep -q "\"Linthra\"" && shown=1 && break
      kill -0 "$watcher" 2>/dev/null || break
      sleep 1
    done
    [[ -n "${shown:-}" ]] || { echo "FAIL: the window never came up" >&2; exit 1; }
    sleep 40
    kill -0 "$watcher" 2>/dev/null || { echo "FAIL: the app closed by itself" >&2; exit 1; }
    pkill -TERM -P "$watcher" || true
    wait "$watcher" || true
  ' | tee "$work/output"

[[ -s "$trace" ]] || fail 'strace recorded nothing, so this run shows nothing'
# Internet addresses, and the socket systemd-resolved looks names up through.
grep -E 'sa_family=AF_INET6?|io\.systemd\.Resolve' "$trace" >"$work/network" || true

if [[ "$mode" == clean ]]; then
  if [[ -s "$work/network" ]]; then
    cat "$work/network" >&2
    fail 'the app used the network with no server configured'
  fi
  echo 'PASS: started with an empty profile, the app used no network.'
  exit 0
fi

port="$(sed -n 's/^SERVER: //p' "$work/output")"
[[ -n "$port" ]] || fail 'the app never got through signing in, syncing and playing'
configured="sin_port=htons($port), sin_addr=inet_addr(\"127.0.0.1\")"
grep -qF "$configured" "$work/network" ||
  fail 'strace missed the connection to the configured server, so this run shows nothing'
if grep -vF "$configured" "$work/network" >&2; then
  fail 'the app connected to something other than the configured server'
fi
echo 'PASS: the app connected to the configured server and to nothing else.'
