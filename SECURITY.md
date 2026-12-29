# Security Policy

## Supported Versions

| Version | Supported |
| --- | --- |
| `0.1.0-beta.1` | Yes (active beta) |

## Security Practices

- All imported PDFs are validated before processing and parsed locally via PDFium without executing JavaScript or remote network fetches.
- Archive extraction for voice models and backup restores enforces path-traversal normalization guards (`p.isWithin`) to prevent Zip/Tar Slip attacks.
- No credentials, API keys, or signing secrets are stored in the repository.

## Reporting a Vulnerability

Please report security issues privately by opening a GitHub Security Advisory on `siwakotiutsav/research-reader-by-utsav` rather than posting exploit details in a public issue.
