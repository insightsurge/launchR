# Tests for the command line, in base R. Run from anywhere:  Rscript tests/cli-tests.R
# The GitHub parts run against tests/fake-gh/gh, so nothing leaves this computer and no repository is touched.
here <- if (exists("test_dir")) test_dir else dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1])))
kit_root <- dirname(here)
for (file in list.files(file.path(kit_root, "cli", "R"), pattern = "[.]R$", full.names = TRUE)) sys.source(file, envir = globalenv())
options(kit.root = kit_root, kit.pause = 0, kit.retry_wait = 0)

# Quiet by default: failures and the totals. `--verbose` prints a line per check and each section's title.
verbose <- "--verbose" %in% commandArgs(trailingOnly = TRUE)
failures <- character()
checks_run <- 0L
expect <- function(ok, label) {
  ok <- isTRUE(ok)
  checks_run <<- checks_run + 1L
  if (verbose || !ok) cat(if (ok) "  ok    " else "  FAIL  ", label, "\n", sep = "")
  if (!ok) failures <<- c(failures, label)
}
section <- function(title) if (verbose) cat("\n", title, "\n", sep = "")
# Runs code, keeping what it prints and the messages it sends.
quiet <- function(code) {
  messages <- character()
  value <- NULL
  out <- capture.output(value <- withCallingHandlers(code, message = function(m) {
    messages <<- c(messages, conditionMessage(m))
    invokeRestart("muffleMessage")
  }))
  list(value = value, out = c(out, messages))
}

rscript <- file.path(R.home("bin"), "Rscript")
work <- tempfile("kit-tests")
dir.create(work)
on.exit(unlink(work, recursive = TRUE), add = TRUE)
home <- file.path(work, "home")
dir.create(home)
writeLines(c("[user]", "  name = Test Person", "  email = test@example.com"), file.path(home, ".gitconfig"))
Sys.setenv(HOME = home, GIT_CONFIG_GLOBAL = file.path(home, ".gitconfig"), GH_REPO = "", GITHUB_REPOSITORY = "", GH_TOKEN = "", GITHUB_TOKEN = "")
old_path <- Sys.getenv("PATH")

new_package <- function(name = "samplepkg", ..., git = FALSE) {
  out <- file.path(work, paste0(name, "-", length(list.files(work))))
  args <- c(name, "--yes", "--title", "Sample Tools", "--author", "Asha Rao", "--email", "a@example.com",
    "--owner", "sample-org", "--preset", "everything", "--path", out, if (!git) "--no-git", ...)
  status <- quiet(cmd_new(args))$value
  stopifnot(status == 0L)
  out
}

# A fake GitHub: returns its folder. Settings and CI answers are canned the way gh would print them.
fake_github <- function(visibility = "PRIVATE", settings_ok = TRUE, token_visible = TRUE) {
  dir <- tempfile("fake-github", work)
  dir.create(file.path(dir, "api"), recursive = TRUE)
  writeLines(paste("sample-org/samplepkg", visibility, "main"), file.path(dir, "repo.txt"))
  writeLines(character(), file.path(dir, "issues.txt"))
  writeLines(character(), file.path(dir, "labels.txt"))
  writeLines(character(), file.path(dir, "subs.txt"))
  repo <- list(
    name = "samplepkg", description = "Sample", topics = list("r"),
    allow_squash_merge = TRUE, allow_merge_commit = !settings_ok, allow_rebase_merge = FALSE, delete_branch_on_merge = TRUE,
    security_and_analysis = list(secret_scanning = list(status = "enabled"), secret_scanning_push_protection = list(status = "enabled"))
  )
  writeLines(sprintf(
    '{"name":"samplepkg","private":%s,"description":"Sample","topics":["r"],"allow_squash_merge":true,"allow_merge_commit":%s,"allow_rebase_merge":false,"delete_branch_on_merge":true,"security_and_analysis":{"secret_scanning":{"status":"enabled"},"secret_scanning_push_protection":{"status":"enabled"}}}',
    if (visibility == "PUBLIC") "false" else "true", if (settings_ok) "false" else "true"), file.path(dir, "api", "repo.json"))
  writeLines('{"approval_policy":"all_external_contributors"}', file.path(dir, "api", "actions_permissions_fork_pr_contributor_approval.json"))
  writeLines('{"enabled":false,"enforced_by_owner":false}', file.path(dir, "api", "immutable_releases.json"))
  writeLines('[{"tag_name":"v0.1.0"}]', file.path(dir, "api", "releases_per_page_1.json"))
  writeLines('{"tag_name":"v0.1.0","draft":false}', file.path(dir, "api", "releases_tags_v0_1_0.json"))
  if (token_visible) writeLines('{"default_workflow_permissions":"read"}', file.path(dir, "api", "actions_permissions_workflow.json"))
  writeLines('[{"type":"deletion"},{"type":"non_fast_forward"}]', file.path(dir, "api", "rules_branches_main.json"))
  writeLines('{"total_count":1,"check_runs":[{"status":"completed","conclusion":"success"}]}', file.path(dir, "api", "commits_main_check_runs_per_page_100.json"))
  writeLines('{"enabled":true}', file.path(dir, "api", "private_vulnerability_reporting.json"))
  writeLines('{"html_url":"https://sample-org.github.io/samplepkg/","build_type":"workflow"}', file.path(dir, "api", "pages.json"))
  dir
}

use_fake <- function(dir) {
  Sys.setenv(PATH = paste(file.path(here, "fake-gh"), old_path, sep = .Platform$path.sep), FAKE_GH_DIR = dir, FAKE_GH_SIGNED_OUT = "", FAKE_GH_RATE_LIMIT = "")
}
log_lines <- function(dir) if (file.exists(file.path(dir, "log.txt"))) readLines(file.path(dir, "log.txt")) else character()
writes <- function(lines) lines[grepl("^(issue (create|edit|close)|label (create|delete)|api -X POST)", lines)]
issues <- function(dir) readLines(file.path(dir, "issues.txt"))
body <- function(dir, n) readLines(file.path(dir, sprintf("body-%d.md", n)))

run_github <- function(package, dir, ..., http = function(url) 404L) invisible(run_github_(package, dir, ..., http = http))
run_github_ <- function(package, dir, ..., http = function(url) 404L) {
  use_fake(dir)
  options(kit.http = http)
  old <- setwd(package)
  on.exit(setwd(old), add = TRUE)
  quiet(cmd_github(c(...)))
}

# --- Small functions ---------------------------------------------------------------------------------------------
section("Names, quoting, line endings")
expect(check_package_name("a") != "", "one-letter names are refused")
expect(check_package_name("9abc") != "", "names must start with a letter")
expect(check_package_name("abc.") != "", "names can't end in a dot")
expect(check_package_name("a-b") != "", "dashes are refused")
expect(check_package_name("My.pkg2") == "", "letters, digits and dots are accepted")
expect(quote_arg("a b", windows = FALSE) == "'a b'", "sh quoting wraps in single quotes")
expect(quote_arg("a b", windows = TRUE) == "\"a b\"", "cmd quoting wraps in double quotes")
expect(grepl("\\\"", quote_arg("say \"hi\"", windows = TRUE), fixed = TRUE), "cmd quoting escapes double quotes for gh")
crlf <- tempfile()
writeBin(charToRaw("one\r\ntwo\r\n"), crlf)
expect(read_text(crlf) == "one\ntwo\n", "text with Windows line endings is read as \\n")
expect(all(c("id", "stage", "kind", "needs", "link", "pick", "parent", "optional") %in% names(read_list("checklists.tsv"))), "checklists.tsv has its columns")
rows <- read_list("checklists.tsv")
expect(!anyDuplicated(rows$id), "every checklist row has its own id")
kit_versions <- c(
  settings = kit_setting("kit_version"),
  description = sub("^Version: *", "", grep("^Version:", readLines(file.path(kit_root, "cli", "DESCRIPTION")), value = TRUE)),
  setup = sub('^.*version <- "([^"]*)".*$', "\\1", grep('^ *version <- "', readLines(file.path(kit_root, "cli", "github-setup.R")), value = TRUE)[1])
)
expect(length(unique(kit_versions)) == 1, paste("the version is the same in settings.tsv, cli/DESCRIPTION and github-setup.R:", toString(kit_versions)))
expect(all(rows$kind %in% c("file", "placeholder", "contains", "setting", "ci", "site", "cran", "description", "group", "manual", "platforms")), "only the decided check kinds are used")
expect(all(nzchar(rows$id[rows$kind == "setting"]) & nzchar(rows$link[rows$kind == "setting"]) & nzchar(rows$pick[rows$kind == "setting"])), "every settings box has a link and a value to pick")

# --- cmd_new ------------------------------------------------------------------------------------------------------
section("Template files are in git")
# A file the lists name but git doesn't track is missing from a clean checkout, so the site's zip can't be built there
# (a .gitignore inside template/ can hide one, as it did .Renviron).
listed <- file.path("template", read_list("files.tsv")$path)
tracked <- system2("git", c("-C", quote_arg(kit_root), "ls-files", "--", "template"), stdout = TRUE)
expect(all(listed %in% tracked), paste("every template file in files.tsv is in git:", toString(setdiff(listed, tracked))))

section("The Customise lists agree")
forms <- read_list("forms.tsv")
files <- read_list("files.tsv")
expect(all(file.path(".github", "ISSUE_TEMPLATE", forms$file) %in% files$path), "every form in forms.tsv is in files.tsv")
expect(all(paste0("form_", forms$key) %in% files$needs), "files.tsv includes each form only when it is chosen")
expect(all(forms$label %in% read_list("labels.tsv")$name), "every form's label is in labels.tsv")
expect(all(forms$part %in% read_list("parts.tsv")$part), "every form's part is a part")
checks <- read_list("checks.tsv")$key
needs <- unlist(strsplit(read_list("badges.tsv")$needs, ",", fixed = TRUE))
expect(all(needs %in% c("owner", "cran", checks)), "every badge need is owner, cran or a check")

section("The checklist lists agree")
stages <- read_list("stages.tsv")
expect(all(rows$stage %in% stages$stage), "every box belongs to a stage in stages.tsv")
expect(all(setdiff(stages$stage, kit_setting("qc_stage")) %in% rows$stage), "every stage but QC has boxes")
expect(!kit_setting("qc_stage") %in% rows$stage && kit_setting("qc_stage") %in% stages$stage, "QC is a choice in stages.tsv with no list of its own")
expect(setequal(rows$release, c("any", "cran", "qc")) && all(rows$stage[rows$release == "qc"] == "Next release"), "release is any, cran or qc, and the QC boxes are sections of Next release")
expect(all(rows$optional %in% c("", "yes")), "optional is empty or yes")
plan_keys <- unlist(strsplit(read_list("plans.tsv")$checklists, ",", fixed = TRUE))
expect(all(plan_keys %in% stages$key), "every plan starts only with stages in stages.tsv")
expect(all(vapply(strsplit(read_list("plans.tsv")$checklists, ",", fixed = TRUE), function(keys) all(c("set-up", "next-release") %in% keys), TRUE)), "every plan starts with Set up and Next release")
children <- rows[nzchar(rows$parent), , drop = FALSE]
parent_at <- match(children$parent, rows$id)
child_at <- match(children$id, rows$id)
expect(!anyNA(parent_at), "every parent named in the list exists")
expect(all(parent_at < child_at), "a parent comes earlier in the file than its sub-boxes")
expect(all(rows$stage[parent_at] == children$stage & rows$section[parent_at] == children$section), "a parent is in the same stage and section as its sub-boxes")
expect(!any(nzchar(rows$parent[parent_at])), "nesting is one level: a parent has no parent of its own")
expect(all(rows$kind[rows$id %in% children$parent] %in% c("group", "manual", "site")), "a parent is a group, a manual box or the website box")
expect(all(vapply(rows$id[rows$kind == "group"], function(id) any(rows$parent == id), TRUE)), "a group box has sub-boxes")
expect(all(rows$optional[rows$id %in% children$id[rows$kind[match(children$parent, rows$id)] == "group"]] == ""), "a sub-box of a group is not optional, since the group waits for every one")
expect(identical(rows$target[rows$id == "email"], paste0("DESCRIPTION|", kit_setting("placeholder_email"))), "the email box checks the placeholder email in settings.tsv")

