Listings recorded on 2026-12-28 from Apache 2.4.72 (`mod_dav`), nginx 1.24
with `dav_ext`, rclone 1.76.1 (`serve webdav`) and Nextcloud 32.0.15, all in
containers, asked with `PROPFIND`, `Depth: 1` and the properties Linthra asks
for (`REQUEST` in `native/linthra_core/src/webdav/multistatus.rs`).

They all list one folder made for it: the folders `@eaDir`, `AC%DC #1`,
`Björk`, `Bon Iver` and `Empty`, and the files `100%.mp3`, `音楽.m4a`,
`cover.jpg` and `caf\xe9.mp3` (Latin-1, not UTF-8).
