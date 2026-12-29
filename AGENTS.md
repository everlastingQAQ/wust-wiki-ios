# Repository rules

- Use a clean-room implementation. Never read, copy, port or translate GPL or AGPL implementations, including the upstream mobile foundation. Use reviewed schemas, synthetic inputs and independently observed outputs. Pin data by full revision and hash. Review redistribution rights before packaging content.
- Keep human attribution accurate. Never add an AI or bot `Co-authored-by` trailer. Check the complete commit range with `Scripts/check-commit-trailers.sh`.
- Keep credentials, signing material, account identifiers, personal samples, real student records and unredacted logs out of source, tests, artifacts and issues. Use synthetic fixtures. Export only allowlisted diagnostics by explicit user action.
- Edit `project.yml` for all project changes. Generate with XcodeGen and keep the generated project untracked. Maintain iOS 17 and Swift 6 compatibility. Keep package production targets Foundation-only.
- Run `python3 Scripts/validate-repo.py` and both package suites where available. Keep credentials confined to the trusted manual distribution job.