section("launchr.R new")
expect(quiet(cmd_new(character()))$value == 1L, "new without a name fails")
expect(quiet(cmd_new("1bad"))$value == 1L, "new with a bad name fails")
steps <- quiet(cmd_new(c("stepspkg", "--yes", "--owner", "sample-org", "--plan", "c", "--path", file.path(work, "stepspkg"), "--no-git")))
expect(any(grepl("usethis::use_github(organisation = \"sample-org\", private = TRUE)", steps$out, fixed = TRUE)) && any(grepl("pak::local_install_dev_deps()", steps$out, fixed = TRUE)) && any(grepl("Set up this repository", steps$out, fixed = TRUE)) &&
  any(grepl("install.packages(c(\"devtools\", \"gitcreds\", \"pak\"))", steps$out, fixed = TRUE)) && any(grepl("gitcreds::gitcreds_set()", steps$out, fixed = TRUE)) && any(grepl("Only show what would change", steps$out, fixed = TRUE)),
  "new prints the next steps, with the organisation line and the plan's visibility")
expect(!any(grepl("^Next:", quiet(cmd_new(c("stepspkg", "--yes", "--path", file.path(work, "stepspkg2"))))$out)), "no next steps when new failed")
expect(any(grepl("usethis::use_git()", steps$out, fixed = TRUE)), "with --no-git the next steps start with use_git()")
pkg <- new_package()
expect(file.exists(file.path(pkg, "DESCRIPTION")) && file.exists(file.path(pkg, ".github", "workflows", "github-setup.yaml")), "new writes the package, hidden folders included")
expect(!grepl("\r", read_text(file.path(pkg, "DESCRIPTION")), fixed = TRUE), "generated files use \\n line endings")
made <- list.files(pkg, recursive = TRUE, all.files = TRUE)
expect(!any(grepl("template-LICENSE", made)) && !("template-LICENSE" %in% read_list("files.tsv")$path), "the template's own licence never reaches a generated package")
expect(!any(grepl("Zero-Clause", vapply(file.path(pkg, made), read_text, ""), fixed = TRUE)), "no generated file carries the template's licence text")
expect(quiet(cmd_new(c("samplepkg", "--yes", "--path", pkg, "--no-git")))$value == 1L, "new refuses a folder that already has files")
git_pkg <- new_package("gitpkg", git = TRUE)
expect(!any(grepl("usethis::use_git()", quiet(cmd_new(c("nextpkg", "--yes", "--owner", "sample-org", "--path", file.path(work, "nextpkg"))))$out, fixed = TRUE)), "after a first commit the next steps skip use_git()")
expect(dir.exists(file.path(git_pkg, ".git")), "new makes the first commit when git is there")
expect(identical(system2("git", c("-C", quote_arg(git_pkg), "log", "-1", "--format=%an"), stdout = TRUE), "Test Person"), "the first commit is under the person's own git name")
expect(!grepl("Co-authored", paste(system2("git", c("-C", quote_arg(git_pkg), "log", "-1", "--format=%B"), stdout = TRUE), collapse = "\n"), ignore.case = TRUE), "the first commit has no trailer")
writeLines(c("[user]", "  name = Claude", "  email = x@example.com"), file.path(home, ".gitconfig-ai"))
Sys.setenv(GIT_CONFIG_GLOBAL = file.path(home, ".gitconfig-ai"))
ai <- quiet(new_package("aipkg", git = TRUE))
expect(dir.exists(file.path(work, list.files(work, pattern = "^aipkg"), ".git")), "new makes the first commit whatever the git name is")
Sys.setenv(GIT_CONFIG_GLOBAL = file.path(home, ".gitconfig"))
Sys.setenv(PATH = "/nonexistent")
nogit <- quiet(cmd_new(c("nogitpkg", "--yes", "--owner", "sample-org", "--path", file.path(work, "nogitpkg"))))
Sys.setenv(PATH = old_path)
expect(any(grepl("git isn't installed", nogit$out)), "new says so when git is absent")
expect(file.exists(file.path(work, "nogitpkg", "DESCRIPTION")) && nogit$value == 0L, "package files exist even when git is absent")
noowner <- quiet(cmd_new(c("noownerpkg", "--yes", "--no-git", "--path", file.path(work, "noownerpkg"))))
expect(noowner$value == 1L && !dir.exists(file.path(work, "noownerpkg")), "new --yes needs --owner")
expect(nzchar(check_owner("https://github.com/sample-org")) && !nzchar(check_owner("sample-org")), "a link isn't a GitHub name")
nopath <- quiet(kit_main(c("new", "nopathpkg", "--yes", "--owner", "sample-org", "--no-git", "--path")))
expect(nopath$value == 1L && any(grepl("--path needs a value", nopath$out)) && !dir.exists("NA"), "a flag without a value stops with a message")
badtitle <- quiet(cmd_new(c("quotepkg", "--yes", "--owner", "sample-org", "--title", 'Say "hi"', "--no-git", "--path", file.path(work, "quotepkg"))))
expect(badtitle$value == 1L && !dir.exists(file.path(work, "quotepkg")), "a title R can't hold is refused")
badpreset <- quiet(cmd_new(c("presetpkg", "--yes", "--owner", "sample-org", "--preset", "bogus", "--no-git", "--path", file.path(work, "presetpkg"))))
expect(badpreset$value == 1L && any(grepl("--preset is one of", badpreset$out)), "an unknown preset is named, not a stack trace")
plan_d <- new_package("plandpkg", "--plan", "d")
expect(!file.exists(file.path(plan_d, ".github", "workflows", "r-cmd-check-extended.yaml")) &&
  any(grepl("target: internal", readLines(file.path(plan_d, "DESCRIPTION")))), "plan d is private and internal, without r-cmd-check-extended")
min_r <- new_package("minrpkg", "--min-r", "4.3")
expect(any(grepl("R (>= 4.3.0)", readLines(file.path(min_r, "DESCRIPTION")), fixed = TRUE)), "the minimum R version reaches DESCRIPTION")
min_r_flows <- unlist(lapply(list.files(file.path(min_r, ".github", "workflows"), "[.]yaml$", full.names = TRUE), readLines))
expect(!any(grepl("^ *platforms:.*/4[.]1", min_r_flows)) && any(grepl("platforms: ubuntu/release, ubuntu/4.3", min_r_flows, fixed = TRUE)),
  "no check runs on an R older than the oldest R chosen")
private_min_r <- new_package("privminrpkg", "--plan", "c", "--min-r", "4.4")
expect(any(grepl("platforms: ubuntu/release, ubuntu/oldrel-1, ubuntu/4.4", readLines(file.path(private_min_r, ".github", "workflows", "r-cmd-check.yaml")), fixed = TRUE)),
  "a private package checks its oldest R on Linux, as the site does")
described <- read.dcf(file.path(new_package("descpkg", "--description", "Builds  tables for reports"), "DESCRIPTION"))
expect(identical(unname(described[1, "Description"]), "Builds tables for reports."), "--description fills DESCRIPTION's Description, ending in a full stop")
plain_description <- read.dcf(file.path(new_package("plaindescpkg"), "DESCRIPTION"))
expect(identical(unname(plain_description[1, "Description"]), "Sample Tools."), "without --description, Description repeats the title")
expect(nzchar(check_description("This package builds tables.", "descpkg")) && nzchar(check_description("descpkg builds tables.", "descpkg")) &&
  nzchar(check_description('Say "hi".')) && !nzchar(check_description("")) && !nzchar(check_description("Builds tables.", "descpkg")),
  "a description that starts with the name or \"This package\", or holds quotes, is refused; an empty one is fine")
expect(nzchar(check_description("A package for clinical tables.")) && nzchar(check_description("The package builds tables.")) &&
  nzchar(check_description("builds tables for reports.")) && !nzchar(check_description("'Shiny' apps for tables.")),
  "a description R CMD check --as-cran would note (A/The package, a lower-case start) is refused")
expect(nzchar(check_min_r("4.4.1")) && nzchar(check_min_r("4.10")) && nzchar(check_min_r("4.0")) && !nzchar(check_min_r("4.4")), "the oldest R is x.y, one digit each, from 4.1 on")
owned <- read.dcf(file.path(new_package("ownedpkg"), "DESCRIPTION"))
expect(identical(unname(owned[1, "BugReports"]), "https://github.com/sample-org/ownedpkg/issues"), "DESCRIPTION has BugReports from the start")
expect(nzchar(check_package_name("stats")) && nzchar(check_package_name(strrep("a", 61))), "a base R name or a very long name is refused")
digits <- readLines(file.path(new_package("demo2pkg"), "inst", "WORDLIST"))
expect(identical(digits, c("CMD", "CRAN", "Codecov", "Lifecycle", "demo2pkg", "demo", "pkg", "launchR")), "a name with a digit puts its parts in the word list")
lint_caller <- readLines(file.path(work, "nogitpkg", ".github", "workflows", "lint.yaml"))
expect(any(grepl("branches: [main, master]", lint_caller, fixed = TRUE)), "the checks run for main and master")

# --- Checklist text -----------------------------------------------------------------------------------------------
section("Checklist merging (no network)")
ctx <- list(connected = FALSE, repo = "sample-org/samplepkg", owner = "sample-org", branch = "main", package = "samplepkg", public = FALSE, internal = FALSE)
old <- setwd(pkg)
options(kit.http = function(url) NA_integer_)
first <- checklist_lines("Set up", ctx)
text <- paste(first$lines, collapse = "\n")
expect(grepl("  - [x] Licence <!-- launchr:licence -->", text, fixed = TRUE), "a file that exists is ticked, and a sub-box is indented by two spaces")
expect(grepl("  - [ ] `R/say_hello.R` is gone or no longer has `say_hello()`; its tests and help page go too", text, fixed = TRUE), "an unchanged placeholder stays unticked")
expect(grepl("- [ ] The example is replaced with your own code <!-- launchr:own-code -->", text, fixed = TRUE), "a group with an unticked sub-box is unticked")
expect(grepl("- [x] Repository files are in place <!-- launchr:repo-files -->", text, fixed = TRUE), "a group whose sub-boxes are all ticked is ticked")
expect(which(grepl("launchr:own-code", first$lines)) + 1L == which(grepl("launchr:example ", first$lines, fixed = TRUE)) &&
  which(grepl("launchr:example-readme", first$lines)) == which(grepl("launchr:example ", first$lines, fixed = TRUE)) + 1L, "sub-boxes follow their parent, in the list's order")
