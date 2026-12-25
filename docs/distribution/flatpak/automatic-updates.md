# Automatic Flatpak updates

Installed Flatpaks update themselves from a small Flatpak repository published
with the website, at `https://linthra.ca/flatpak/`. GNOME Software, KDE Discover
and `flatpak update` all read it like any other source.

After a release is verified, `publish-stable-release.yml` runs
[`publish-site.yml`](../../../.github/workflows/publish-site.yml). That takes the
`.flatpak` on the latest Release, signs it, and deploys it next to `docs/`.
There is nothing extra to do for a release, and nothing is stored between runs.
The logic is in `scripts/flatpak_updates.sh`, and
`scripts/flatpak_updates_smoke.sh` runs real updates against it in CI.

## Setting it up

This is done once. Until step 3 lands, releases ship a plain bundle and GitHub
publishes `docs/` as before.

1. Create the signing key, on your own computer:

   ```sh
   gpg --batch --passphrase '' --quick-gen-key "Linthra Flatpak" rsa4096 sign never
   gpg --armor --export-secret-keys "Linthra Flatpak" > linthra-flatpak-private.asc
   gpg --armor --export "Linthra Flatpak" > linthra-flatpak.asc
   ```

   Put the whole content of `linthra-flatpak-private.asc` in a repository secret
   named `FLATPAK_GPG_PRIVATE_KEY`, and keep a backup somewhere safe. Never
   commit it.
2. In the repository's Settings, Pages, set Source to **GitHub Actions**. The
   current site stays up.
3. Commit the public key as `flatpak/linthra-flatpak.asc`. The merge publishes
   the repository from the latest Release.

**Do not lose or replace the key.** Installed copies only accept updates signed
by it, so with another key everyone would have to reinstall.

## What people have to do

- New install: `flatpak install --user https://linthra.ca/linthra.flatpakref`,
  or the `.flatpak` from the Release.
- Installed from an older `.flatpak`: install the next release's `.flatpak` once,
  the same way as the first time, over the existing one. Nothing needs to be
  removed first. Updates are automatic from there.

An install upgraded that way gets its updates over HTTPS but does not check the
signature, because Flatpak keeps the setting from the first install. Turning it
on is optional:

```sh
curl -O https://raw.githubusercontent.com/TheZupZup/Linthra/main/flatpak/linthra-flatpak.asc
flatpak remote-modify --user --gpg-verify --gpg-import=linthra-flatpak.asc linthra-origin
```
