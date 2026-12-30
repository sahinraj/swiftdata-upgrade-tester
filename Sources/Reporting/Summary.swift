extension Report {
    /// A short Markdown version for people. It says no more than the report itself.
    public var summary: String {
        var lines = ["# Upgrade report: \(outcome.rawValue)", "",
                     "Commit `\(candidate)` on \(environment.os) (\(environment.architecture)), \(environment.xcode).",
                     "", "| Case | Outcome | Details |", "| --- | --- | --- |"]
        lines += cases.map { "| \($0.id) | \($0.outcome.rawValue) | \($0.details) |" }
        if cases.isEmpty { lines.append("| none | incomplete | No cases were planned. |") }
        return lines.joined(separator: "\n") + "\n"
    }
}

private extension Report.Case {
    var details: String {
        guard !attempts.isEmpty else { return "Never ran." }
        return attempts.enumerated().map { index, attempt in
            let failures = attempt.failures.map { code in
                code.rawValue + (attempt.stage.map { " (\($0.rawValue))" } ?? "")
            }
            let findings = attempt.checks.flatMap { check in
                check.findings.map { finding in
                    let name = finding.entity + (finding.property.map { ".\($0)" } ?? "")
                    return "\(check.name): \(finding.code.rawValue) \(name) ×\(finding.count)"
                }
            }
            let all = failures + findings
            let text = all.isEmpty ? "Checks passed: \(attempt.checks.count)" : all.joined(separator: ", ")
            return attempts.count == 1 ? text : "Attempt \(index + 1): \(text)"
        }.joined(separator: "; ")
    }
}
