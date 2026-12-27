# SwiftData Upgrade Tester

A SwiftData store can open successfully after an upgrade and still lose a relationship.
This development preview tests a small on-disk example with two schema versions.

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

Use only the supplied synthetic demo. Release-build capture, custom adapters, skipped
versions, simulator upgrade paths and larger test matrices are planned work. This preview
uses a macOS Swift package with CloudKit disabled.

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
