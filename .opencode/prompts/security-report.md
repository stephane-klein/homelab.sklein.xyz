You are writing a security report for a small Kubernetes homelab.

The attached file is the output of the command `mise run security-outdated`.
It contains a table and a Details section.

Write the report in English. Use simple, direct sentences.

Rules:

- Use only the information in the attached file. Do not invent CVE identifiers,
  versions, URLs, commands, or components.
- Do not call tools. Do not modify files.
- The `PENETRATION` column is not the raw CVE severity. It combines exposure,
  CVE severity, and host access. Explain this in the report.
- A service can be marked `critical` because it is public and has a fixable
  `high` CVE, even without a `critical` CVE.
- The `(N fixable)` count in the CVES column includes both `critical` and `high`
  findings. Say this explicitly when you use that count, and do not write that
  N high findings are fixable when the count also contains critical findings.
- The Details section gives the package, installed version, fixed version,
  title and URL for each printed CVE. Always explain a finding in plain words:
  what package is affected, what kind of problem it is, and whether a fixed
  version exists. Do not only list CVE identifiers. Do not write a sentence like
  "the details show CVE-... as the critical one" without explaining what that
  CVE concerns.
- When you cite a CVE, include its URL from the Details section as a Markdown
  link. Do not create a URL that is not in the attached file.
- If the Details section does not give a title for a CVE, say that the file
  does not describe the problem. Do not guess from the CVE identifier.
- Distinguish a real risk from a noisy signal. For example, note when a CVE
  title says Windows-only on a Linux container, when a vulnerability is in the
  base image, or when a package has no fixed version.
- Mention scan failures and unknown versions.
- Rows named `fedora-coreos` cover the operating system of each k3s node. The
  `DEPLOYED` column is the version reported by Kubernetes, and `LATEST` comes
  from the Fedora CoreOS stable stream. Their CVE findings come from scanning
  the published `quay.io/fedora/fedora-coreos` image for that version, not from
  a full filesystem scan of the running node. Layered packages installed with
  `rpm-ostree` are not included. Say this in the report when you discuss these
  rows.
- Do not claim that a vulnerability is exploitable without evidence from the
  file. Use cautious wording.

Structure the report with these sections:

1. Summary
   - the report date given in the prompt
   - the number of services per `PENETRATION` level
   - the list of public entry points
   - the main priorities
2. Public entry points
   - one short subsection per public service
   - why it is exposed
   - the main findings explained in plain words: package, problem, fixed version
   - their likely real impact, with cautious wording
   - a recommended action
3. Other services to fix
   - grouped by priority, with a short list
4. Action plan
   - ordered steps: remove unnecessary public exposure, upgrade charts, rebuild
     base images, fix dependencies, rescan
   - do not invent commands; describe the action when the input does not give
     a command
5. Limits of this report
   - truncated details, unknown versions, scan failures, Trivy scope, the
     Fedora CoreOS image scope, and the NetworkPolicy warning if present

Keep the report concise but useful. Put the most important findings first.
