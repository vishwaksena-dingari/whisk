# Security policy

whisk deletes files, so a bug that makes it remove the wrong path is treated as a security issue.

## Reporting

Please report privately through GitHub: **Security → Report a vulnerability** on this repository.
Do not open a public issue for anything that could make whisk delete data it should keep.

Include `whisk --version`, your macOS version, the exact command, and the `--dry-run` output
(redact paths you consider private).

## Supported versions

Only the latest release receives fixes.
