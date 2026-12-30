# SwiftData Upgrade Tester

A SwiftData store can open successfully after an upgrade and still lose a relationship.
This development preview tests small on-disk examples with two and three schema versions.

## Run the first regression

On macOS 14 or newer, select Xcode 16 or newer with Swift 6 and run from the repository root.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/verify
```

The script writes a synthetic note and folder with schema V1, exits the writer and
copies the fixture directory into two temporary workspaces. V2 renames title to heading.
One control deliberately removes a link **after migration** to prove the validator catches
the error. Expect one "FAIL: note 42 lost its folder" line for that control. The clean copy
must pass twice in separate processes. A successful overall run exits zero.

## The upgrade matrix

`Examples/ThreeVersions` is one small app at three schema versions. V2 renames a field and
V3 adds one and fills it in for existing notes. `MatrixTests` seals a store from each
version, upgrades fresh copies, then compares every record and link with data written by hand.
Each step runs in its own process.

| Path | What it shows |
| --- | --- |
| V1 → V3 | A user who skipped V2 loses nothing. |
| V2 → V3 | The usual upgrade works. |
| V1 → V2 → V3 | The result matches the direct upgrade, also after edits in V2. |
| V3 reopened | The backfill does not run twice. |
| New V3 store | A clean install works without migrating. |
| V1 → broken V2 | A forgotten rename is reported for each note it damaged. |

A renamed field must keep `@Attribute(originalName:)` in every later version. When V3 left
it out, even stores written by V2 failed to open on macOS 15.

V1 and V2 are frozen. A test checks their digests, so change the app by adding a version.
Run only the matrix with `swift test --filter MatrixTests`.

## Stores from an older release

`Examples/ReleaseWriter` builds the example app as it was at a Git tag, lets that build write
synthetic data, and archives the sealed store. The archive can be replayed later, even if the
tag no longer builds or is gone.

```sh
swift run ReleaseWriter capture <repository> <tag> 1 Examples/ReleaseWriter/ExpectedV1.json <new archive>
swift run ReleaseWriter verify <archive> <manifest digest> <tag> <commit>
```

`capture` prints the tag, the commit and the manifest digest. Keep them away from the archive,
because `verify` needs them to detect a swapped or edited one. Archives can't be created inside
a Git working tree. Capturing runs code from the tag, so use only a repository you trust.

## Updating an app in the iOS simulator

`Examples/SimulatorHost` builds the example as two versions of one iOS app with the same bundle
identifier. In a new simulator it installs the old version, stores synthetic data, installs the
new version over it and launches that twice. Every record and link must survive. As a control, it
then removes the old app before installing the new one, which must lose the data.

```sh
SIMULATOR_TESTS=1 swift test --filter InPlaceUpgradeTests
```

This needs an iOS runtime from Xcode and took 7 to 14 minutes on GitHub's Intel runner, so a plain
`swift test` and `scripts/verify` skip it. The simulator lives in a temporary device set and is
deleted afterwards. Your own simulators are not touched.

## Reports

`Reporting` writes how each trial of a run ended to one JSON file, and gives the exit code for a
command line tool. It keeps crashes, timeouts, unusable input and lost data apart. A run with no
cases, or with one that never ran, cannot pass. The file holds no paths, record keys or values, and
the same results always give the same bytes. [The format is documented](docs/report-format.md).

`Examples/ReportConsumer` is a separate package that uses only the public API:

```sh
swift run --package-path Examples/ReportConsumer ReportConsumer <new report file>
```

Use only the supplied synthetic demos. Custom adapters and larger test matrices are planned work.
This preview uses a macOS Swift package with CloudKit disabled.

[Project website](https://sahinraj.github.io/swiftdata-upgrade-tester/) · [Engineering plan](docs/PLAN.md) · [Developer instructions](AGENTS.md) · [Security](SECURITY.md)

Maintained by [Sahin Nisar Raj](https://sahinraj.com). MIT licensed.

## Website deployment

The static site in `docs/` deploys via [`.github/workflows/pages.yml`](.github/workflows/pages.yml)
using only scoped `GITHUB_TOKEN` permissions (`contents: read`, `pages: write`,
`id-token: write`) with no personal access token.

1. **One-time owner setup:** In **Settings → Pages → Build and deployment**, set
   **Source** to **GitHub Actions** before the first deployment (`configure-pages`
   does not pass `enablement: true`).
2. **Initial deploy:** Merge changes on `main` (or run **Actions → Deploy Pages →
   Run workflow**). Optionally set the repository homepage URL to
   `https://sahinraj.github.io/swiftdata-upgrade-tester/`.
3. **Deployment smoke test:** After the workflow succeeds, confirm the site and
   assets return HTTP 200:

   ```sh
   for path in "" styles.css app.js favicon.svg; do
     curl -fsSI "https://sahinraj.github.io/swiftdata-upgrade-tester/${path}" | head -n 1
   done
   ```

   Then load `https://sahinraj.github.io/swiftdata-upgrade-tester/` in a browser and
   confirm no console errors, working control specimen switcher, tamper simulator,
   `FixtureError` tabs, theme toggle, and links to `https://sahinraj.com`.
