# One headless Chrome per test process, shared by browser tests and set as chromote's default object so Shiny tests
# (`shinytest2::AppDriver`) inherit its settings. Nothing runs Chrome or calls chromote when this file loads, so
# testthat can load helpers without Suggests.
test_browser_env <- new.env(parent = emptyenv())

# Milliseconds a browser test waits for a signal and seconds a page navigation allows before timing out.
browser_timeout <- 30000

# Skip the calling test on CRAN, without chromote, or when Chrome or Chromium is not installed.
skip_without_chrome <- function() {
  testthat::skip_on_cran()
  testthat::skip_if_not_installed("chromote")
  testthat::skip_if(is.null(chromote::find_chrome()), "No Chrome or Chromium on this machine")
}

# Arguments for headless Chrome: a profile inside tempdir() so R removes it when the session ends (close() leaves it
# behind), and classic scrollbars on macOS to match CI runners.
chrome_args <- function(profile) {
  args <- c(chromote::get_chrome_args(), paste0("--user-data-dir=", profile))
  if (identical(Sys.info()[["sysname"]], "Darwin")) {
    args <- c(args, "-AppleShowScrollBars", "Always")
  }
  args
}

chrome_close <- function(browser) {
  if (inherits(browser, "Chromote")) {
    tryCatch(browser$close(), error = function(e) NULL)
  }
  invisible()
}

chrome_is_usable <- function(browser) {
  inherits(browser, "Chromote") &&
    isTRUE(tryCatch(browser$is_alive(), error = function(e) FALSE)) &&
    isTRUE(tryCatch(
      {
        browser$check_active()
        TRUE
      },
      error = function(e) FALSE
    ))
}

chrome_register_teardown <- function(browser) {
  teardown <- tryCatch(testthat::teardown_env(), error = function(e) NULL)
  if (!is.null(teardown) && !identical(teardown, .GlobalEnv)) {
    expr <- substitute(chrome_close(b), list(b = browser))
    do.call(base::on.exit, list(expr, add = TRUE), envir = teardown)
  } else {
    # Parallel testthat workers use .GlobalEnv as teardown_env() and exit when tests finish.
    reg.finalizer(browser, function(b) chrome_close(b), onexit = TRUE)
  }
}

# Start a headless Chrome with a longer startup timeout for busy CI runners, and close it when the run ends.
chrome_start <- function() {
  profile <- tempfile("chrome-profile-")
  tmp <- tempfile("chrome-tmp-")
  dir.create(profile, recursive = TRUE, showWarnings = FALSE)
  dir.create(tmp, recursive = TRUE, showWarnings = FALSE)
  # Chrome can take more than chromote's default 10 seconds to start on a busy CI runner.
  old <- options(chromote.timeout = 60)
  on.exit(options(old), add = TRUE)
  # Point TMPDIR inside tempdir() too so Chrome's helper temp folders stay out of the system temp directory.
  old_tmpdir <- Sys.getenv("TMPDIR", unset = NA_character_)
  Sys.setenv(TMPDIR = tmp)
  on.exit(
    if (is.na(old_tmpdir)) Sys.unsetenv("TMPDIR") else Sys.setenv(TMPDIR = old_tmpdir),
    add = TRUE
  )
  browser <- chromote::Chromote$new(
    browser = chromote::Chrome$new(args = chrome_args(profile))
  )
  browser$default_timeout <- browser_timeout / 1000
  chrome_register_teardown(browser)
  browser
}

# Return the shared headless Chrome (starting or replacing it if needed) and keep it as chromote's default object.
test_browser <- function() {
  skip_without_chrome()
  browser <- test_browser_env$browser
  if (!chrome_is_usable(browser)) {
    chrome_close(browser)
    browser <- chrome_start()
    test_browser_env$browser <- browser
  }
  has_default <- chromote::has_default_chromote_object()
  if (!has_default || !identical(chromote::default_chromote_object(), browser)) {
    chromote::set_default_chromote_object(browser)
  }
  browser
}

# Ensure chromote's default Chrome is running with these settings (for shinytest2::AppDriver).
chrome_ensure_default <- function() {
  test_browser()
  invisible()
}

# Keep a tab treated as visible and focused even when another tab is in front.
page_stay_visible <- function(page) {
  page_session(page)$Emulation$setFocusEmulationEnabled(enabled = TRUE)
  invisible(page)
}

# Open a ChromoteSession in the shared Chrome and close it when the calling test ends.
local_chrome_session <- function(env = parent.frame()) {
  stopifnot(is.environment(env))
  session <- chromote::ChromoteSession$new(parent = test_browser())
  closer <- function() {
    tryCatch(
      if (session$parent$is_active()) session$close(),
      error = function(e) NULL
    )
  }
  do.call(base::on.exit, list(substitute(fn(), list(fn = closer)), add = TRUE), envir = env)
  page_stay_visible(session)
  session
}
