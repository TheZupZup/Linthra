#!/usr/bin/env bash
# Make an installed Flatpak update itself.
#
# A plain `.flatpak` bundle has nowhere to look for the next version. These two
# commands give it one: the Flatpak repository published with the website, which
# is static files built from the bundle attached to the latest Release.
#
#   flatpak_updates.sh bundle IN.flatpak OUT.flatpak
#       The same commit as IN, signed, and carrying the repository URL and the
#       public key. Installing OUT sets up updates, also over an older bundle.
#
#   flatpak_updates.sh repo IN.flatpak SITE_DIR
#       Write SITE_DIR/flatpak (the signed repository) and
#       SITE_DIR/linthra.flatpakref (the one-click install).
#
# Nothing is rebuilt: both start from the bundle the release path tested.
# FLATPAK_GPG_PRIVATE_KEY holds the signing key, and has to match the public key
# in flatpak/linthra-flatpak.asc. Installed apps only accept updates signed by
# it, so replacing that key cuts every existing install off from updates.
set -euo pipefail

APP_ID="io.github.thezupzup.linthra"
BRANCH="master"
RUNTIME_REPO="https://dl.flathub.org/repo/flathub.flatpakrepo"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Overridden by flatpak_updates_smoke.sh, and the key by the release job, which
# runs this script from a different checkout than the tag it packages.
REPO_URL="${LINTHRA_FLATPAK_REPO_URL:-https://linthra.ca/flatpak/}"
PUBLIC_KEY="${LINTHRA_FLATPAK_PUBLIC_KEY:-$ROOT/flatpak/linthra-flatpak.asc}"

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

fingerprint() {
  gpg --batch --quiet --with-colons --show-keys "$1" |
    awk -F: '/^fpr/ { print $10; exit }'
}

[[ $# -eq 3 ]] || fail "usage: $0 bundle|repo IN.flatpak OUT"
[[ -f "$2" ]] || fail "no such bundle: $2"
[[ -f "$PUBLIC_KEY" ]] || fail "no public key at $PUBLIC_KEY"
[[ -n "${FLATPAK_GPG_PRIVATE_KEY:-}" ]] || fail "FLATPAK_GPG_PRIVATE_KEY is not set"

work="$(mktemp -d)"
trap 'gpgconf --homedir "$work/gpg" --kill all >/dev/null 2>&1 || true; rm -rf "$work"' EXIT
mkdir -m 700 "$work/gpg"

printf '%s\n' "$FLATPAK_GPG_PRIVATE_KEY" |
  gpg --homedir "$work/gpg" --batch --quiet --import
key="$(fingerprint "$PUBLIC_KEY")"
[[ -n "$key" ]] || fail "$PUBLIC_KEY holds no public key"
gpg --homedir "$work/gpg" --batch --list-secret-keys "$key" >/dev/null 2>&1 ||
  fail "FLATPAK_GPG_PRIVATE_KEY is not the private half of $PUBLIC_KEY"
gpg --homedir "$work/gpg" --batch --export "$key" >"$work/public.gpg"
sign=("--gpg-sign=$key" "--gpg-homedir=$work/gpg")

# Import a bundle into a new repository, signed. The commit keeps its id.
import_bundle() {
  ostree init --repo="$2" --mode=archive-z2
  flatpak build-import-bundle --no-update-summary "$2" "$1"
  local ref
  ref="$(ostree --repo="$2" refs --list "app/$APP_ID")"
  [[ "$ref" == "app/$APP_ID/"*"/$BRANCH" && "$ref" != *$'\n'* ]] ||
    fail "$1 does not hold exactly one $APP_ID on $BRANCH: $ref"
  arch="$(cut -d/ -f3 <<<"$ref")"
  # A bundle made by the command above is already signed with this key.
  ostree --repo="$2" show --gpg-homedir="$work/gpg" "$ref" | grep -q "Good signature" ||
    flatpak build-sign --arch="$arch" "${sign[@]}" "$2" "$APP_ID" "$BRANCH"
}

case "$1" in
  bundle)
    import_bundle "$2" "$work/repo"
    flatpak build-bundle \
      --arch="$arch" \
      --repo-url="$REPO_URL" \
      --gpg-keys="$work/public.gpg" \
      --runtime-repo="$RUNTIME_REPO" \
      "$work/repo" "$3" "$APP_ID" "$BRANCH"
    ;;
  repo)
    mkdir -p "$3"
    [[ ! -e "$3/flatpak" ]] || fail "$3/flatpak already exists"
    import_bundle "$2" "$3/flatpak"
    flatpak build-update-repo \
      --title=Linthra --generate-static-deltas "${sign[@]}" "$3/flatpak"
    cat >"$3/linthra.flatpakref" <<EOF
[Flatpak Ref]
Title=Linthra
Name=$APP_ID
Branch=$BRANCH
Url=$REPO_URL
SuggestRemoteName=linthra
Homepage=https://linthra.ca/
RuntimeRepo=$RUNTIME_REPO
IsRuntime=false
GPGKey=$(base64 -w0 "$work/public.gpg")
EOF
    ;;
  *) fail "unknown command: $1" ;;
esac
