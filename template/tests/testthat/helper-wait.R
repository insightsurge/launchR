# Generic browser waits shared across browser tests. Nothing in this file runs Chrome or calls chromote at load time.

# The ChromoteSession behind a chromote session, a shinytest2 AppDriver, or a wrapper list holding $session.
page_session <- function(page) {
  if (inherits(page, "AppDriver")) {
    return(page$get_chromote_session())
  }
  if (inherits(page, "ChromoteSession")) {
    return(page)
  }
  if (is.list(page) && inherits(page$session, "ChromoteSession")) {
    return(page$session)
  }
  stop("`page` must be a ChromoteSession, an AppDriver, or a list with a `session` ChromoteSession.", call. = FALSE)
}

# Wait limit in seconds for browser waits (override with options(test.browser_wait = ...)).
browser_wait <- function() {
  default <- if (exists("browser_timeout", inherits = TRUE)) browser_timeout / 1000 else 30
  getOption("test.browser_wait", default)
}

# Poll `check()` every `poll` seconds until it returns TRUE on `holds` polls in a row, or FALSE when `seconds` pass.
wait_polls <- function(check, seconds = browser_wait(), poll = 0.05, holds = 2L) {
  stopifnot(
    is.function(check),
    is.numeric(seconds),
    length(seconds) == 1L,
    !is.na(seconds),
    is.finite(seconds),
    seconds >= 0,
    is.numeric(poll),
    length(poll) == 1L,
    !is.na(poll),
    is.finite(poll),
    poll >= 0,
    is.numeric(holds),
    length(holds) == 1L,
    !is.na(holds),
    is.finite(holds),
    holds >= 1L,
    holds %% 1 == 0
  )
  holds <- as.integer(holds)
  deadline <- Sys.time() + seconds
  run <- 0L
  repeat {
    run <- if (isTRUE(check())) run + 1L else 0L
    if (run >= holds) {
      return(TRUE)
    }
    if (Sys.time() >= deadline) {
      return(FALSE)
    }
    Sys.sleep(poll)
  }
}

# Evaluate `js` in `page` and return list(value = ..., problem = ...) without throwing on page or script errors.
page_try <- function(page, js, seconds = browser_wait()) {
  session <- page_session(page)
  stopifnot(is.character(js), length(js) == 1L, !is.na(js), nzchar(js))
  reply <- tryCatch(
    session$Runtime$evaluate(js, awaitPromise = TRUE, returnByValue = TRUE, timeout_ = seconds),
    error = function(e) e
  )
  if (inherits(reply, "error")) {
    return(list(value = NULL, problem = paste("the page did not answer:", conditionMessage(reply))))
  }
  if (!is.null(reply$exceptionDetails)) {
    thrown <- reply$exceptionDetails$exception$description
    if (is.null(thrown)) {
      thrown <- reply$exceptionDetails$text
    }
    return(list(value = NULL, problem = paste("the script threw:", thrown)))
  }
  list(value = reply$result$value, problem = NULL)
}

# Wait until the JavaScript expression `js` is truthy in `page` on `holds` polls in a row, or fail naming `js`.
wait_page <- function(page, js, seconds = browser_wait(), holds = 2L) {
  page_session(page)
  stopifnot(is.character(js), length(js) == 1L, !is.na(js), nzchar(js))
  problem <- NULL
  ok <- wait_polls(
    function() {
      reply <- page_try(page, sprintf("!!(%s)", js), seconds)
      problem <<- reply$problem
      isTRUE(reply$value)
    },
    seconds = seconds,
    holds = holds
  )
  if (!ok) {
    msg <- sprintf("The page never showed this on %d polls in a row within %s s: %s", holds, format(seconds), js)
    if (!is.null(problem)) {
      msg <- paste0(msg, "\n", problem)
    }
    stop(msg, call. = FALSE)
  }
  invisible(page)
}
