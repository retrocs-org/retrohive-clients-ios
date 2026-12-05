# Releasing

`VERSION` is the release number; `BUILD` is the build number. A release
also needs a `## <version>` section in `CHANGELOG.md` - that section becomes the
GitHub release notes. The version is also declared in `project.yml` (`MARKETING_VERSION`); the tools refuse to build while the two disagree. The build number reaches `CFBundleVersion` through the Makefile, as before.

The tooling lives in `tools/` and is the same in every RetroHive repository;
`tools/release.json` is the only part specific to this one. It replaces the old
private `retrohive-tools` repository: nothing in it names a private host or path.

```sh
make set-version V=1.1.0      # VERSION and `project.yml`, together
make bump-build               # next BUILD
make release-plan             # what would be built
make release                  # checks, then dist/ with SHA-256 sidecars
make release-verify           # dist/ still matches the tree and the manifest
make release-prepare          # dist/release/github-assets + release notes
```

`make release` runs `make lint` and `make build` (SwiftLint, XcodeGen and Xcode, so a Mac) first and refuses to build if they fail, if a
check changes a tracked file, or if the source contains a local secret
(`src/config.local.php`, `.update-token`, `.env`, `local.properties`). Archives
are reproducible: the same tree gives the same digests.

Then commit, push to `main` on GitHub, and publish:

```sh
export GITHUB_TOKEN=...       # Contents: read and write on this repository
make release-publish CONFIRM=1
```

Publication checks that the commit is clean and holds exactly the packaged
files, that `main` on GitHub is this commit, and that the prepared assets still
match the build. It tags the commit with the bare version (`1.1.0`), creates a
draft release, uploads and digest-checks each asset, and only then makes it
public and latest. A receipt is kept in `dist/release/github-receipt.json`.

Artifacts: `retrohive-clients-ios-<version>.tar.gz` with a `.sha256`. App Store builds are archived and uploaded from Xcode as before; this release is the source.
