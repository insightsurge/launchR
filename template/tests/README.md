# Tests

Tests live in `tests/testthat/`, one file per topic, named `test-<topic>.R`. Run them all with `devtools::test()`, or
in RStudio choose Build, then Test Package. Learn more: <https://r-pkgs.org/testing-basics.html>.

## Test file kinds

Most tests go in a plain `test-<topic>.R` file and run everywhere. Some tests can't run everywhere, so
they go in a file whose name ends in a kind. The examples next to each are in `tests/testthat/`:

| File name ends in | What it holds | Example | Runs in |
| --- | --- | --- | --- |
| `.R` (plain) | Quick tests that run everywhere | `test-say_hello.R` | {{runs_plain}} |
{{#has_frontend}}
| `-browser.R` | Tests that drive a browser (chromote) with `helper-chrome.R` and `helper-wait.R` | `test-demo-browser.R` | {{runs_browser}} |
{{/has_frontend}}
| `-snap.R` | Snapshot tests (`expect_snapshot()`): the output is saved in `_snaps/` and compared on later runs | `test-say_hello-snap.R` | {{runs_snap}} |
| `-extended.R` | Slow or detailed tests | `test-say_hello-extended.R` | {{runs_extended}} |

{{#has_full_tests}}
`full-tests` runs every kind, with Chrome for browser tests (deliberate skips are allowed, though it fails if no test runs at all). CRAN skips every kind but the plain one. Snapshot tests
{{/has_full_tests}}
{{^has_full_tests}}
CRAN skips every kind but the plain one. Snapshot tests
{{/has_full_tests}}
skip on CRAN by themselves; start each other file, or each test in it, with a skip line, so it skips there too:

```r
{{#has_frontend}}
skip_without_chrome()                                             # -browser.R files (in helper-chrome.R)
{{/has_frontend}}
skip_if_not(identical(Sys.getenv("EXTENDED_TESTS"), "true"), "an extended test")   # -extended.R files
```

## On your computer

`devtools::test()` runs the plain, snapshot and browser tests. The extended ones run too when `EXTENDED_TESTS` is
`true`: the package's `.Renviron` sets it when one of your checks runs them in CI. `.Renviron` is kept out of git, so a
fresh clone doesn't have it; to run the extended tests there, add the line `EXTENDED_TESTS=true` to a `.Renviron` in
the package's folder, or run:

```r
Sys.setenv(EXTENDED_TESTS = "true")
devtools::test()
```

When a snapshot changes on purpose, accept the new one with `testthat::snapshot_accept()`, or look first with
`testthat::snapshot_review()`. Commit the files in `tests/testthat/_snaps/`: CI compares with them, and refuses to
create a missing one.
{{#has_frontend}}

## Browser test helpers

`tests/testthat/helper-chrome.R` and `tests/testthat/helper-wait.R` stay safe to load when `chromote` is absent (such
as in `no-suggests` runs) and give browser tests shared Chrome lifecycle and polling helpers:

- `skip_without_chrome()`: skips on CRAN, without `chromote`, or when Chrome/Chromium is missing.
- `local_chrome_session()` and `chrome_ensure_default()`: start one shared headless Chrome per test process with a
  profile inside `tempdir()` (so R removes it at session end), a 60 s startup timeout, classic scrollbars on macOS to
  match CI, `Emulation.setFocusEmulationEnabled` so tabs stay treated as visible, and `chromote`'s default object set
  (for Shiny tests using `shinytest2::AppDriver`).
- `wait_page()` and `wait_polls()`: wait until a condition holds on two polls in a row within a time limit, instead of
  sleeping a fixed time; `page_try()` evaluates JavaScript in a `ChromoteSession` or `AppDriver` without throwing on
  transient errors.
{{/has_frontend}}
