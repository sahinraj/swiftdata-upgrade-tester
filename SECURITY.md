# Security and test data

Use GitHub Security → Report a vulnerability for private reports. Share a synthetic
reproduction, revision and environment. If a credential leaked, revoke it immediately.
Report the location privately and keep copies out of issues and chat.

Only main is supported. Never upload actual app data, SQLite or SwiftData stores,
WAL files, external blobs, app containers, CloudKit records, signing assets,
private source, real logs, crash dumps or test bundles. Generate synthetic data locally.
Review the diff of every workflow, package manifest, build script and hook before running.
Use disposable workers with no signing identity, credentials, iCloud account or personal data.
Never point the test harness at a working app container. Production repair and recovery
are outside this project's scope.
