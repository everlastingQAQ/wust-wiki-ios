# Repository rules

- The owner authorizes the 武科大 Wiki brand, published Markdown, reviewed structured data and anonymous read-only food proxy from `jiangescn/wust-wiki` for this iOS repository. Preserve published text and attribution. Pin every input by full revision and SHA-256 in `Data/upstream.lock.json`. Use only the reviewed input paths in `Scripts/campus_data.py` and review redistribution rights before adding material.
- Maintain a clean-room implementation. Never read, copy, port or translate GPL or AGPL implementations. Both `mobile/lib/foundation/` (AGPL) and `mobile/lib/third_party/` (GPL) are off limits. Use approved data schemas, the food route spec, synthetic inputs and independently observed outputs.
- In `everlastingQAQ/wust-wiki-ios`, keep `everlastingQAQ` as Git author and committer. Credit each participating AI with its standard trailer after a blank line. This convention applies only to this iOS repository.
  - GPT/Codex uses `Co-authored-by: Codex <noreply@openai.com>`.
  - Gemini/Antigravity uses `Co-authored-by: Gemini <218195315+gemini-cli@users.noreply.github.com>`.
  - Claude uses `Co-authored-by: Claude <noreply@anthropic.com>`.
- Keep credentials, signing material, account identifiers, personal samples, real student records and unredacted logs out of source, tests, artifacts and issues. Use synthetic fixtures. Export only allowlisted diagnostics by explicit user action.
- Edit `project.yml` for all project changes. Generate with XcodeGen and keep the generated project untracked. Maintain iOS 17 and Swift 6 compatibility. Keep package production targets Foundation-only.
- Run `python3 Scripts/validate-repo.py` and both package suites where available. Keep credentials confined to the trusted manual distribution job.