expect(grepl("[Settings, General](https://github.com/sample-org/samplepkg/settings)", text, fixed = TRUE), "settings boxes link to the right page")
expect(grepl("untick Allow merge commits", text, fixed = TRUE), "settings boxes say the value to pick")
expect(grepl("launchr:date", text, fixed = TRUE), "the date line is there")
# a person ticks a judgement box, adds a line of their own, and a file goes missing
edited <- sub("- [ ] The name isn't taken", "- [x] The name isn't taken", first$lines, fixed = TRUE)
edited <- append(edited, "- [ ] My own extra step", after = which(startsWith(edited, "### Your package")) + 2L)
invisible(file.rename("LICENSE", "LICENSE.bak"))
second <- checklist_lines("Set up", ctx, paste(edited, collapse = "\n"))
invisible(file.rename("LICENSE.bak", "LICENSE"))
expect(identical(second$unticked, c("Licence", "Repository files are in place")), "a file that went missing is unticked and named, and so is its group")
expect(any(grepl("Unticked because they stopped being true: Licence; Repository files are in place", second$lines)), "the unticked boxes are named in the issue")
expect(any(grepl("  - [ ] Licence <!-- launchr:licence -->", second$lines, fixed = TRUE)) && any(grepl("^- \\[ \\] Repository files are in place", second$lines)), "the sub-box keeps its indentation and the group is unticked")
expect(any(grepl("- [x] The name isn't taken", second$lines, fixed = TRUE)), "a judgement box a person ticked stays ticked")
expect("- [ ] My own extra step" %in% second$lines, "a line the kit didn't write is left alone")
third <- checklist_lines("Set up", ctx, paste(second$lines, collapse = "\n"))
expect(identical(third$lines, checklist_lines("Set up", ctx, paste(third$lines, collapse = "\n"))$lines), "running again changes nothing")
expect(any(grepl("- [x] Licence", third$lines, fixed = TRUE)) && any(grepl("^- \\[x\\] Repository files are in place", third$lines)) && identical(third$ticked, c("Licence", "Repository files are in place")), "the file back in place ticks the box and its group again")
# a box that can't be checked (no access) keeps its tick
manual <- sub("- [ ] Squash merge", "- [x] Squash merge", first$lines, fixed = TRUE)
kept <- checklist_lines("Set up", ctx, paste(manual, collapse = "\n"))
expect(any(grepl("^- \\[x\\] Squash merge only", kept$lines)), "a box the kit can't read is left as it is")
# a new row in the kit's list is added to its section, and a new sub-box under its parent
short <- first$lines[!grepl("launchr:name-free", first$lines, fixed = TRUE)]
added <- checklist_lines("Set up", ctx, paste(short, collapse = "\n"))
expect(any(grepl("launchr:name-free", added$lines, fixed = TRUE)) && which(grepl("launchr:name-free", added$lines, fixed = TRUE)) < which(startsWith(added$lines, "### CI")), "a box new to the list is added inside its section")
no_contributing <- first$lines[!grepl("launchr:contributing", first$lines, fixed = TRUE)]
added_child <- checklist_lines("Set up", ctx, paste(no_contributing, collapse = "\n"))
expect(which(grepl("launchr:contributing", added_child$lines, fixed = TRUE)) == which(grepl("launchr:licence", added_child$lines, fixed = TRUE)) + 1L && startsWith(added_child$lines[grepl("launchr:contributing", added_child$lines, fixed = TRUE)], "  - [x]"),
  "a sub-box new to the list goes under its parent, indented")
# a deleted example file counts as the placeholder gone
invisible(file.rename("R/say_hello.R", "R/say_hello.R.bak"))
expect(identical(tick_state(list(kind = "placeholder", target = "R/say_hello.R|say_hello"), ctx), TRUE), "a deleted example file ticks the example box")
invisible(file.rename("R/say_hello.R.bak", "R/say_hello.R"))
expect(identical(tick_state(list(kind = "placeholder", target = "R/say_hello.R|say_hello"), ctx), FALSE), "an example file that still has the example leaves its box unticked")
expect(identical(tick_state(list(kind = "placeholder", target = "no-such-file.R|x"), ctx), TRUE), "a placeholder in a file that does not exist is gone")
# contains: the text has to be in the file
contains_row <- list(kind = "contains", target = "README.md|say_hello(")
expect(identical(tick_state(contains_row, ctx), TRUE) && identical(tick_state(list(kind = "contains", target = "README.md|install.packages(\"{package}\")"), ctx), FALSE), "contains ticks when the text is in the file")
expect(identical(tick_state(list(kind = "contains", target = "no-such-file.md|x"), ctx), FALSE), "contains is unticked when the file does not exist")
expect(identical(tick_state(list(kind = "contains", target = "README.md|{package}"), ctx), TRUE), "contains fills in {package}")
# {version} is DESCRIPTION's version
expect(identical(fill_in("repos/{repo}/releases/tags/v{version}", c(ctx, list(version = "1.2.3"))), "repos/sample-org/samplepkg/releases/tags/v1.2.3"), "{version} is filled in")
expect(identical(fill_in("v{version}", c(ctx, list(version = NA_character_))), "v{version}"), "a missing version leaves {version} as it is")
# optional boxes don't hold the list open; a box with no marker (someone else's) does
whole <- checklist_lines("After public", ctx)
rows_public <- stage_rows("After public", ctx)
is_optional <- grepl(paste0("launchr:(", paste(rows_public$id[rows_public$optional == "yes"], collapse = "|"), ") "), whole$lines)
required_ticked <- ifelse(is_box(whole$lines) & !is_optional, sub("[ ]", "[x]", whole$lines, fixed = TRUE), whole$lines)
expect(sum(is_optional) >= 3L && unticked_required(required_ticked, rows_public) == 0L, "a list with only its optional boxes unticked has nothing left to wait for")
expect(unticked_required(c(required_ticked, "- [ ] someone else's box"), rows_public) == 1L, "a box with no marker is not optional")
expect(unticked_required(whole$lines, rows_public) == sum(is_box(whole$lines) & !is_optional & !is_ticked(whole$lines)), "the boxes still to tick leave out the optional ones")
# the Description box is ticked only once Description says more than the Title
desc_row <- list(kind = "description", target = "DESCRIPTION")
expect(identical(tick_state(desc_row, ctx), FALSE), "a Description that repeats the Title leaves its box unticked")
dcf <- read.dcf("DESCRIPTION")
dcf[1, "Description"] <- "Builds tables for clinical reports from analysis datasets."
write.dcf(dcf, "DESCRIPTION")
expect(identical(tick_state(desc_row, ctx), TRUE), "a written Description ticks its box")
# the platforms box ticks itself once the caller lists a Windows and a Mac system
plat <- tempfile(); dir.create(file.path(plat, ".github", "workflows"), recursive = TRUE)
plat_file <- file.path(plat, ".github", "workflows", "r-cmd-check.yaml")
plat_row <- list(kind = "platforms", target = plat_file)
expect(is.na(tick_state(plat_row, list(connected = FALSE))), "platforms: no file leaves the box alone")
writeLines(c("with:", "  platforms: ubuntu/release"), plat_file)
expect(identical(tick_state(plat_row, list(connected = FALSE)), FALSE), "platforms: Linux only is not ticked")
writeLines(c("with:", "  platforms: ubuntu/release, macos/release, windows/release"), plat_file)
expect(identical(tick_state(plat_row, list(connected = FALSE)), TRUE), "platforms: Windows and Mac tick the box")
writeLines(c("with:", "  platforms: >-", "    ubuntu/release", "    macos/release,", "    windows/4.1", "  timeout-minutes: 0"), plat_file)
expect(identical(tick_state(plat_row, list(connected = FALSE)), TRUE), "platforms: a multi-line value ticks")
writeLines(c("with:", "  platforms: ubuntu/release  # later: macos/release, windows/release"), plat_file)
expect(identical(tick_state(plat_row, list(connected = FALSE)), FALSE), "platforms: a comment does not tick")
# the website box only appears when the package has a website
expect(!any(grepl("launchr:site", checklist_lines("After public", ctx)$lines, fixed = TRUE)) == !file.exists("_pkgdown.yml"), "website boxes appear only with a website")
# the .Rbuildignore box ticks when ^\.launchr$ is present, unticks when missing, and is omitted without CI
expect(any(grepl("^- \\[x\\] `\\^\\\\.launchr\\$` in `\\.Rbuildignore`", checklist_lines("Set up", ctx)$lines)), "Set up ticks ^\\.launchr$ in .Rbuildignore when present")
rbi_bak <- read_text(".Rbuildignore")
write_text(sub("\\^\\\\\\.launchr\\$\n", "", rbi_bak), ".Rbuildignore")
expect(any(grepl("^- \\[ \\] `\\^\\\\.launchr\\$` in `\\.Rbuildignore`", checklist_lines("Set up", ctx)$lines)), "Set up unticks ^\\.launchr$ when missing from .Rbuildignore")
write_text(rbi_bak, ".Rbuildignore")
setwd(old)

section("Which checklists open")
expect(identical(open_stages(modifyList(ctx, list(public = FALSE))), c("Set up", "Before public", "Before CRAN")), "private: Set up, Before public and Before CRAN")
expect(identical(open_stages(modifyList(ctx, list(public = TRUE))), c("Set up", "After public", "Before CRAN")), "public: Set up, After public and Before CRAN")
expect(identical(open_stages(ctx, on_cran = TRUE), c("Set up", "After acceptance", "Next release")), "on CRAN: Set up, After acceptance and Next release")
expect(identical(open_stages(modifyList(ctx, list(internal = TRUE))), c("Set up", "Before public", "Next release")), "an internal package gets no CRAN checklists, and its Next release opens at once")
expect(identical(open_stages(modifyList(ctx, list(internal = TRUE, public = TRUE))), c("Set up", "After public", "Next release")), "a public internal package gets Set up, After public and Next release")
expect(identical(open_stages(modifyList(ctx, list(public = TRUE, checklists = "Before CRAN"))), "Before CRAN"), "only the chosen checklists open")
expect(identical(open_stages(modifyList(ctx, list(public = TRUE, checklists = c("Set up", "After public")))), c("Set up", "After public")), "a package that did not choose Set up's neighbours gets just what it chose")
expect(identical(open_stages(modifyList(ctx, list(checklists = "none"))), character()), "none opens no checklist")
expect(identical(open_stages(modifyList(ctx, list(qc = TRUE, internal = TRUE, checklists = c("Set up", "Next release", "QC")))), c("Set up", "Next release")), "QC opens no list of its own: Set up and Next release")
expect(identical(open_stages(modifyList(ctx, list(qc = TRUE, internal = TRUE, public = TRUE, checklists = c("Set up", "Next release", "QC")))), c("Set up", "Next release")), "QC is offered to a public package too")
expect(identical(open_stages(modifyList(ctx, list(qc = TRUE, internal = TRUE))), c("Set up", "Next release")), "a package from before v0.0.18, with only the QC line, gets Set up and Next release")
old <- setwd(pkg)
next_rows <- stage_rows("Next release", modifyList(ctx, list(internal = FALSE)))
expect(!any(next_rows$release == "qc") && any(next_rows$release == "cran"), "Next release has no QC boxes unless the package chose QC")
expect(nrow(next_rows) == 16L, "Next release for a package going to CRAN has 16 boxes")
internal_next <- stage_rows("Next release", modifyList(ctx, list(internal = TRUE)))
expect(all(internal_next$release == "any") && nrow(internal_next) == 11L, "an internal package gets no CRAN boxes, 11 in Next release")
qc_next <- stage_rows("Next release", modifyList(ctx, list(internal = TRUE, qc = TRUE)))
expect(nrow(qc_next) == 11L + 16L && sum(qc_next$release == "qc") == 16L && "qc-imports" %in% qc_next$id, "QC adds its 16 boxes to Next release")
expect(setequal(qc_next$id[qc_next$parent != ""], c(next_rows$id[next_rows$parent != "" & next_rows$release == "any"], qc_next$id[qc_next$release == "qc" & qc_next$parent != ""])), "the sub-boxes come with their parents")
lone <- tempfile("lone"); dir.create(file.path(lone, ".github", "workflows"), recursive = TRUE)
writeLines("name: x", file.path(lone, ".github", "workflows", "r-cmd-check-extended.yaml"))
expect(nrow(stage_rows("Set up", ctx)) == 14L && nrow(stage_rows("Set up", modifyList(ctx, list(internal = TRUE)))) == 13L, "Set up has 14 boxes, 13 for a package not for CRAN")
cran_rows <- stage_rows("Before CRAN", ctx)
expect(all(c("win-builder-release", "check-cran", "tarball-size", "timing-limits") %in% cran_rows$id) &&
  cran_rows$parent[cran_rows$id == "timing-limits"] == "timing", "Before CRAN has win-builder release/oldrel, remote check, tarball size and timing sub-box")
