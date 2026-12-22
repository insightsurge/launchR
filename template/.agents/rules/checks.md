# Checks

- **The pass mark is CRAN's:** R CMD check with 0 errors, 0 warnings and 0 notes. On top of that: style (Air, lintr,
  and Biome when there is a `biome.json`), help pages in sync with roxygen, a documented return value for every export,
  spelling, tests, coverage, a test for every new R line, a check without the `Suggests` packages, and, in CI, a secret
  scan.
- **Tools on your computer:** Air (R formatting) and Biome (JS and CSS, only with a `biome.json`) are separate
  programs, not R packages: install them from <https://posit-dev.github.io/air/> and <https://biomejs.dev>. When one is
  missing, say which and ask before installing it.
{{#has_checks}}
- **The R packages the checks need** are listed in `.github/workflows/README.md`.
- **CI** runs the checks set up in `.github/workflows/`, one file each, when the file says; its `README.md` says what
  each does and how to change one.
- **Before a pull request,** run the quality gate's `fast` mode and the test files of what changed
  (`tests --filter <name>`), and name both in the pull request ("Run the checks on your computer" in
  `.github/workflows/README.md`). CI's checks must be green before the merge. While fixing a failure, re-run only that
  step or test. Without the gate, run at least `devtools::document()`, `devtools::test()`, `devtools::check()` and
  `air format .`.
- **A whole `tests` run** is needed for a big pull request, one that bundles several merged ones, or one where CI
  doesn't run all the tests. Only `tests` and `full` fail on a new line in `R/` that no test runs. Run `full` for a
  release, and when asked whether the package is ready for CRAN.
- **Reading the gate:** exit 0 passed; 1 a step failed (start with the first FAIL line and its log); 2 it couldn't
  judge the package, for example a missing tool or package: name it and ask before installing anything; 3 the only
  failures passed when re-run (a probable flake): not a pass, say so. Of the partial runs, only `--filter` counts,
  beside `fast` as above; `--steps` and `--no-coverage` runs are not evidence that a pull request is ready.
{{/has_checks}}
{{^has_checks}}
- **Before a pull request,** run at least `devtools::document()`, `devtools::test()`, `devtools::check()` and
  `air format .`.
{{/has_checks}}
- **Don't make a check pass by weakening it.** Without being asked, don't edit workflow files, their `@v` versions or
  `permissions:` blocks, `.lintr`, `air.toml` or the coverage limit, and don't add `# nolint`,
  `# nocov` or `skip()`. Explain the failure instead.
- **A new file or folder at the top level** goes in `.Rbuildignore` if it doesn't belong in the built package;
  otherwise R CMD check notes it, and a note fails.
- **Code, examples and vignettes work without the `Suggests` packages;** a job checks this.
- **Secrets:** a found secret is removed and its key rotated. `gitleaks:allow` is only for a false alarm.
