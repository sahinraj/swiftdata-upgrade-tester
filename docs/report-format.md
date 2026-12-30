# Report format 1

`Reporting` turns the results of a run into one JSON file. Its bytes depend only on the results,
so running the same fixtures again on the same machine gives an identical file.

[`ExpectedReport.json`](../Examples/ReportConsumer/ExpectedReport.json) is a complete example. The package
beside it uses only the public API and must reproduce that file exactly:

```sh
swift run --package-path Examples/ReportConsumer ReportConsumer <new report file>
```

## Outcomes

The first outcome in this table that applies to any trial is the outcome of the whole run.

| Outcome | Exit code | Meaning |
| --- | --- | --- |
| `integrity-violation` | 5 | The sealed fixture changed, or something reached outside the trial. Discard the run and quarantine the fixture. |
| `data-regression` | 1 | The migration finished, but the data is not what was expected. |
| `migration-failure` | 3 | Opening, migrating, saving or reopening the store failed. |
| `crash` | 4 | A process of the trial crashed. |
| `timeout` | 4 | A process of the trial took too long and was stopped. |
| `infrastructure` | 4 | The trial could not be run or cleaned up. This says nothing about the migration. |
| `invalid-input` | 2 | The fixture or the expected data cannot be used. |
| `incomplete` | 6 | A planned case or check was not run, or no cases were planned. |
| `passed` | 0 | Every planned check was made and found nothing. |

## Fields

| Field | Content |
| --- | --- |
| `format` | Always `1`. |
| `candidate` | Full commit hash of the app under test. |
| `environment` | `architecture`, `os` and `xcode`, as given by the caller. Slashes are refused, so these can't hold a path. |
| `outcome` | The outcome of the run. |
| `cases` | Every planned case, sorted by `id`, including those that never ran. |
| `cases[].fixture` | The `id` of the sealed fixture and the `digest` of its manifest. |
| `cases[].plannedChecks` | What every trial of this case has to check. Never empty. |
| `cases[].outcome` | The worst outcome of its attempts, or `incomplete` without any. |
| `cases[].attempts` | One entry per trial, oldest first. A retry is added and never replaces an earlier attempt. |
| `attempts[].outcome` | The outcome of this trial. |
| `attempts[].stage` | `open`, `migrate`, `save`, `reopen` or `compare`, if the trial failed and the caller named its steps with `Stage`. Otherwise left out. |
| `attempts[].failures` | Codes for what ended the trial. If cleaning up failed as well, that comes first. |
| `attempts[].checks` | The checks that were made, sorted by `name`, each with its `findings`. |
| `findings[]` | `code`, `entity`, `property` and the `count` of differences like it, sorted in that order. |

Failure codes are the raw values of
[`FailureCode`](../Sources/Reporting/FailureCode.swift). These are all the finding codes:

| Finding codes | `property` |
| --- | --- |
| `record.missing`, `record.extra`, `record.duplicate`, `record.duplicate-expected` | Never present |
| `field.missing`, `field.unexpected`, `field.became-null`, `field.became-non-null`, `field.changed` | Always present |
| `relationship.missing`, `relationship.unexpected`, `relationship.different-shape`, `relationship.lost-target`, `relationship.extra-target`, `relationship.wrong-target`, `relationship.reordered` | Always present |

`record.duplicate-expected` means that the expected data repeats a record, so its outcome is
`invalid-input`. All others are a `data-regression`.

## What is left out

Paths, record keys, field values and error descriptions never appear. An entity or property name that is
not a plain ASCII identifier is given as `redacted`. Other names appear as they are, so do not build them
from data.

Times and durations are left out too, because they would make every report different.

## Reading a report

`Report(reading:)` works out every outcome again. It refuses a report whose outcomes do not follow from its
content, that uses a code not listed here, that no trial could have produced, whose bytes are not in the one
canonical form, or whose `format` it does not know. This finds
mistakes and careless edits, not forgery. Someone can still write a consistent report about a run that
never happened, so get reports from a machine you trust.

A report is created in one step and never replaces an existing file.

Format 1 will not change. A new field, outcome or code needs a new `format`.
