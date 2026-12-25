#!/usr/bin/env bash
# Prove that an installed Linthra Flatpak updates itself (flatpak_updates.sh).
#
# Runs the real flatpak client through two releases of a tiny stand-in package,
# since what is under test is the update path and not the app: no runtime, no
# build and no network, in a throwaway installation and with throwaway keys.
set -euo pipefail

APP_ID="io.github.thezupzup.linthra"
UPDATES="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/flatpak_updates.sh"
work="$(mktemp -d)"
trap 'gpgconf --homedir "$work/gpg" --kill all >/dev/null 2>&1 || true; rm -rf "$work"' EXIT
cd "$work"

export LINTHRA_FLATPAK_REPO_URL="file://$work/site/flatpak"
export LINTHRA_FLATPAK_PUBLIC_KEY="$work/public.asc"
mkdir -m 700 gpg

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

# Generate a key and make it the one flatpak_updates.sh signs with.
use_new_key() {
  gpg --homedir gpg --batch --quiet --passphrase '' \
    --quick-gen-key "$1" rsa3072 sign never
  gpg --homedir gpg --batch --armor --export "$1" >"$LINTHRA_FLATPAK_PUBLIC_KEY"
  FLATPAK_GPG_PRIVATE_KEY="$(gpg --homedir gpg --batch --armor --export-secret-keys "$1")"
  export FLATPAK_GPG_PRIVATE_KEY
}

# A plain bundle, like the ones published before updates existed.
make_bundle() {
  local arch
  arch="$(flatpak --default-arch)"
  rm -rf tree repo
  mkdir -p tree/files tree/export
  printf '%s\n' "$1" >tree/files/version
  cat >tree/metadata <<EOF
[Application]
name=$APP_ID
runtime=org.gnome.Platform/$arch/51
command=linthra
EOF
  flatpak build-export repo tree master >/dev/null
  flatpak build-bundle repo "plain-$1.flatpak" "$APP_ID" master
  # Flatpak refuses a commit that is not newer, at one-second resolution.
  sleep 1
}

publish() {
  rm -rf site
  "$UPDATES" repo "$1" site
}

installation() {
  export XDG_DATA_HOME="$work/installations/$1"
  mkdir -p "$XDG_DATA_HOME"
}

install_app() {
  flatpak --user install -y --no-deps "$@" >/dev/null
}

update_app() {
  flatpak --user update -y --no-deps >/dev/null
}

expect_version() {
  local actual
  actual="$(cat "$XDG_DATA_HOME/flatpak/app/$APP_ID/current/active/files/version")"
  [[ "$actual" == "$1" ]] || fail "$2: version $actual is installed, expected $1"
  printf 'PASS: %s\n' "$2"
}

use_new_key "Linthra smoke"
for version in 1 2 3; do
  make_bundle "$version"
  "$UPDATES" bundle "plain-$version.flatpak" "signed-$version.flatpak"
done

# Nothing is published yet, which is also what an offline install looks like.
installation bundle
install_app --bundle signed-2.flatpak
expect_version 2 "a signed bundle installs without its repository"

installation older
install_app --bundle plain-1.flatpak
install_app --bundle signed-2.flatpak
expect_version 2 "a signed bundle installs over an older plain one"

publish signed-2.flatpak
installation ref
install_app --from site/linthra.flatpakref
expect_version 2 "the flatpakref installs the published version"

publish signed-3.flatpak
for name in bundle older ref; do
  installation "$name"
  update_app
  expect_version 3 "flatpak update moves the '$name' installation to the new version"
done

# The first published repository is made from a Release that was never signed.
publish plain-3.flatpak
installation unsigned-source
install_app --from site/linthra.flatpakref
expect_version 3 "a repository made from a plain bundle is signed too"

# Somebody else's repository at the same address.
use_new_key "Not Linthra"
make_bundle 4
publish plain-4.flatpak
installation bundle
update_app || true
expect_version 3 "an update signed by another key is refused"

# A secret that does not belong to the committed public key.
gpg --homedir gpg --batch --armor --export "Linthra smoke" >"$LINTHRA_FLATPAK_PUBLIC_KEY"
if "$UPDATES" bundle plain-4.flatpak mismatched.flatpak 2>/dev/null; then
  fail "signing with a key other than the committed one was accepted"
fi
echo "PASS: a signing key that does not match the committed one is refused"