after_rows <- stage_rows("After acceptance", ctx)
expect("runiverse-check" %in% after_rows$id && after_rows$optional[after_rows$id == "runiverse-check"] == "yes" &&
  grepl("x\\.y\\.z\\.9000", after_rows$text[after_rows$id == "dev-version"]), "After acceptance has x.y.z.9000 and optional R-universe check")
no_ci_pkg <- tempfile("noci"); dir.create(no_ci_pkg)
setwd(no_ci_pkg)
expect(!"launchr-rbuildignore" %in% stage_rows("Set up", ctx)$id, "the ^\\.launchr$ box is omitted when there is no .github/workflows")
setwd(lone)
expect(!any(c("platforms-all", "platforms", "platforms-extended") %in% stage_rows("After public", ctx)$id), "a sub-box whose parent is left out is left out too")
setwd(old)

# --- With the fake GitHub -----------------------------------------------------------------------------------------
section("First run against a fake GitHub")
pkg <- new_package("samplepkg", "--plan", "c") # private, as the fake GitHub is
fake <- fake_github()
dry <- run_github(pkg, fake, "--dry-run")
expect(dry$value == 0L && length(writes(log_lines(fake))) == 0L, "--dry-run changes nothing")
expect(any(grepl(paste("labels: create", nrow(read_list("labels.tsv"))), dry$out)), "the dry run counts the labels")
first_run <- run_github(pkg, fake, "--yes")
expect(first_run$value == 0L, "--yes exits 0")
expect(length(readLines(file.path(fake, "labels.txt"))) == nrow(read_list("labels.tsv")), "all labels exist")
some <- new_package("somelabels", "--forms", "bug", "--labels", "priority: high", "--plan", "c")
fake_some <- fake_github()
run_github(some, fake_some, "--yes")
expect(identical(sort(sub("[|].*", "", readLines(file.path(fake_some, "labels.txt")))), c("bug", "epic", "priority: high")),
  "a package made with some labels gets those, its forms' labels and epic, which the root issue uses")
expect(any(grepl("About this repository", issues(fake_some))), "with some labels, the root issue is created")
# A package made before epic was kept: its DESCRIPTION lists labels without epic. The root issue then has no label.
old <- new_package("oldlabels", "--forms", "bug", "--labels", "priority: high", "--plan", "c")
desc <- readLines(file.path(old, "DESCRIPTION"))
writeLines(sub("^Config/launchR/labels: .*$", "Config/launchR/labels: bug, priority: high", desc), file.path(old, "DESCRIPTION"))
fake_old <- fake_github()
run_github(old, fake_old, "--yes")
expect(any(grepl("About this repository", issues(fake_old))) && !any(grepl("^epic[|]", readLines(file.path(fake_old, "labels.txt")))),
  "a package whose labels leave out epic still gets its root issue, without the label")
expect(identical(sub("^[0-9]+\\|OPEN\\|", "", issues(fake)), c(root_title, "Checklist: Set up", "Checklist: Before public", "Checklist: Before CRAN")), "the root issue and three checklists are created")
checklist_creates <- log_lines(fake)[grepl("^issue create .*--title Checklist:", log_lines(fake))]
expect(length(checklist_creates) == 3L && all(grepl("--label chore", checklist_creates, fixed = TRUE)), "Checklist issues get the chore label when it is in the package's labels")
some_creates <- log_lines(fake_some)[grepl("^issue create .*--title Checklist:", log_lines(fake_some))]
expect(length(some_creates) == 3L && !any(grepl("--label", some_creates, fixed = TRUE)), "Checklist issues omit chore when the package chose only other labels")
with_chore <- new_package("withchore", "--forms", "bug", "--labels", "chore", "--plan", "c")
fake_chore <- fake_github()
run_github(with_chore, fake_chore, "--yes")
chore_creates <- log_lines(fake_chore)[grepl("^issue create .*--title Checklist:", log_lines(fake_chore))]
expect(length(chore_creates) == 3L && all(grepl("--label chore", chore_creates, fixed = TRUE)), "a package that chose chore gets chore on its Checklist issues")
expect(setequal(readLines(file.path(fake, "subs.txt")), c("2", "3", "4")), "all three checklists are sub-issues of the root")
expect(any(grepl("launchr:licence", body(fake, 2), fixed = TRUE)) && any(grepl("^  - \\[x\\] Licence", body(fake, 2))), "the checklist body has its ticked boxes, a sub-box indented")
expect(any(grepl("^- \\[x\\] Repository files are in place", body(fake, 2))) && any(grepl("^- \\[ \\] The example is replaced", body(fake, 2))), "a group is ticked when its sub-boxes are, and not before")
expect(any(grepl("^- \\[ \\] The repository is public", body(fake, 3))), "a private repository leaves The repository is public unticked")
expect(any(grepl("^- \\[x\\] Squash merge only", body(fake, 2))), "a GitHub setting that holds is ticked")
expect(any(grepl("^- \\[x\\] Workflow token set to read-only", body(fake, 2))), "the workflow token setting is read through gh api")
section("Second run")
before <- length(log_lines(fake))
second_run <- run_github(pkg, fake, "--yes")
expect(second_run$value == 0L && length(writes(log_lines(fake)[-seq_len(before)])) == 0L, "a second run writes nothing")
expect(length(issues(fake)) == 4L, "a second run makes no duplicates")
expect(any(grepl("is up to date", second_run$out)), "a second run says what is up to date")
section("Unticking and judgement boxes")
invisible(file.rename(file.path(pkg, "LICENSE"), file.path(pkg, "LICENSE.bak")))
mine <- sub("- [ ] The whole history", "- [x] The whole history", body(fake, 3), fixed = TRUE)
writeLines(mine, file.path(fake, "body-3.md"))
third_run <- run_github(pkg, fake, "--yes")
invisible(file.rename(file.path(pkg, "LICENSE.bak"), file.path(pkg, "LICENSE")))
expect(any(grepl("^  - \\[ \\] Licence <!--", body(fake, 2))) && any(grepl("^- \\[ \\] Repository files are in place", body(fake, 2))), "a missing file is unticked on GitHub, and so is its group")
expect(any(grepl("untick 2", third_run$out)), "the plan names what it will untick")
expect(any(grepl("^  - \\[x\\] The whole history", body(fake, 3))), "a judgement box ticked by a person is untouched")
expect(any(grepl("^- \\[ \\] Searched everything that turns public", body(fake, 3))), "its group waits for the other sub-boxes")
section("Labels that aren't launchR's")
fake_labels <- fake_github()
writeLines(c("question|d876e3|Further information is requested", "wontfix|ffffff|This will not be worked on"), file.path(fake_labels, "labels.txt"))
dry_remove <- run_github(pkg, fake_labels, "--dry-run", "--remove-other-labels")
expect(dry_remove$value == 0L && length(writes(log_lines(fake_labels))) == 0L && any(grepl("question, wontfix): remove them", dry_remove$out, fixed = TRUE)),
  "--dry-run --remove-other-labels names the labels and deletes nothing")
kept_run <- run_github(pkg, fake_labels, "--yes")
expect(any(grepl("other labels (question, wontfix): kept", kept_run$out, fixed = TRUE)) &&
  all(c("question", "wontfix") %in% sub("[|].*", "", readLines(file.path(fake_labels, "labels.txt")))), "GitHub's own labels are kept by default, and named")
removed_run <- run_github(pkg, fake_labels, "--yes", "--remove-other-labels")
left <- sub("[|].*", "", readLines(file.path(fake_labels, "labels.txt")))
expect(removed_run$value == 0L && !any(c("question", "wontfix") %in% left) && length(left) == nrow(read_list("labels.tsv")), "--remove-other-labels removes them and keeps all of launchR's")
writeLines(c(readLines(file.path(fake_labels, "labels.txt")), "dependencies|0366d6|Dependabot", "Epic|3e4b9e|Same name, other case"), file.path(fake_labels, "labels.txt"))
run_github(pkg, fake_labels, "--yes", "--remove-other-labels")
left <- sub("[|].*", "", readLines(file.path(fake_labels, "labels.txt")))
expect(all(c("dependencies", "Epic") %in% left), "Dependabot's label is kept, and a launchR label in other case isn't taken for another")
fake_case <- fake_github()
writeLines(c("Epic|5319e7|A parent issue for a topic", "Chore|000000|Old description"), file.path(fake_case, "labels.txt"))
dry_case <- run_github_(pkg, fake_case, "--dry-run")
expect(any(grepl("labels: create 10, update 1, 1 already right", dry_case$out, fixed = TRUE)), "existing labels in other case are matched case-insensitively")
run_github(pkg, fake_case, "--yes")
expect(!any(grepl("^label create epic ", log_lines(fake_case))) && any(grepl("^label create chore ", log_lines(fake_case))) &&
  length(issues(fake_case)) == 4L, "Epic is not re-created, Chore is updated, and issues are created with them")
section("Existing root issue")
fake_renamed <- fake_github()
writeLines("1|OPEN|Roadmap", file.path(fake_renamed, "issues.txt"))
writeLines(c("Package plan.", "", marker("root")), file.path(fake_renamed, "body-1.md"))
run_github(pkg, fake_renamed, "--yes")
expect(sum(grepl("Roadmap|About this repository", issues(fake_renamed))) == 1L &&
  setequal(readLines(file.path(fake_renamed, "subs.txt")), c("2", "3", "4")), "a renamed root issue carrying the root marker is reused")
fake_custom <- fake_github()
writeLines("1|OPEN|Tracking", file.path(fake_custom, "issues.txt"))
writeLines("Existing tracking issue.", file.path(fake_custom, "body-1.md"))
custom_run <- run_github_(pkg, fake_custom, "--yes", "--root", "1")
expect(custom_run$value == 0L && !any(grepl("About this repository", issues(fake_custom))) &&
  any(grepl("Tracking", custom_run$out, fixed = TRUE)) && setequal(readLines(file.path(fake_custom, "subs.txt")), c("2", "3", "4")),
  "--root reuses an existing issue without creating About this repository")
expect(run_github_(pkg, fake_custom, "--yes", "--root", "99")$value == 1L, "a missing --root issue fails")
expect(run_github_(pkg, fake_custom, "--yes", "--root", "1", "--no-root")$value == 1L, "--root and --no-root together are refused")
fake_noroot <- fake_github()
noroot_run <- run_github_(pkg, fake_noroot, "--yes", "--no-root")
expect(noroot_run$value == 0L && !any(grepl("About this repository", issues(fake_noroot))) &&
  any(grepl("the root issue: skipped", noroot_run$out, fixed = TRUE)) &&
  !any(grepl("About this repository", noroot_run$out, fixed = TRUE)) && length(readLines(file.path(fake_noroot, "subs.txt"))) == 0L &&
  length(issues(fake_noroot)) == 3L, "--no-root skips the root issue and leaves checklists standalone")
root_pkg <- new_package("rootpkg", "--plan", "c")
cat("Config/launchR/root: 1\n", file = file.path(root_pkg, "DESCRIPTION"), append = TRUE)
fake_cfg_root <- fake_github()
writeLines("1|OPEN|Roadmap", file.path(fake_cfg_root, "issues.txt"))
writeLines("Existing.", file.path(fake_cfg_root, "body-1.md"))
run_github(root_pkg, fake_cfg_root, "--yes")
expect(!any(grepl("About this repository", issues(fake_cfg_root))) && setequal(readLines(file.path(fake_cfg_root, "subs.txt")), c("2", "3", "4")),
  "Config/launchR/root in DESCRIPTION reuses the named root issue")
