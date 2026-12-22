# Writes the full tests' part of the pull request's CI report, for one R version: the counts (with the tests in
# plain, browser, snapshot and extended files), the failing and skipped tests, the slowest test files and the files that got
# slower than on main. Sourced by full-tests.yaml's test step, which runs the tests with file_time_reporter and
# calls write_full_tests_report(results, reporter$seconds(), reporter$elapsed(), silent) before it decides whether the job
# fails.
# Environment: R_LABEL (the platform, such as "ubuntu-26.04, R release"), OUT (the Markdown part), TIMINGS (a CSV of seconds per file, kept
# from main runs), BASELINE_DIR, BASELINE_FOUND and BASELINE_SHA (main's timings, from main-baseline), TEST_PROCESSES
# (how many processes run the test files).

# A file counts as slower when it takes at least this much longer than on main, both relatively and in seconds.
slower_ratio <- 1.25
slower_seconds <- 10
# The timing table is shown when a file takes at least this long, or got slower.
table_seconds <- 10

# testthat's parallel progress reporter (a line per file as it finishes, with its time) that also keeps each file's
# elapsed time. Several processes run the files at once, and in a parallel run the results' own test times are
# about zero, so the times come from when each file's first event and its end arrive (testthat sends a parallel
# reporter the events as they happen).
file_time_reporter <- R6::R6Class(
  "FileTimeReporter",
  inherit = testthat::ParallelProgressReporter,
  public = list(
    starts = list(),
    ends = list(),
    current = NA_character_,
    began = NULL,
    finished = NULL,
    start_reporter = function() {
      self$began <- Sys.time()
      super$start_reporter()
    },
    end_reporter = function() {
      self$finished <- Sys.time()
      super$end_reporter()
    },
    # How long the whole run took, start to end (shorter than the files' sum when several run at once).
    elapsed = function() as.numeric(difftime(self$finished, self$began, units = "secs")),
    start_file = function(file) {
      self$current <- file
      if (is.null(self$starts[[file]])) {
        self$starts[[file]] <- Sys.time()
      }
      super$start_file(file)
    },
    end_file = function() {
      self$ends[[self$current]] <- Sys.time()
      super$end_file()
    },
    seconds = function() {
      files <- intersect(names(self$starts), names(self$ends))
      secs <- vapply(files, function(f) as.numeric(difftime(self$ends[[f]], self$starts[[f]], units = "secs")), 1)
      data.frame(file = files, seconds = unname(secs))
    }
  )
)

# Seconds as minutes ("14.1 min"), or as seconds under a minute ("42 s").
duration <- function(seconds) {
  ifelse(seconds >= 60, sprintf("%.1f min", seconds / 60), sprintf("%.0f s", seconds))
}

# The first lines of a test's message, on one line for a table cell.
short_message <- function(message) {
  lines <- utils::head(strsplit(message, "\n", fixed = TRUE)[[1]], 3)
  text <- paste(trimws(lines), collapse = " ")
  text <- gsub("|", "\\|", text, fixed = TRUE)
  if (nchar(text) > 200) paste0(substr(text, 1, 200), "...") else text
}

# One row per failing, erroring or skipped test, with its first such message.
problem_rows <- function(results, classes) {
  rows <- lapply(results, function(test) {
    hits <- Filter(function(e) inherits(e, classes), test$results)
    if (length(hits) == 0) {
      return(NULL)
    }
    data.frame(file = test$file, test = test$test, message = short_message(conditionMessage(hits[[1]])))
  })
  do.call(rbind, c(list(data.frame(file = character(), test = character(), message = character())), rows))
}

# At most `max` rows, then a line saying how many were left out (the job's log has them all).
table_lines <- function(rows, max = 30) {
  shown <- utils::head(rows, max)
  test <- gsub("|", "\\|", shown$test, fixed = TRUE)
  c(
    "| File | Test | Message |",
    "| :--- | :--- | :--- |",
    sprintf("| `%s` | %s | %s |", shown$file, test, shown$message),
    if (nrow(rows) > max) c("", sprintf("And %d more: see the job's log.", nrow(rows) - max))
  )
}

plural <- function(n, word) sprintf("%d %s%s", n, word, if (n == 1) "" else "s")

# A collapsed section; `open` shows it expanded (for failures, which need acting on).
details <- function(summary, body, open = FALSE) {
  c(if (open) "<details open>" else "<details>", sprintf("<summary>%s</summary>", summary), "", body, "", "</details>")
}

