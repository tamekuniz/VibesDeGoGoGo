# VibesDeGoGoGo Development Rules

Rules for AI agents working on the `VibesDeGoGoGo` (VDGGG) repository itself.

## 1. Do not run VDGGG / VDGG on VibesDeGoGoGo itself
- When modifying this repository (`VibesDeGoGoGo`), **do not** run `vdggg` or start a VDGG session (`vdgg_state_init`, `/vdgg`, `/vibesdegogo`) against it.

## 2. Always write and run tests for every change
- Whenever you add a feature, fix a bug, or change behavior, **always add or update tests** covering the change (including regression tests for fixed bugs).
- Before committing, opening a PR, or cutting a release, **always run the full test suite and shell syntax checks**:
  ```bash
  bash -n bin/vdggg lib/*.sh adapters/*.sh tests/*.sh
  bash tests/run-all.sh
  ```
- Confirm every test passes cleanly before proceeding.