section("Settings that don't hold, or can't be read")
fake2 <- fake_github(settings_ok = FALSE, token_visible = FALSE)
run_github(pkg, fake2, "--yes")
expect(any(grepl("^- \\[ \\] Squash merge only", body(fake2, 2))), "a setting that is wrong stays unticked")
expect(any(grepl("^- \\[ \\] Workflow token", body(fake2, 2))), "a setting gh can't read is left unticked, not guessed")
writeLines(sub("- [ ] Workflow token", "- [x] Workflow token", body(fake2, 2), fixed = TRUE), file.path(fake2, "body-2.md"))
run_github(pkg, fake2, "--yes")
expect(any(grepl("^- \\[x\\] Workflow token", body(fake2, 2))), "a tick the kit can't verify is not removed")
section("Public, internal and on CRAN")
fake3 <- fake_github("PUBLIC")
run_github(pkg, fake3, "--yes")
expect(identical(sub("^[0-9]+\\|OPEN\\|", "", issues(fake3)), c(root_title, "Checklist: Set up", "Checklist: After public", "Checklist: Before CRAN")), "a public repository gets Set up and After public")
expect(any(grepl("^- \\[x\\] Private vulnerability reporting on", body(fake3, 3))), "a setting read from an enabled flag is ticked")
expect(any(grepl("^- \\[x\\] Workflows from first-time contributors wait", body(fake3, 3))), "the approval for outside contributors' workflows is read through gh api")
expect(any(grepl("^- \\[ \\] Optional: releases can't be changed", body(fake3, 3))), "immutable releases, off, is unticked")
expect(any(grepl("^- \\[x\\] The website is live", body(fake3, 3))) == FALSE, "the website box is not ticked when the site doesn't answer")
run_github(pkg, fake3, "--yes", http = function(url) 200L)
expect(any(grepl("^- \\[x\\] The website is live", body(fake3, 3))), "the website box ticks when the site answers")
internal <- new_package("internalpkg", "--internal")
expect(any(readLines(file.path(internal, "DESCRIPTION")) == "Config/launchR/checklists: Set up, Next release, QC"), "plan d records Set up, Next release and QC")
fake4 <- fake_github()
run_github(internal, fake4, "--yes")
expect(identical(sub("^[0-9]+\\|OPEN\\|", "", issues(fake4)), c(root_title, "Checklist: Set up", "Checklist: Next release")), "a private internal package gets Set up and Next release, and no CRAN one")
expect(any(grepl("Coverage meets the limit", body(fake4, 3))) && any(grepl("^### QC: record", body(fake4, 3))), "with QC chosen, Next release has the QC sections")
expect(any(grepl("^  - \\[ \\] The CI runs for the released commit", body(fake4, 3))) && which(grepl("launchr:qc-evidence", body(fake4, 3))) + 1L == which(grepl("launchr:qc-ci-runs", body(fake4, 3))), "the QC evidence sub-boxes sit under their parent")
expect(any(grepl("^- \\[x\\] CI is green on the default branch", body(fake4, 3))) && any(grepl("^- \\[x\\] GitHub release published for this version", body(fake4, 3))), "Next release ticks CI and the release tagged with DESCRIPTION's version")
no_qc <- new_package("noqcpkg", "--internal", "--no-qc")
fake4b <- fake_github()
run_github(no_qc, fake4b, "--yes")
expect(identical(sub("^[0-9]+\\|OPEN\\|", "", issues(fake4b)), c(root_title, "Checklist: Set up", "Checklist: Next release")), "without QC, plan d still has Set up and Next release")
expect(!any(grepl("Coverage meets the limit|### QC", body(fake4b, 3))) && any(grepl("launchr:news", body(fake4b, 3), fixed = TRUE)), "without QC, Next release has no QC sections")
expect(!any(grepl("CRAN's check results|win-builder", body(fake4b, 3))), "an internal package's Next release has no CRAN boxes")
# A package made when QC was a checklist of its own: its line names only that.
old_qc <- new_package("oldqcpkg", "--internal", "--no-qc")
old_desc <- readLines(file.path(old_qc, "DESCRIPTION"))
writeLines(sub("^Config/launchR/checklists: .*$", "Config/launchR/checklists: QC before release", old_desc), file.path(old_qc, "DESCRIPTION"))
fake4o <- fake_github()
run_github(old_qc, fake4o, "--yes")
expect(identical(sub("^[0-9]+\\|OPEN\\|", "", issues(fake4o)), c(root_title, "Checklist: Next release")) && any(grepl("^### QC: record", body(fake4o, 2))),
  "a line that names only QC before release opens Next release with the QC sections")
section("A release list closes when the boxes that matter are ticked")
release_lines <- body(fake4b, 3)
release_lines <- ifelse(grepl("launchr:deprecate", release_lines, fixed = TRUE), release_lines, sub("- [ ]", "- [x]", release_lines, fixed = TRUE))
writeLines(release_lines, file.path(fake4b, "body-3.md"))
dry_close <- run_github_(no_qc, fake4b, "--dry-run")
expect(any(grepl("Next release.*close it", dry_close$out)), "the optional box left unticked does not keep the list open")
run_github(no_qc, fake4b, "--yes")
expect(any(grepl("^3\\|CLOSED\\|", issues(fake4b))) && !any(grepl("^2\\|CLOSED\\|", issues(fake4b))), "the release list is closed and Set up stays open")
section("Public, internal and on CRAN (continued)")
none_pkg <- new_package("nonepkg", "--internal", "--checklists", "none")
fake4n <- fake_github()
run_github(none_pkg, fake4n, "--yes")
expect(identical(sub("^[0-9]+\\|OPEN\\|", "", issues(fake4n)), root_title), "with no checklist chosen, only the root issue is made")
expect(any(readLines(file.path(none_pkg, "DESCRIPTION")) == "Config/launchR/checklists: none"), "DESCRIPTION says none when no checklist is chosen")
public_qc <- new_package("publicqc", "--plan", "a", "--qc")
expect(any(readLines(file.path(public_qc, "DESCRIPTION")) == "Config/launchR/checklists: Set up, After public, Before CRAN, After acceptance, Next release, QC"), "a public package can choose QC")
expect(quiet(cmd_new(c("noqc", "--yes", "--owner", "sample-org", "--plan", "a", "--checklists", "set-up,qc", "--path", file.path(work, "noqc"), "--no-git")))$value == 1L, "QC without Next release is refused")
before <- new_package("beforepkg", "--internal", "--checklists", "before-public")
fake4c <- fake_github()
run_github(before, fake4c, "--yes")
expect(identical(sub("^[0-9]+\\|OPEN\\|", "", issues(fake4c)), c(root_title, "Checklist: Before public")), "--checklists before-public opens only Before public")
expect(any(readLines(file.path(before, "DESCRIPTION")) == "Config/launchR/checklists: Before public"), "DESCRIPTION records the chosen checklists by name")
expect(!any(grepl("^Config/launchR/checklists?:", readLines(file.path(new_package("planc", "--plan", "c"), "DESCRIPTION")))), "plan c, which gets all but QC, writes no checklist line")
fake_other <- fake_github("PUBLIC")
options(kit.http_text = function(url) "<td>URL:</td><td>https://github.com/someone-else/samplepkg</td>")
run_github(pkg, fake_other, "--yes", http = function(url) if (grepl("cran.r-project", url)) 200L else 404L)
expect(!"Checklist: After acceptance" %in% sub("^[0-9]+\\|OPEN\\|", "", issues(fake_other)), "another author's package with the same name on CRAN doesn't count as this one")
options(kit.http_text = function(url) "<td>URL:</td><td>https://github.com/sample-org/samplepkg</td>")
fake5 <- fake_github("PUBLIC")
run_github(pkg, fake5, "--yes", http = function(url) if (grepl("cran.r-project", url)) 200L else 404L)
expect(all(c("Checklist: After acceptance", "Checklist: Next release") %in% sub("^[0-9]+\\|OPEN\\|", "", issues(fake5))), "a package on CRAN gets After acceptance and Next release")
section("A closed Next release")
rows <- issues(fake5)
next_at <- grep("Next release", rows)
writeLines(sub("\\|OPEN\\|", "|CLOSED|", rows), file.path(fake5, "issues.txt"))
rows <- issues(fake5)
run_github(pkg, fake5, "--yes", http = function(url) if (grepl("cran.r-project", url)) 200L else 404L)
rows <- issues(fake5)
expect(sum(grepl("Next release", rows)) == 2L && sum(grepl("OPEN\\|Checklist: Next release", rows)) == 1L, "a closed Next release opens a new one")
run_github(pkg, fake5, "--yes", http = function(url) if (grepl("cran.r-project", url)) 200L else 404L)
expect(sum(grepl("Next release", issues(fake5))) == 2L, "the new Next release isn't opened again")
section("Everything ticked")
done_pkg <- new_package("donepkg", "--plan", "c")
writeLines(gsub("say_hello", "greet", readLines(file.path(done_pkg, "R", "say_hello.R"))), file.path(done_pkg, "R", "say_hello.R"))
writeLines(gsub("say_hello", "greet", readLines(file.path(done_pkg, "README.md"))), file.path(done_pkg, "README.md"))
done_desc <- read.dcf(file.path(done_pkg, "DESCRIPTION"), all = TRUE)
done_desc$Description <- "Builds tables for clinical reports from analysis datasets."
write.dcf(done_desc, file.path(done_pkg, "DESCRIPTION"))
fake6 <- fake_github()
run_github(done_pkg, fake6, "--yes")
expect(any(grepl("^- \\[x\\] The example is replaced with your own code", body(fake6, 2))) && any(grepl("^- \\[x\\] DESCRIPTION is yours", body(fake6, 2))), "the groups tick when their sub-boxes do")
writeLines(sub("- [ ]", "- [x]", body(fake6, 2), fixed = TRUE), file.path(fake6, "body-2.md"))
run_github(done_pkg, fake6, "--yes")
expect(any(grepl("^2\\|CLOSED\\|", issues(fake6))), "a checklist with every box ticked is closed")
run_github(done_pkg, fake6, "--yes")
expect(sum(grepl("Checklist: Set up", issues(fake6))) == 1L && sum(grepl("OPEN\\|Checklist: Set up", issues(fake6))) == 0L, "a closed checklist is not reopened or duplicated")
section("The example file is deleted")
gone_pkg <- new_package("gonepkg", "--plan", "c")
unlink(file.path(gone_pkg, "R", "say_hello.R"))
fake7 <- fake_github()
run_github(gone_pkg, fake7, "--yes")
expect(any(grepl("^  - \\[x\\] `R/say_hello\\.R` is gone or no longer has `say_hello\\(\\)`", body(fake7, 2))), "deleting the example's file ticks its box")
section("Going public")
fake8 <- fake_github()
run_github(pkg, fake8, "--yes")
writeLines(sub("PRIVATE", "PUBLIC", readLines(file.path(fake8, "repo.txt"))), file.path(fake8, "repo.txt"))
writeLines(sub('"private":true', '"private":false', readLines(file.path(fake8, "api", "repo.json")), fixed = TRUE), file.path(fake8, "api", "repo.json"))
run_github(pkg, fake8, "--yes")
expect(any(grepl("^- \\[x\\] The repository is public", body(fake8, 3))) && any(grepl("Checklist: After public", issues(fake8))), "an open Before public notices the repository is public, and After public opens")

section("The setup report")
fake_rep <- fake_github()
summary_file <- tempfile("summary")
Sys.setenv(GITHUB_STEP_SUMMARY = summary_file)
real_run <- run_github(pkg, fake_rep, "--yes")
Sys.unsetenv("GITHUB_STEP_SUMMARY")
expect(any(grepl("https://github.com/sample-org/samplepkg/issues/1", real_run$out, fixed = TRUE)) &&
  any(grepl("epic", real_run$out)), "report after a real (fake-gh) run names a created label and links an issue")
expect(file.exists(summary_file) && any(grepl("\\[About this repository\\]\\(https://github.com/sample-org/samplepkg/issues/1\\)", readLines(summary_file))),
  "the run summary file gets Markdown when GITHUB_STEP_SUMMARY points to a temp file")
expect(any(grepl("^- \u2705 ", readLines(summary_file))) && any(grepl("^- \u2B1C ", readLines(summary_file))) && !any(grepl("^- \\[[ x]\\] ", readLines(summary_file))),
  "the run summary shows ticked boxes as a green tick and open ones as a white square, not as checkboxes GitHub greys out")