# The files much slower than on the default branch (slower_ratio and slower_seconds), from main's timings when
# main-baseline found them: their count, and the lines that say so for the timing table.
slower_files <- function(timings) {
  none <- list(count = 0L, body = character())
  if (!identical(Sys.getenv("BASELINE_FOUND"), "true")) return(none)
  base_file <- file.path(Sys.getenv("BASELINE_DIR"), basename(Sys.getenv("TIMINGS")))
  if (!file.exists(base_file)) return(none)
  base <- utils::read.csv(base_file)
  both <- merge(timings, base, by = "file", suffixes = c("", "_main"))
  slower <- both[both$seconds >= both$seconds_main * slower_ratio & both$seconds - both$seconds_main >= slower_seconds, ]
  sha <- substr(Sys.getenv("BASELINE_SHA"), 1, 7)
  if (nrow(slower) == 0) {
    return(list(count = 0L, body = sprintf("No file is much slower than on the default branch at %s.", sha)))
  }
  list(count = nrow(slower), body = c(
    sprintf("Slower than on the default branch at %s:", sha),
    "",
    "| File | Here | Default branch |",
    "| :--- | ---: | ---: |",
    sprintf("| `%s` | %s | %s |", slower$file, duration(slower$seconds), duration(slower$seconds_main))
  ))
}

# `silent`: the selected files that reported no test, which skipped as a whole (a file skipped from its first line).
write_full_tests_report <- function(results, timings, elapsed = NA_real_, silent = character()) {
  label <- Sys.getenv("R_LABEL")
  frame <- as.data.frame(results)
  utils::write.csv(timings, Sys.getenv("TIMINGS"), row.names = FALSE)

  failed <- problem_rows(results, c("expectation_failure", "expectation_error"))
  skipped <- problem_rows(results, "expectation_skip")
  passed <- sum(frame$failed == 0L & !frame$error & !frame$skipped)
  no_tests <- nrow(failed) == 0 && sum(frame$passed, na.rm = TRUE) == 0L
  on_cran_skip <- any(skipped$message %in% c("Reason: On CRAN", "On CRAN"))
  ok <- nrow(failed) == 0 && !no_tests && !on_cran_skip
  # The tests in each kind of file: test-<name>.R, and test-<name>-browser.R, -snap.R and -extended.R.
  kind <- factor(
    ifelse(grepl("-(browser|snap|extended)[.]R$", frame$file), sub("^.*-(browser|snap|extended)[.]R$", "\\1", frame$file), "plain"),
    levels = c("plain", "browser", "snap", "extended"),
    labels = c("plain", "browser", "snapshot", "extended")
  )
  kinds <- table(kind)
  kinds_text <- if (any(kinds > 0)) {
    paste0(kinds[kinds > 0], " in ", names(kinds)[kinds > 0], " files", collapse = ", ")
  } else {
    ""
  }
  reason <- if (no_tests) {
    " (no test ran: every test was skipped)"
  } else if (on_cran_skip) {
    " (NOT_CRAN did not reach the tests: skip_on_cran() skipped)"
  } else {
    ""
  }
  slower_note <- slower_files(timings)
  first <- sprintf(
    "%s **Full tests, %s:** %d passed · %d failed · %d skipped%s%s%s",
    if (ok) "\u2705" else "\u274c",
    label,
    passed,
    nrow(failed),
    nrow(skipped),
    if (is.na(elapsed)) "" else paste0(" · ", duration(elapsed)),
    if (nzchar(kinds_text)) paste0(" · ", kinds_text) else "",
    reason
  )
  if (slower_note$count > 0) {
    first <- paste0(first, sprintf(" · \u26a0\ufe0f %d %s slower than on the default branch", slower_note$count, if (slower_note$count == 1) "file" else "files"))
  }
  out <- first
  if (nrow(failed) > 0) {
    out <- c(out, "", details(plural(nrow(failed), "failing test"), table_lines(failed), open = TRUE))
  }
  if (nrow(skipped) > 0) {
    out <- c(out, "", details(plural(nrow(skipped), "skipped test"), table_lines(skipped), open = no_tests || on_cran_skip))
  }
  if (length(silent) > 0) {
    out <- c(
      out,
      "",
      details(
        sprintf("%d file%s where no test ran", length(silent), if (length(silent) == 1) "" else "s"),
        sprintf("- `%s`", silent),
        open = no_tests
      )
    )
  }

  # The slowest files, and those much slower than on the default branch: the table opens when there are some, and
  # is left out when every file is quick and none got slower.
  slowest <- utils::head(timings[order(-timings$seconds), ], 5)
  timing_body <- c("| File | Time |", "| :--- | ---: |", sprintf("| `%s` | %s |", slowest$file, duration(slowest$seconds)))
  if (!identical(Sys.getenv("BASELINE_FOUND"), "true") && identical(Sys.getenv("GITHUB_EVENT_NAME"), "pull_request")) {
    timing_body <- c(timing_body, "", "_No test times from the default branch to compare with._")
  }
  if (length(slower_note$body) > 0) timing_body <- c(timing_body, "", slower_note$body)
  if (slower_note$count > 0 || (nrow(timings) > 0 && max(timings$seconds) >= table_seconds)) {
    out <- c(
      out,
      "",
      details(
        sprintf("Slowest test files, %s (%d files add up to %s; test processes: %s)", label, nrow(timings), duration(sum(timings$seconds)), Sys.getenv("TEST_PROCESSES")),
        timing_body,
        open = slower_note$count > 0
      )
    )
  }
  writeLines(out, Sys.getenv("OUT"))
}
