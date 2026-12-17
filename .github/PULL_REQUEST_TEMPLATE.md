Closes #<issue-number>

## Summary
Brief description of changes. Link the issue this PR closes with
`Closes #<issue-number>` on the first line.

## Type of Change
- [ ] Bug fix
- [ ] New feature
- [ ] Documentation update
- [ ] Refactoring

## Decision Record
Every PR that links an issue (`Closes #<issue-number>` above) must carry
this section, so the durable analysis record survives the squash merge into
git history.

- **Root cause:** <one-paragraph diagnosis>
- **Options considered:** <options explored>
- **Options rejected:** <each rejected option with a one-line reason>
- **Selected option:** <chosen option and why>
- **Residual risk:** <what remains uncertain or accepted as a known limitation>
- **Reproduction:** <required when the linked issue is a bug> cite a runnable
  regression test or reproduction command (e.g. `bats test/<file>.bats
  --filter '<name>'` or a shell command) so the bug-proof gate can run it red
  at the merge base and green at the PR head.

## Checklist
- [ ] I have run `make lint` and fixed any issues
- [ ] I have run `make test` and all tests pass
- [ ] I have added tests for new functionality (if applicable)
- [ ] I have updated documentation (if applicable)

## Testing
Describe how you tested these changes.