expect(any(grepl("Keep the Set up this repository workflow", real_run$out, fixed = TRUE)) &&
  any(grepl("Keep the Set up this repository workflow", readLines(summary_file), fixed = TRUE)), "the first real run says why to keep the workflow")
again_run <- run_github(pkg, fake_rep, "--yes")
expect(!any(grepl("Keep the Set up this repository workflow", again_run$out, fixed = TRUE)), "later runs leave that note out")
fake_dry <- fake_github()
dry_rep <- run_github(pkg, fake_dry, "--dry-run")
expect(any(grepl("would", dry_rep$out, ignore.case = TRUE)), "a dry run says \"would\"")
fake_nc <- fake_github()
use_fake(fake_nc)
Sys.setenv(FAKE_GH_SIGNED_OUT = "1")
old_dir <- setwd(pkg)
nc_run <- quiet(cmd_github("--dry-run"))
setwd(old_dir)
Sys.unsetenv("FAKE_GH_SIGNED_OUT")
expect(!any(grepl("https://", nc_run$out, fixed = TRUE)), "a not-connected run has no links")
section("The question before changes")
fake9 <- fake_github()
options(kit.stdin = textConnection("no"))
no <- run_github_(pkg, fake9)
expect(no$value == 0L && length(writes(log_lines(fake9))) == 0L && any(grepl("Nothing was changed", no$out)), "answering no changes nothing")
options(kit.stdin = textConnection(character()))
silent <- run_github_(pkg, fake9)
expect(silent$value == 0L && length(writes(log_lines(fake9))) == 0L, "no answer at all (stdin closed) changes nothing")
options(kit.stdin = textConnection("yes"))
yes <- run_github_(pkg, fake9)
expect(yes$value == 0L && length(issues(fake9)) == 4L, "answering yes makes the changes")
options(kit.stdin = NULL)

section("cli/github-setup.R, the one-line route")
stage <- file.path(work, "archive-stage")
dir.create(file.path(stage, "launchR-0.0.1"), recursive = TRUE)
invisible(file.copy(file.path(kit_root, c("cli", "lists")), file.path(stage, "launchR-0.0.1"), recursive = TRUE))
old <- setwd(stage)
archive <- file.path(work, "launchR-0.0.1.tar.gz")
tar(archive, files = "launchR-0.0.1", compression = "gzip", tar = "internal")
setwd(old)
fake10 <- fake_github()
use_fake(fake10)
old <- setwd(pkg)
one_line <- function(...) system2(rscript, c(quote_arg(file.path(kit_root, "cli", "github-setup.R")), ...), stdout = TRUE, stderr = TRUE,
  env = c(paste0("KIT_ARCHIVE_URL=file://", archive), paste0("FAKE_GH_DIR=", fake10), paste0("PATH=", Sys.getenv("PATH")), paste0("HOME=", home), "GH_REPO=", "GITHUB_REPOSITORY="))
dry_line <- one_line("--dry-run")
expect(any(grepl(paste("labels: create", nrow(read_list("labels.tsv"))), dry_line)) && length(writes(log_lines(fake10))) == 0L, "the one-line route fetches the kit and shows the plan")
real_line <- one_line("--yes")
expect(length(issues(fake10)) == 4L, "the one-line route makes the changes with --yes")
setwd(old)

section("Rate limits, no gh, not signed in")
fake7 <- fake_github()
Sys.setenv(FAKE_GH_RATE_LIMIT = "1")
use_fake(fake7)
Sys.setenv(FAKE_GH_RATE_LIMIT = "1")
old <- setwd(pkg)
options(kit.http = function(url) 404L)
rate <- quiet(cmd_github("--yes"))
setwd(old)
expect(rate$value == 0L && length(issues(fake7)) == 4L, "a rate-limit answer is retried and the run finishes")
fake8 <- fake_github()
use_fake(fake8)
Sys.setenv(FAKE_GH_SIGNED_OUT = "1")
old <- setwd(pkg)
signed_out <- quiet(cmd_github("--yes"))
dry_out <- quiet(cmd_github("--dry-run"))
setwd(old)
expect(signed_out$value == 1L && length(writes(log_lines(fake8))) == 0L, "--yes while signed out stops and writes nothing")
expect(dry_out$value == 0L && any(grepl("isn't signed in", dry_out$out)), "a dry run while signed out still shows the plan")
# A PATH with git and the shell tools but no gh (on GitHub's runners gh sits in /usr/bin, so "/usr/bin:/bin" won't do).
no_gh_bin <- file.path(work, "no-gh-bin")
dir.create(no_gh_bin)
for (tool in c("git", "jq", "sh", "bash", "env")) {
  found <- Sys.which(tool)
  if (nzchar(found)) file.symlink(found, file.path(no_gh_bin, tool))
}
Sys.setenv(PATH = no_gh_bin)
old <- setwd(pkg)
no_gh <- quiet(cmd_github("--dry-run"))
no_gh_yes <- quiet(cmd_github("--yes"))
setwd(old)
Sys.setenv(PATH = old_path)
expect(no_gh$value == 0L && any(grepl("gh isn't installed", no_gh$out)), "without gh the dry run explains how to get it")
expect(no_gh_yes$value == 1L, "without gh, --yes fails with an exit code")
expect(quiet(cmd_github(character()))$value == 1L, "github outside a package folder fails")

section("launchr.R repo-settings")
fake_repo_settings <- function(visibility = "PUBLIC", with_pages = FALSE, repo = "sample-org/samplepkg") {
  dir <- tempfile("fake-repo-settings", work)
  dir.create(file.path(dir, "api"), recursive = TRUE)
  writeLines(paste(repo, visibility, "main"), file.path(dir, "repo.txt"))
  sec <- if (visibility == "PUBLIC") {
    ',"security_and_analysis":{"secret_scanning":{"status":"disabled"},"secret_scanning_push_protection":{"status":"disabled"}}'
  } else {
    ""
  }
  writeLines(sprintf(
    '{"name":"samplepkg","private":%s,"allow_squash_merge":true,"allow_merge_commit":true,"allow_rebase_merge":true,"delete_branch_on_merge":false,"squash_merge_commit_title":"COMMIT_OR_PR_TITLE","squash_merge_commit_message":"COMMIT_MESSAGES","has_discussions":false,"has_projects":true%s}',
    if (visibility == "PUBLIC") "false" else "true", sec), file.path(dir, "api", "repo.json"))
  writeLines('{"enabled":false,"paused":false}', file.path(dir, "api", "automated_security_fixes.json"))
  writeLines('{"enabled":false}', file.path(dir, "api", "private_vulnerability_reporting.json"))
  writeLines('{"enabled":false,"enforced_by_owner":false}', file.path(dir, "api", "immutable_releases.json"))
  writeLines("[]", file.path(dir, "api", "rulesets.json"))
  if (with_pages) {
    writeLines('{"html_url":"https://sample-org.github.io/samplepkg/","build_type":"legacy"}', file.path(dir, "api", "pages.json"))
  }
  dir
}
run_repo_settings <- function(package, dir, ...) {
  use_fake(dir)
  old <- setwd(package)
  on.exit(setwd(old), add = TRUE)
  quiet(cmd_repo_settings(c(...)))
}
rs_writes <- function(lines) lines[grepl("^api -X (PATCH|POST|PUT) ", lines)]

rs_pkg <- new_package("rspkg", "--plan", "a", "--preset", "everything")
fake_rs_dry <- fake_repo_settings("PUBLIC")
rs_dry <- run_repo_settings(rs_pkg, fake_rs_dry)
expect(rs_dry$value == 0L && length(rs_writes(log_lines(fake_rs_dry))) == 0L, "repo-settings dry run by default exits 0 and writes nothing")
expect(any(grepl('Ruleset "Default branch": current: absent; wanted:', rs_dry$out, fixed = TRUE)) &&
  any(grepl("Squash merge commit format: current: COMMIT_OR_PR_TITLE / COMMIT_MESSAGES; wanted: PR_TITLE / PR_BODY", rs_dry$out, fixed = TRUE)) &&
  any(grepl("Pages build type: current: disabled; wanted: workflow", rs_dry$out, fixed = TRUE)),
  "repo-settings dry run prints current and wanted values")

# Package with a subset of caller files and no pkgdown.yaml
rs_sub_pkg <- new_package("rssubpkg", "--plan", "b", "--preset", "everything")
unlink(file.path(rs_sub_pkg, ".github", "workflows", c("coverage.yaml", "no-suggests.yaml", "full-tests.yaml", "secret-scan.yaml", "pkgdown.yaml")))
fake_rs_sub <- fake_repo_settings("PUBLIC")
rs_sub_apply <- run_repo_settings(rs_sub_pkg, fake_rs_sub, "--yes")
rs_sub_log <- log_lines(fake_rs_sub)
rs_sub_ruleset <- paste(readLines(file.path(fake_rs_sub, "api", "rulesets_1.json")), collapse = "\n")
expect(rs_sub_apply$value == 0L && any(grepl("All applied settings took", rs_sub_apply$out, fixed = TRUE)), "repo-settings --yes succeeds and confirms read-back")
expect(any(grepl("api -X PUT repos/sample-org/samplepkg/vulnerability-alerts", rs_sub_log, fixed = TRUE)) &&
  any(grepl("api -X PUT repos/sample-org/samplepkg/automated-security-fixes", rs_sub_log, fixed = TRUE)),
  "Dependabot alerts and Dependabot security updates use separate PUT calls")
expect(!any(grepl("repos/sample-org/samplepkg/pages", rs_writes(rs_sub_log), fixed = TRUE)) &&
  any(grepl("Pages build type: skipped (no .github/workflows/pkgdown.yaml)", rs_sub_apply$out, fixed = TRUE)),
  "Pages is not touched when pkgdown.yaml is absent")
expect(grepl('"check / R-CMD-check"', rs_sub_ruleset, fixed = TRUE) &&
  grepl('"check / lint"', rs_sub_ruleset, fixed = TRUE) &&
  !grepl('"check / coverage"', rs_sub_ruleset, fixed = TRUE) &&
  !grepl("r-cmd-check-extended", rs_sub_ruleset, fixed = TRUE) &&
  grepl('"actor_type":\\s*"RepositoryRole"', rs_sub_ruleset) &&
  grepl('"bypass_mode":\\s*"pull_request"', rs_sub_ruleset) &&
  grepl('"required_approving_review_count":\\s*0', rs_sub_ruleset) &&
  grepl('"allowed_merge_methods":\\s*\\[\\s*"squash"\\s*\\]', rs_sub_ruleset),
  "ruleset includes only the package's PR caller summary checks, 0 approvals, squash only, and admin pull_request bypass")
repo_after <- paste(readLines(file.path(fake_rs_sub, "api", "repo.json")), collapse = "\n")
expect(grepl('"squash_merge_commit_title":\\s*"PR_TITLE"', repo_after) &&
  grepl('"squash_merge_commit_message":\\s*"PR_BODY"', repo_after) &&
  grepl('"allow_merge_commit":\\s*false', repo_after) &&
  grepl('"allow_rebase_merge":\\s*false', repo_after) &&
  grepl('"delete_branch_on_merge":\\s*true', repo_after) &&
  grepl('"has_discussions":\\s*true', repo_after) &&
  grepl('"has_projects":\\s*false', repo_after) &&
  grepl('"status":\\s*"enabled"', repo_after),
  "repo.json has squash format, merge methods, delete branch, discussions, projects and secret scanning updated")
before_second <- length(log_lines(fake_rs_sub))
rs_second <- run_repo_settings(rs_sub_pkg, fake_rs_sub, "--yes")
expect(rs_second$value == 0L && length(rs_writes(log_lines(fake_rs_sub)[-seq_len(before_second)])) == 0L,
  "a second repo-settings --yes run writes nothing when all settings match")

