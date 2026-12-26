# Delivery plan

The current sample demonstrates an on-disk V1 → V2 rename and a relationship
invariant. Generate every sample from synthetic data and validate a disposable copy.

| Milestone | Required evidence |
|---|---|
| 0.1 Store capture | Independent writer exits before capture. Baseline file inventory and digests match before and after every trial. |
| 0.2 Validation | Stable logical IDs, duplicate, missing, extra, mismatched field and lost relationship diagnostics. |
| 0.3 Upgrade matrix | V1 → current, V2 → current and sequential upgrades agree on specified invariants after cold reopen. |
| 0.4 Release fixtures | Capture synthetic stores from a real tagged sample build, record provenance and replay without rebuilding that tag. |
| 0.5 iOS integration | A disposable simulator preserves the seeded app container across an update. Verify a second launch. |
| 1.0 Release | Independent integration, immutable schema for reports, compatibility table, recovery drill and documented limitations. |

Every change begins with a failing behavioral test. Check that a deliberately
damaged copy fails for the precise intended reason. A crash, missing runner, failed
build or empty suite cannot satisfy that requirement. Verify a clean migration,
subsequent read and repeatability. Keep original fixtures private and immutable.
