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
