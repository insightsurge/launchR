test_that("the demo page's button says hello in a browser", {
  skip_without_chrome()

  page <- system.file("www", "demo.html", package = "{{package}}")
  # A file URL has three slashes, and a Windows path (C:/...) goes after them: file:///C:/...
  url <- utils::URLencode(paste0("file:///", sub("^/", "", normalizePath(page, winslash = "/"))))
  session <- local_chrome_session()
  session$go_to(url)

  wait_page(session, "document.readyState === 'complete' && document.querySelector('#hello') !== null")
  expect_null(page_try(session, "document.querySelector('#hello').click()")$problem)
  wait_page(session, "document.querySelector('#hello').textContent === 'Hello!'")
  expect_identical(page_try(session, "document.querySelector('#hello').textContent")$value, "Hello!")
})