# Pages create (POST) and update (PUT) when pkgdown.yaml exists
fake_rs_pages_new <- fake_repo_settings("PUBLIC", with_pages = FALSE)
rs_pages_new <- run_repo_settings(rs_pkg, fake_rs_pages_new, "--yes")
expect(rs_pages_new$value == 0L && any(grepl("api -X POST repos/sample-org/samplepkg/pages", log_lines(fake_rs_pages_new), fixed = TRUE)) &&
  any(grepl('"build_type":\\s*"workflow"', readLines(file.path(fake_rs_pages_new, "api", "pages.json")))),
  "Pages is created with POST build_type=workflow when absent and pkgdown.yaml exists")
fake_rs_pages_upd <- fake_repo_settings("PUBLIC", with_pages = TRUE)
rs_pages_upd <- run_repo_settings(rs_pkg, fake_rs_pages_upd, "--yes")
expect(rs_pages_upd$value == 0L && any(grepl("api -X PUT repos/sample-org/samplepkg/pages", log_lines(fake_rs_pages_upd), fixed = TRUE)) &&
  any(grepl('"build_type":\\s*"workflow"', readLines(file.path(fake_rs_pages_upd, "api", "pages.json")))),
  "Pages is updated with PUT build_type=workflow when already enabled")

# An existing default-branch ruleset (even with another name, disabled/evaluate, or ~ALL) is left untouched
fake_rs_existing <- fake_repo_settings("PUBLIC")
writeLines('[{"id":7,"name":"Branch guard","target":"branch","enforcement":"evaluate"}]', file.path(fake_rs_existing, "api", "rulesets.json"))
writeLines('{"id":7,"name":"Branch guard","target":"branch","enforcement":"evaluate","conditions":{"ref_name":{"include":["refs/heads/main"],"exclude":[]}},"rules":[{"type":"deletion"}]}',
  file.path(fake_rs_existing, "api", "rulesets_7.json"))
rs_existing_dry <- run_repo_settings(rs_pkg, fake_rs_existing)
rs_existing <- run_repo_settings(rs_pkg, fake_rs_existing, "--yes")
rs_existing_log <- log_lines(fake_rs_existing)
expect(rs_existing_dry$value == 0L && rs_existing$value == 0L &&
  !any(grepl("api -X (POST|PUT) repos/sample-org/samplepkg/rulesets", rs_existing_log)) &&
  any(grepl('existing "Branch guard" (enforcement=evaluate, lacks non_fast_forward, pull_request, required_status_checks); left as is, change on GitHub under Settings, Rules', rs_existing_dry$out, fixed = TRUE)) &&
  any(grepl('existing "Branch guard" (enforcement=evaluate, lacks non_fast_forward, pull_request, required_status_checks); left as is, change on GitHub under Settings, Rules', rs_existing$out, fixed = TRUE)),
  "an existing differently named default-branch ruleset is left untouched and reports name, enforcement, lacked rules and Settings, Rules")

# ~ALL and disabled enforcement also count as an existing default-branch ruleset; inherited organisation rulesets do not
fake_rs_all <- fake_repo_settings("PUBLIC")
writeLines('[{"id":1,"name":"Org rule","target":"branch","enforcement":"active","source_type":"Organization"},{"id":9,"name":"Org disabled","target":"branch","enforcement":"disabled"}]',
  file.path(fake_rs_all, "api", "rulesets.json"))
writeLines('{"id":9,"name":"Org disabled","target":"branch","enforcement":"disabled","conditions":{"ref_name":{"include":["~ALL"],"exclude":[]}},"rules":[]}',
  file.path(fake_rs_all, "api", "rulesets_9.json"))
rs_all <- run_repo_settings(rs_pkg, fake_rs_all, "--yes")
expect(rs_all$value == 0L &&
  !any(grepl("api -X (POST|PUT) repos/sample-org/samplepkg/rulesets", log_lines(fake_rs_all))) &&
  any(grepl('existing "Org disabled" (enforcement=disabled, lacks deletion, non_fast_forward, pull_request, required_status_checks)', rs_all$out, fixed = TRUE)),
  "disabled ruleset targeting ~ALL is left untouched")

fake_rs_org <- fake_repo_settings("PUBLIC")
writeLines('[{"id":1,"name":"Org rule","target":"branch","enforcement":"active","source_type":"Organization"}]', file.path(fake_rs_org, "api", "rulesets.json"))
rs_org <- run_repo_settings(rs_pkg, fake_rs_org, "--yes")
expect(rs_org$value == 0L &&
  any(grepl("api -X POST repos/sample-org/samplepkg/rulesets", log_lines(fake_rs_org), fixed = TRUE)) &&
  any(grepl('Ruleset "Default branch": ok', rs_org$out, fixed = TRUE)),
  "inherited organisation rulesets are ignored via includes_parents=false so the repo gets its own ruleset")

# Failed ruleset list or read reports the error, creates nothing, and exits non-zero with --yes
fake_rs_fail_list <- fake_repo_settings("PUBLIC")
unlink(file.path(fake_rs_fail_list, "api", "rulesets.json"))
rs_fail_list <- run_repo_settings(rs_pkg, fake_rs_fail_list, "--yes")
expect(rs_fail_list$value == 1L &&
  !any(grepl("api -X (POST|PUT) repos/sample-org/samplepkg/rulesets", log_lines(fake_rs_fail_list))) &&
  any(grepl('Ruleset "Default branch": failed', rs_fail_list$out, fixed = TRUE)),
  "failed ruleset listing creates nothing and exits non-zero with --yes")

fake_rs_fail_read <- fake_repo_settings("PUBLIC")
writeLines('[{"id":7,"name":"Unreadable","target":"branch","enforcement":"active"}]', file.path(fake_rs_fail_read, "api", "rulesets.json"))
rs_fail_read <- run_repo_settings(rs_pkg, fake_rs_fail_read, "--yes")
expect(rs_fail_read$value == 1L &&
  !any(grepl("api -X (POST|PUT) repos/sample-org/samplepkg/rulesets", log_lines(fake_rs_fail_read))) &&
  any(grepl('Ruleset "Default branch": failed', rs_fail_read$out, fixed = TRUE)),
  "failed ruleset read creates nothing and exits non-zero with --yes")

# --repo owner/name overrides the remote
fake_rs_repo <- fake_repo_settings("PUBLIC", repo = "other-org/otherpkg")
rs_repo_run <- run_repo_settings(rs_pkg, fake_rs_repo, "--repo", "other-org/otherpkg", "--yes")
expect(rs_repo_run$value == 0L &&
  any(grepl("repo view other-org/otherpkg ", log_lines(fake_rs_repo), fixed = TRUE)) &&
  any(grepl("repos/other-org/otherpkg", log_lines(fake_rs_repo), fixed = TRUE)),
  "--repo targets the named repository")

# Private repository leaves out what GitHub Free refuses and explains why
rs_priv_pkg <- new_package("rsprivpkg", "--plan", "c", "--preset", "everything")
fake_rs_priv <- fake_repo_settings("PRIVATE")
rs_priv_dry <- run_repo_settings(rs_priv_pkg, fake_rs_priv)
rs_priv_dry_writes <- rs_writes(log_lines(fake_rs_priv))
rs_priv_apply <- run_repo_settings(rs_priv_pkg, fake_rs_priv, "--yes")
expect(rs_priv_dry$value == 0L && length(rs_priv_dry_writes) == 0L &&
  any(grepl("Left out for a private repository", rs_priv_dry$out, fixed = TRUE)) &&
  any(grepl("Ruleset", rs_priv_dry$out, fixed = TRUE)) &&
  any(grepl("Secret scanning", rs_priv_dry$out, fixed = TRUE)) &&
  any(grepl("Private vulnerability reporting", rs_priv_dry$out, fixed = TRUE)) &&
  any(grepl("Pages build type", rs_priv_dry$out, fixed = TRUE)),
  "private repository dry run lists the free-plan exclusions and why")
expect(rs_priv_apply$value == 0L &&
  any(grepl("All applied settings took", rs_priv_apply$out, fixed = TRUE)) &&
  any(grepl("Immutable releases: ok", rs_priv_apply$out, fixed = TRUE)) &&
  any(grepl("Dependabot alerts: ok", rs_priv_apply$out, fixed = TRUE)) &&
  any(grepl("Dependabot security updates: ok", rs_priv_apply$out, fixed = TRUE)),
  "private repository --yes applies the supported settings without calling private-refused endpoints")

# Read-back detects settings that did not take
fake_rs_sticky <- fake_repo_settings("PUBLIC")
writeLines(c("delete_branch_on_merge", "immutable-releases"), file.path(fake_rs_sticky, "sticky.txt"))
rs_sticky <- run_repo_settings(rs_pkg, fake_rs_sticky, "--yes")
expect(rs_sticky$value == 1L &&
  any(grepl("Delete branch on merge: did not take", rs_sticky$out, fixed = TRUE)) &&
  any(grepl("Immutable releases: did not take", rs_sticky$out, fixed = TRUE)) &&
  any(grepl("Some settings did not take: Delete branch on merge, Immutable releases", rs_sticky$out, fixed = TRUE)) &&
  any(grepl("Discussions: ok", rs_sticky$out, fixed = TRUE)),
  "read-back detects and reports settings that did not take with exit code 1")

# Signed out / outside package folder
use_fake(fake_rs_dry)
Sys.setenv(FAKE_GH_SIGNED_OUT = "1")
old <- setwd(rs_pkg)
rs_out_dry <- quiet(cmd_repo_settings(character()))
rs_out_yes <- quiet(cmd_repo_settings("--yes"))
setwd(old)
Sys.unsetenv("FAKE_GH_SIGNED_OUT")
expect(rs_out_dry$value == 0L && any(grepl("isn't signed in", rs_out_dry$out)) &&
  rs_out_yes$value == 1L && any(grepl("Nothing was changed", rs_out_yes$out)),
  "repo-settings handles signed-out state for dry run and --yes")
expect(quiet(cmd_repo_settings(character()))$value == 1L, "repo-settings outside a package folder fails")

section("launchr.R eject")
eject_pkg <- new_package("ejectpkg")
old <- setwd(eject_pkg)
write_text(sub("\\^\\\\[.]launchr[$]\n", "", read_text(".Rbuildignore")), ".Rbuildignore")
ejected <- quiet(cmd_eject(character()))
workflow <- read_text(".github/workflows/lint.yaml")
ignore <- read_text(".Rbuildignore")
readme <- read_text(".github/workflows/README.md")
dependabot <- read_text(".github/dependabot.yml")
setwd(old)
expect(ejected$value == 0L && dir.exists(file.path(eject_pkg, ".launchr", "quality-gate")) && file.exists(file.path(eject_pkg, ".launchr", ".github", "gitleaks.toml")),
  "eject copies launchR's CI, gate and gitleaks config into .launchr")
expect(grepl("uses: ./.github/workflows/launchr-lint.yaml", workflow, fixed = TRUE) && !grepl("insightsurge/launchR", workflow, fixed = TRUE), "eject points the caller files at local copies")
expect(endsWith(ignore, "^\\.launchr$\n") && !grepl("\r", ignore, fixed = TRUE), "eject adds .launchr to .Rbuildignore with \\n line endings")
expect(grepl('gate <- ".launchr/quality-gate/quality-gate.R"', readme, fixed = TRUE) && !grepl("insightsurge/launchR", readme, fixed = TRUE), "eject points the local gate run at the package's own copy")
expect(!grepl("launchR", dependabot, fixed = TRUE) && grepl("package-ecosystem: github-actions", dependabot, fixed = TRUE),
  "eject drops dependabot.yml's launchR group and rule, and keeps the rest")
expect(!grepl("lives in the launchR repository", readme, fixed = TRUE) && !grepl("Dependabot opens a pull request when launchR", readme, fixed = TRUE) &&
  grepl("`launchr-*.yaml` files here", readme, fixed = TRUE), "eject rewrites the workflows README's opening paragraph and updates section")

