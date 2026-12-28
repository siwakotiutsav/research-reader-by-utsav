# Publication checklist

No remote is configured. The local Git history is ready for review. The current environment returned HTTP 401 Bad credentials on the authenticated GitHub user request. Ownership and repository availability could not be established. No GitHub URL, release or public upload exists from this build.

1. Authenticate GitHub CLI securely in the intended account. Verify with gh auth status and gh api user --jq .login. Never paste tokens into the source or issue tracker.
2. Resolve the exact owner and inspect OWNER/research-reader-by-utsav. If it exists, compare the remote history and contents, and agree on a non-destructive branch or pull request. Do not force push. Only a confirmed absent repository permits creation.
3. Review tracked files and history for secrets, personal information and unrelated assets. Complete native binary license, provenance and dependency checks. Resolve the engineering gaps in STATUS.md and repeat validation.
4. If absent and approved for publication, run the following from the repository, substituting the verified account.

       gh repo create OWNER/research-reader-by-utsav --public --source=. --remote=origin --push

5. Review CI artifacts privately. The Android development key is unsuitable for distribution. Use protected signing credentials, Apple notarization and Windows code signing where required. Confirm checksums after signing and run clean install and uninstall tests. Publish only validated targets with release notes, installation steps and known limitations. Keep version 1 blocked until all acceptance checks pass.