# A caller pinned by commit (with a version comment) is ejected too, and a second eject refreshes the copies.
sha_pkg <- new_package("shapkg")
old <- setwd(sha_pkg)
sha <- strrep("a1b2c3d4e5", 4)
lint_caller <- read_text(".github/workflows/lint.yaml")
write_text(sub("@v[0-9.]+", sprintf("@%s # v0.0.12", sha), lint_caller), ".github/workflows/lint.yaml")
first <- quiet(cmd_eject(character()))
sha_caller <- read_text(".github/workflows/lint.yaml")
write_text("stale copy\n", ".github/workflows/launchr-lint.yaml")
write_text(sub("uses: ./.github/workflows/launchr-lint.yaml", "uses: ./.github/workflows/launchr-lint.yaml\n", sha_caller, fixed = TRUE), ".github/workflows/lint.yaml")
second <- quiet(cmd_eject(character()))
refreshed <- read_text(".github/workflows/launchr-lint.yaml")
workflows_listed <- list.files(".github/workflows")
setwd(old)
expect(first$value == 0L && grepl("uses: ./.github/workflows/launchr-lint.yaml", sha_caller, fixed = TRUE) && !grepl("# v0.0.12|launchR", sha_caller),
  "eject also points a caller pinned by commit at the local copy, dropping the version comment")
expect(second$value == 0L && !grepl("stale copy", refreshed, fixed = TRUE) && grepl("\nname: lint", refreshed, fixed = TRUE) && !grepl("launchr-fetch", refreshed, fixed = TRUE),
  "a second eject refreshes the launchr-*.yaml copies")
expect(sum(workflows_listed == "launchr-lint.yaml") == 1L, "a second eject doesn't duplicate the copies")
old <- setwd(file.path(work))
outside <- quiet(cmd_eject(character()))
setwd(old)
expect(outside$value == 1L, "eject outside a package fails with a message")

# --- The first commit when git is old -------------------------------------------------------------------------
section("launchr.R new with a git that has no init -b")
# A git that refuses init -b, as before 2.28: the first branch is named another way. Another that refuses every init.
old_git <- Sys.which("git")
for (mode in c("no-b", "no-init")) {
  fake_bin <- file.path(work, paste0("fake-git-", mode))
  dir.create(fake_bin)
  writeLines(c("#!/bin/sh",
    if (mode == "no-b") 'case " $* " in *" -b "*) echo "unknown switch b" >&2; exit 129;; esac' else 'case " $* " in *" init "*) exit 128;; esac',
    sprintf('exec "%s" "$@"', old_git)), file.path(fake_bin, "git"))
  Sys.chmod(file.path(fake_bin, "git"), "755")
  Sys.setenv(PATH = paste(fake_bin, old_path, sep = .Platform$path.sep))
  assign(paste0("old_git_", gsub("-", "_", mode)), quiet(cmd_new(c(paste0("oldgit", gsub("-", "", mode)), "--yes", "--owner", "sample-org", "--path", file.path(work, paste0("oldgit-", mode))))))
  Sys.setenv(PATH = old_path)
}
branch <- system2("git", c("-C", quote_arg(file.path(work, "oldgit-no-b")), "symbolic-ref", "--short", "HEAD"), stdout = TRUE)
commits <- system2("git", c("-C", quote_arg(file.path(work, "oldgit-no-b")), "rev-list", "--count", "HEAD"), stdout = TRUE)
expect(old_git_no_b$value == 0L && identical(branch, "main") && identical(commits, "1"), "without init -b, new starts the repository, names the branch main and commits")
expect(old_git_no_init$value == 0L && any(grepl("git 2.28 or newer", old_git_no_init$out)) && !any(grepl("first commit failed", old_git_no_init$out)) &&
  file.exists(file.path(work, "oldgit-no-init", "DESCRIPTION")), "when git can't start a repository, new says git 2.28 or newer is needed, not that the commit failed")

# --- Eject, gate and the command line ----------------------------------------------------------------------------
section("launchr.R from the command line")
no_package <- file.path(work, "no-package")
dir.create(no_package)
old_dir <- setwd(no_package)
no_desc <- suppressWarnings(system2(rscript, quote_arg(file.path(kit_root, "quality-gate", "quality-gate.R")), stdout = TRUE, stderr = TRUE))
setwd(old_dir)
# Where the gate's own packages are missing (the routes job installs none), it stops at that check, with exit 2 too.
gate_ok <- identical(attr(no_desc, "status"), 2L) && (
  (length(no_desc) == 1 && grepl("package root", no_desc)) || grepl("^FAIL tools: missing R packages", no_desc[1])
)
if (!gate_ok) cat("  the gate printed (status ", deparse(attr(no_desc, "status")), "):\n", paste0("    ", no_desc, "\n"), sep = "")
expect(gate_ok, "the gate outside a package folder exits 2 with one line")

# The no-Suggests step hides every Suggests package except base and recommended ones, which ship with R.
gate_env <- new.env()
sys.source(file.path(kit_root, "quality-gate", "quality-gate.R"), envir = gate_env)
in_r <- function(pkg) pkg %in% c("tools", "MASS", "shiny")
expect(length(gate_env$suggests_in_r_library(c("tools", "MASS", "knitr"), "knitr", c("tools", "MASS"), in_r)) == 0L,
  "no-Suggests: base and recommended packages in Suggests don't stop the check")
expect(identical(gate_env$suggests_in_r_library(c("tools", "shiny", "knitr"), character(), c("tools", "MASS"), in_r), "shiny"),
  "no-Suggests: another Suggests package in R's own library is named")
expect(identical(gate_env$check_log_unavailable(c("* checking package dependencies ... INFO",
  "Packages suggested but not available for checking:", "  'shiny', 'data.table'", "* checking if this is a source package ... OK")),
  c("shiny", "data.table")), "no-Suggests: the hidden packages are read from R 4.6's INFO line")
expect(identical(gate_env$check_log_unavailable("Package suggested but not available for checking: 'zz'"), "zz"),
  "no-Suggests: and from the one-line form")
expect(identical(gate_env$missing_package_skips(c("• {shiny} is not installed. (2): 'a.R:1:1'", "• {zz} is not installed. (1): 'b.R:2:1'", "[ FAIL 0 | SKIP 3 ]")),
  c(shiny = 2L, zz = 1L)), "no-Suggests: tests skipped for a missing package are counted")
# The tests step runs the suite once under covr when tests/ is the standard layout; plain *.md files don't change that.
layout_of <- function(files = character(), dirs = character()) {
  root <- tempfile("tests-layout-")
  tests <- file.path(root, "tests")
  dir.create(file.path(tests, "testthat"), recursive = TRUE)
  file.create(file.path(tests, "testthat.R"))
  for (d in dirs) dir.create(file.path(tests, d))
  for (f in files) file.create(file.path(tests, f))
  tests
}
expect(gate_env$standard_tests_layout(layout_of()), "single run: testthat/ and testthat.R alone is the standard layout")
expect(gate_env$standard_tests_layout(layout_of("README.md")), "single run: a tests/README.md is ignored")
expect(gate_env$standard_tests_layout(layout_of(c("README.md", "notes.MD"))), "single run: any other .md file is ignored too")
expect(!gate_env$standard_tests_layout(layout_of(dirs = "fixtures")), "single run: a stray folder switches it off")
expect(!gate_env$standard_tests_layout(layout_of(dirs = "README.md")), "single run: a folder named like a .md file switches it off")
expect(!gate_env$standard_tests_layout(layout_of(c("README.md", "extra.R"))), "single run: an .R file switches it off, README.md or not")
expect(!gate_env$standard_tests_layout(layout_of("data.csv")), "single run: a non-.md file switches it off")
if (requireNamespace("checkmate", quietly = TRUE)) {
  lint_pkgs <- gate_env$required_packages(
    "lint",
    list(roxygen = TRUE, lintr = TRUE, air = TRUE, biome = TRUE, tests = TRUE, testthat = TRUE, pkgdown = TRUE)
  )
  expect(all(c("checkmate", "cli", "devtools", "jsonlite", "spelling", "roxygen2", "lintr") %in% lint_pkgs) &&
    !"pkgdown" %in% lint_pkgs, "lint mode requires jsonlite and the lint tools, not pkgdown")
}
if (requireNamespace("covr", quietly = TRUE) && requireNamespace("checkmate", quietly = TRUE)) {
  # single_run_ok() reads tests/ from the working directory.
  single_run_in <- function(tests) {
    old <- setwd(dirname(tests))
    on.exit(setwd(old))
    st <- new.env()
    st$mode <- "tests"
    gate_env$single_run_ok(st)
  }
  expect(isTRUE(single_run_in(layout_of("README.md"))), "single run: single_run_ok() is TRUE with a tests/README.md")
  expect(!isTRUE(single_run_in(layout_of(dirs = "snapshots"))), "single run: single_run_ok() is FALSE with a stray folder")
}
help_out <- system2(rscript, c(quote_arg(file.path(kit_root, "cli", "launchr.R"))), stdout = TRUE)
expect(any(grepl("Commands: new, gate, github-setup, repo-settings, eject", help_out)), "launchr.R with no command prints the commands")
old_dir <- setwd(no_package)
new_help <- suppressWarnings(system2(rscript, c(quote_arg(file.path(kit_root, "cli", "launchr.R")), "new", "--help"), stdout = TRUE, stderr = TRUE))
new_h <- suppressWarnings(system2(rscript, c(quote_arg(file.path(kit_root, "cli", "launchr.R")), "new", "-h"), stdout = TRUE, stderr = TRUE))
new_pkg_help <- suppressWarnings(system2(rscript, c(quote_arg(file.path(kit_root, "cli", "launchr.R")), "new", "ghostpkg", "--help"), stdout = TRUE, stderr = TRUE))
gh_help <- suppressWarnings(system2(rscript, c(quote_arg(file.path(kit_root, "cli", "launchr.R")), "github-setup", "--help"), stdout = TRUE, stderr = TRUE))
rs_help <- suppressWarnings(system2(rscript, c(quote_arg(file.path(kit_root, "cli", "launchr.R")), "repo-settings", "--help"), stdout = TRUE, stderr = TRUE))
eject_help <- suppressWarnings(system2(rscript, c(quote_arg(file.path(kit_root, "cli", "launchr.R")), "eject", "--help"), stdout = TRUE, stderr = TRUE))
gate_help <- suppressWarnings(system2(rscript, c(quote_arg(file.path(kit_root, "cli", "launchr.R")), "gate", "--help"), stdout = TRUE, stderr = TRUE))
setwd(old_dir)
expect(is.null(attr(new_help, "status")) && any(grepl("Usage: Rscript cli/launchr.R new", new_help, fixed = TRUE)) &&
  is.null(attr(new_h, "status")) && is.null(attr(new_pkg_help, "status")) && !dir.exists(file.path(no_package, "ghostpkg")),
  "launchr.R new --help / -h prints help and does not treat --help as a package name")
expect(is.null(attr(gh_help, "status")) && any(grepl("--root ISSUE", gh_help, fixed = TRUE)),
  "launchr.R github-setup --help prints help even outside a package folder")
expect(is.null(attr(rs_help, "status")) && any(grepl("Usage: Rscript cli/launchr.R repo-settings", rs_help, fixed = TRUE)),
  "launchr.R repo-settings --help prints help even outside a package folder")
expect(is.null(attr(eject_help, "status")) && any(grepl("Usage: Rscript cli/launchr.R eject", eject_help, fixed = TRUE)),
  "launchr.R eject --help prints help even outside a package folder")
expect(is.null(attr(gate_help, "status")) && any(grepl("--help", gate_help, fixed = TRUE)),
  "launchr.R gate --help prints help even outside a package folder")

cat("\n")
if (length(failures)) {
  cat(length(failures), "of", checks_run, "checks failed:\n", paste0("  - ", failures, "\n"), sep = "")
  quit(status = 1L)
}
cat("All ", checks_run, " checks passed.\n", sep = "")
