# Shows and applies GitHub repository settings for a package, then reads each setting back.

ruleset_name <- "Default branch"

# Stable summary check names from .github/workflows/README.md, keyed by caller file name.
summary_checks <- c(
  "r-cmd-check.yaml" = "check / R-CMD-check",
  "full-tests.yaml" = "check / full-tests",
  "lint.yaml" = "check / lint",
  "coverage.yaml" = "check / coverage",
  "no-suggests.yaml" = "check / no-suggests",
  "secret-scan.yaml" = "check / secret-scan"
)

package_summary_checks <- function() {
  unname(summary_checks[file.exists(file.path(".github", "workflows", names(summary_checks)))])
}

# --- Minimal JSON builder (base R only) ---------------------------------------------------------------------------

json_escape <- function(text) {
  for (pair in list(c("\\", "\\\\"), c('"', '\\"'), c("\n", "\\n"), c("\r", "\\r"), c("\t", "\\t"))) {
    text <- gsub(pair[1], pair[2], text, fixed = TRUE)
  }
  paste0('"', text, '"')
}

to_json <- function(x) {
  if (is.null(x)) return("null")
  if (is.list(x)) {
    nms <- names(x)
    if (is.null(nms)) return(paste0("[", paste(vapply(x, to_json, ""), collapse = ","), "]"))
    pairs <- vapply(seq_along(x), function(i) sprintf("%s:%s", json_escape(nms[i]), to_json(x[[i]])), "")
    return(paste0("{", paste(pairs, collapse = ","), "}"))
  }
  if (length(x) != 1L) return(to_json(as.list(x)))
  if (is.logical(x)) return(if (is.na(x)) "null" else if (x) "true" else "false")
  if (is.numeric(x)) return(if (is.na(x)) "null" else as.character(x))
  if (is.na(x)) return("null")
  json_escape(as.character(x))
}

gh_api_json <- function(method, endpoint, payload = NULL) {
  if (is.null(payload)) return(gh(c("api", "-X", method, endpoint)))
  file <- tempfile(fileext = ".json")
  on.exit(unlink(file), add = TRUE)
  write_text(paste0(to_json(payload), "\n"), file)
  gh(c("api", "-X", method, endpoint, "--input", file))
}

parse_kv_lines <- function(lines) {
  out <- list()
  for (line in lines) {
    at <- regexpr("=", line, fixed = TRUE)
    if (at >= 1L) out[[substr(line, 1L, at - 1L)]] <- substring(line, at + 1L)
  }
  out
}

# --- Reading current state from GitHub ----------------------------------------------------------------------------

read_repo_general <- function(repo) {
  jq <- paste(
    '[',
    '  "allow_squash_merge=" + (if .allow_squash_merge == null then "" else (.allow_squash_merge | tostring) end),',
    '  "allow_merge_commit=" + (if .allow_merge_commit == null then "" else (.allow_merge_commit | tostring) end),',
    '  "allow_rebase_merge=" + (if .allow_rebase_merge == null then "" else (.allow_rebase_merge | tostring) end),',
    '  "delete_branch_on_merge=" + (if .delete_branch_on_merge == null then "" else (.delete_branch_on_merge | tostring) end),',
    '  "squash_merge_commit_title=" + (.squash_merge_commit_title // ""),',
    '  "squash_merge_commit_message=" + (.squash_merge_commit_message // ""),',
    '  "has_discussions=" + (if .has_discussions == null then "" else (.has_discussions | tostring) end),',
    '  "has_projects=" + (if .has_projects == null then "" else (.has_projects | tostring) end),',
    '  "secret_scanning=" + (.security_and_analysis.secret_scanning.status // ""),',
    '  "push_protection=" + (.security_and_analysis.secret_scanning_push_protection.status // "")',
    '] | .[]',
    sep = "\n"
  )
  res <- gh(c("api", sprintf("repos/%s", repo), "--jq", jq))
  if (res$ok) parse_kv_lines(res$out) else list()
}

read_bool_endpoint <- function(endpoint, jq = NULL) {
  res <- gh(c("api", endpoint, if (!is.null(jq)) c("--jq", jq)))
  if (res$ok) {
    if (is.null(jq)) return("enabled")
    val <- trimws(paste(res$out, collapse = "\n"))
    return(if (identical(val, "true")) "enabled" else if (identical(val, "false")) "disabled" else "unknown")
  }
  if (grepl("404", res$err, fixed = TRUE)) "disabled" else "unknown"
}

read_pages_state <- function(repo) {
  res <- gh(c("api", sprintf("repos/%s/pages", repo), "--jq", '.build_type // ""'))
  if (res$ok) {
    val <- trimws(paste(res$out, collapse = "\n"))
    return(list(exists = TRUE, value = if (nzchar(val)) val else "unknown"))
  }
  if (grepl("404", res$err, fixed = TRUE)) list(exists = FALSE, value = "disabled") else list(exists = NA, value = "unknown")
}

split_csv <- function(x) if (nzchar(x %||% "")) strsplit(x, ",", fixed = TRUE)[[1]] else character()

read_ruleset_state <- function(repo, branch, wanted_checks) {
  res <- gh(c("api", sprintf("repos/%s/rulesets?includes_parents=false", repo), "--jq", '.[] | [.id, .target, .enforcement, .name] | join("|")'))
  if (!res$ok) {
    err <- if (nzchar(res$err)) res$err else "could not list rulesets"
    return(list(status = "error", current = sprintf("unknown (%s)", err), error = err, full_match = FALSE))
  }
  detail_jq <- paste(
    '[',
    '  "include=" + ((.conditions.ref_name.include // []) | join(",")),',
    '  "exclude=" + ((.conditions.ref_name.exclude // []) | join(",")),',
    '  "bypass=" + ((.bypass_actors // []) | map("\\(.actor_type):\\(.actor_id):\\(.bypass_mode)") | sort | join(",")),',
    '  "types=" + ((.rules // []) | map(.type) | join(",")),',
    '  "approvals=" + (([(.rules // [])[] | select(.type == "pull_request") | .parameters.required_approving_review_count][0] // "") | tostring),',
    '  "merge_methods=" + (([(.rules // [])[] | select(.type == "pull_request") | .parameters.allowed_merge_methods][0] // []) | sort | join(",")),',
    '  "checks=" + (([(.rules // [])[] | select(.type == "required_status_checks") | .parameters.required_status_checks][0] // []) | map(.context) | join(","))',
    '] | .[]',
    sep = "\n"
  )
  wanted_rules <- c("deletion", "non_fast_forward", "pull_request", if (length(wanted_checks) > 0L) "required_status_checks")
  default_refs <- c("~DEFAULT_BRANCH", "~ALL", paste0("refs/heads/", branch))
  for (line in res$out[nzchar(res$out)]) {
    parts <- regmatches(line, regexec("^([0-9]+)\\|([^|]+)\\|([^|]+)\\|(.*)$", line))[[1]]
    if (length(parts) < 5L || !identical(parts[3], "branch")) next
    id <- parts[2]
    enforcement <- parts[4]
    name <- parts[5]
    detail <- gh(c("api", sprintf("repos/%s/rulesets/%s", repo, id), "--jq", detail_jq))
    if (!detail$ok) {
      err <- if (nzchar(detail$err)) detail$err else sprintf('could not read ruleset "%s" (#%s)', name, id)
      return(list(status = "error", current = sprintf('unknown (could not read "%s": %s)', name, err), error = err, full_match = FALSE))
    }
    kv <- parse_kv_lines(detail$out)
    include <- split_csv(kv$include)
    if (!any(include %in% default_refs)) next
    types <- split_csv(kv$types)
    lacks <- setdiff(wanted_rules, types)
    checks <- split_csv(kv$checks)
    wanted_unique <- unique(wanted_checks)
    checks_ok <- if (length(wanted_unique) > 0L) {
      "required_status_checks" %in% types && length(checks) == length(wanted_unique) && setequal(checks, wanted_unique)
    } else {
      !"required_status_checks" %in% types
    }
    full_match <- identical(enforcement, "active") && identical(kv$exclude, "") &&
      identical(kv$bypass, "RepositoryRole:5:pull_request") && length(lacks) == 0L &&
      identical(kv$approvals, "0") && identical(kv$merge_methods, "squash") && checks_ok
    lacks_text <- if (length(lacks) > 0L) sprintf("lacks %s", paste(lacks, collapse = ", ")) else "has all wanted rules"
    note <- sprintf('existing "%s" (enforcement=%s, %s); left as is, change on GitHub under Settings, Rules', name, enforcement, lacks_text)
    return(list(status = "existing", name = name, enforcement = enforcement, lacks = lacks, current = note, full_match = full_match))
  }
  list(status = "absent", current = "absent", full_match = FALSE)
}

ruleset_summary <- function(checks) {
  checks_text <- if (length(checks) > 0L) paste(checks, collapse = ", ") else "none"
  sprintf(
    "active, default branch, block force push & deletion, PR (0 approvals, squash only), admin bypass (pull request only), checks: %s",
    checks_text
  )
}

ruleset_payload <- function(checks) {
  rules <- list(
    list(type = "deletion"),
    list(type = "non_fast_forward"),
    list(
      type = "pull_request",
      parameters = list(
        required_approving_review_count = 0L, dismiss_stale_reviews_on_push = FALSE,
        require_code_owner_review = FALSE, require_last_push_approval = FALSE,
        required_review_thread_resolution = FALSE, allowed_merge_methods = list("squash")
      )
    )
  )
  if (length(checks) > 0L) {
    rules[[length(rules) + 1L]] <- list(
      type = "required_status_checks",
      parameters = list(
        strict_required_status_checks_policy = FALSE, do_not_enforce_on_create = FALSE,
        required_status_checks = lapply(checks, function(name) list(context = name))
      )
    )
  }
  list(
    name = ruleset_name, target = "branch", enforcement = "active",
    conditions = list(ref_name = list(include = list("~DEFAULT_BRANCH"), exclude = list())),
    bypass_actors = list(list(actor_id = 5L, actor_type = "RepositoryRole", bypass_mode = "pull_request")),
    rules = rules
  )
}

# --- Planning, applying, reading back -----------------------------------------------------------------------------

format_merge_methods <- function(general) {
  keys <- c("allow_squash_merge", "allow_merge_commit", "allow_rebase_merge")
  if (!all(vapply(keys, function(k) nzchar(general[[k]] %||% ""), logical(1)))) return("unknown")
  on <- c("squash", "merge", "rebase")[vapply(keys, function(k) identical(general[[k]], "true"), logical(1))]
  if (length(on) == 0L) "none" else if (identical(on, "squash")) "squash only" else paste(on, collapse = ", ")
}

format_bool_field <- function(val) {
  if (identical(val, "true")) "enabled" else if (identical(val, "false")) "disabled" else "unknown"
}

setting_item <- function(id, label, current, wanted, matches, private_reason = NULL, skip_reason = NULL, group = id) {
  list(id = id, label = label, current = current, wanted = wanted, matches = isTRUE(matches),
    private_reason = private_reason, skip_reason = skip_reason, group = group)
}

collect_repo_settings <- function(ctx) {
  general <- if (ctx$connected) read_repo_general(ctx$repo) else list()
  merge_current <- format_merge_methods(general)
  title_val <- general$squash_merge_commit_title %||% ""
  msg_val <- general$squash_merge_commit_message %||% ""
  squash_current <- if (nzchar(title_val) && nzchar(msg_val)) sprintf("%s / %s", title_val, msg_val) else "unknown"
  delete_current <- format_bool_field(general$delete_branch_on_merge)
  discussions_current <- format_bool_field(general$has_discussions)
  projects_current <- format_bool_field(general$has_projects)
  alerts_current <- if (ctx$connected) read_bool_endpoint(sprintf("repos/%s/vulnerability-alerts", ctx$repo)) else "unknown"
  updates_current <- if (ctx$connected) {
    read_bool_endpoint(sprintf("repos/%s/automated-security-fixes", ctx$repo), 'if .enabled == null then "" else (.enabled | tostring) end')
  } else "unknown"
  immutable_current <- if (ctx$connected) {
    read_bool_endpoint(sprintf("repos/%s/immutable-releases", ctx$repo), 'if .enabled == null then "" else (.enabled | tostring) end')
  } else "unknown"

  ruleset_info <- if (ctx$connected && ctx$public) {
    read_ruleset_state(ctx$repo, ctx$branch, ctx$checks)
  } else {
    list(status = "unknown", current = "unknown", full_match = FALSE)
  }
  secret_current <- if (ctx$public && nzchar(general$secret_scanning %||% "")) general$secret_scanning else "unknown"
  push_current <- if (ctx$public && nzchar(general$push_protection %||% "")) general$push_protection else "unknown"
  vuln_current <- if (ctx$connected && ctx$public) {
    read_bool_endpoint(sprintf("repos/%s/private-vulnerability-reporting", ctx$repo), 'if .enabled == null then "" else (.enabled | tostring) end')
  } else "unknown"
  pages_info <- if (ctx$connected && ctx$public && ctx$has_pkgdown) read_pages_state(ctx$repo) else list(exists = NA, value = "unknown")

  priv <- function(reason) if (!ctx$public) reason else NULL
  items <- list(
    setting_item("merge_methods", "Merge methods", merge_current, "squash only", identical(merge_current, "squash only"), group = "repo_general"),
    setting_item("squash_format", "Squash merge commit format", squash_current, "PR_TITLE / PR_BODY", identical(squash_current, "PR_TITLE / PR_BODY"), group = "repo_general"),
    setting_item("delete_branch", "Delete branch on merge", delete_current, "enabled", identical(delete_current, "enabled"), group = "repo_general"),
    setting_item("discussions", "Discussions", discussions_current, "enabled", identical(discussions_current, "enabled"), group = "repo_general"),
    setting_item("projects", "Projects", projects_current, "disabled", identical(projects_current, "disabled"), group = "repo_general"),
    setting_item("dependabot_alerts", "Dependabot alerts", alerts_current, "enabled", identical(alerts_current, "enabled"), group = "dependabot_alerts"),
    setting_item("dependabot_updates", "Dependabot security updates", updates_current, "enabled", identical(updates_current, "enabled"), group = "dependabot_updates"),
    setting_item("secret_scanning", "Secret scanning", secret_current, "enabled", identical(secret_current, "enabled"),
      private_reason = priv("GitHub Free only includes secret scanning on public repositories"), group = "security_analysis"),
    setting_item("push_protection", "Secret scanning push protection", push_current, "enabled", identical(push_current, "enabled"),
      private_reason = priv("GitHub Free only includes push protection on public repositories"), group = "security_analysis"),
    setting_item("vulnerability_reporting", "Private vulnerability reporting", vuln_current, "enabled", identical(vuln_current, "enabled"),
      private_reason = priv("private vulnerability reporting is only available on public repositories"), group = "vulnerability_reporting"),
    setting_item("immutable_releases", "Immutable releases", immutable_current, "enabled", identical(immutable_current, "enabled"), group = "immutable_releases"),
    setting_item("pages", "Pages build type", pages_info$value, "workflow", identical(pages_info$value, "workflow"),
      private_reason = if (!ctx$public && ctx$has_pkgdown) "GitHub Free does not support GitHub Pages on private repositories" else NULL,
      skip_reason = if (!ctx$has_pkgdown) "no .github/workflows/pkgdown.yaml" else NULL, group = "pages")
  )
  list(items = items, ruleset = ruleset_info, pages_exists = pages_info$exists,
    ruleset_private = priv("GitHub Free does not support branch rulesets on private repositories"))
}

applicable_items <- function(items) Filter(function(x) is.null(x$private_reason) && is.null(x$skip_reason), items)

print_skipped <- function(state) {
  for (item in Filter(function(x) is.null(x$private_reason) && !is.null(x$skip_reason), state$items)) {
    cat(sprintf("- %s: skipped (%s)\n", item$label, item$skip_reason))
  }
  priv <- Filter(function(x) !is.null(x$private_reason), state$items)
  if (!is.null(state$ruleset_private) || length(priv) > 0L) {
    cat("\nLeft out for a private repository (refused on GitHub's free plan):\n")
    if (!is.null(state$ruleset_private)) cat(sprintf('- Ruleset "%s": %s\n', ruleset_name, state$ruleset_private))
    for (item in priv) cat(sprintf("- %s: %s\n", item$label, item$private_reason))
  }
}

print_dry_run <- function(ctx, state) {
  vis <- if (!ctx$connected) "public (not connected)" else if (ctx$public) "public" else "private"
  cat(if (ctx$connected) sprintf("Repository settings for %s (%s):\n", ctx$repo, vis) else sprintf("Repository settings (dry run, %s):\n", vis))
  if (ctx$public) {
    if (identical(state$ruleset$status, "existing")) {
      cat(sprintf("- Ruleset: %s\n", state$ruleset$current))
    } else {
      cat(sprintf('- Ruleset "%s": current: %s; wanted: %s\n', ruleset_name, state$ruleset$current, ruleset_summary(ctx$checks)))
    }
  }
  for (item in applicable_items(state$items)) {
    cat(sprintf("- %s: current: %s; wanted: %s\n", item$label, item$current, item$wanted))
  }
  print_skipped(state)
  cat("Nothing was changed. Run with --yes to apply.\n")
}

apply_repo_settings <- function(ctx, state) {
  items <- applicable_items(state$items)
  needs <- function(group) any(vapply(items, function(item) item$group == group && !item$matches, logical(1)))
  errors <- list()
  record <- function(group, res) if (!res$ok) errors[[group]] <<- if (nzchar(res$err)) res$err else "request failed"

  if (ctx$public) {
    if (identical(state$ruleset$status, "error")) {
      errors$ruleset <- state$ruleset$error
    } else if (identical(state$ruleset$status, "absent")) {
      record("ruleset", gh_api_json("POST", sprintf("repos/%s/rulesets", ctx$repo), ruleset_payload(ctx$checks)))
      kit_pause(0.5)
    }
  }
  if (needs("repo_general")) {
    record("repo_general", gh_api_json("PATCH", sprintf("repos/%s", ctx$repo), list(
      allow_squash_merge = TRUE, allow_merge_commit = FALSE, allow_rebase_merge = FALSE,
      delete_branch_on_merge = TRUE, squash_merge_commit_title = "PR_TITLE",
      squash_merge_commit_message = "PR_BODY", has_discussions = TRUE, has_projects = FALSE
    )))
    kit_pause(0.5)
  }
  if (needs("dependabot_alerts")) {
    record("dependabot_alerts", gh_api_json("PUT", sprintf("repos/%s/vulnerability-alerts", ctx$repo)))
    kit_pause(0.5)
  }
  if (needs("dependabot_updates")) {
    record("dependabot_updates", gh_api_json("PUT", sprintf("repos/%s/automated-security-fixes", ctx$repo)))
    kit_pause(0.5)
  }
  if (needs("security_analysis")) {
    record("security_analysis", gh_api_json("PATCH", sprintf("repos/%s", ctx$repo), list(
      security_and_analysis = list(secret_scanning = list(status = "enabled"), secret_scanning_push_protection = list(status = "enabled"))
    )))
    kit_pause(0.5)
  }
  if (needs("vulnerability_reporting")) {
    record("vulnerability_reporting", gh_api_json("PUT", sprintf("repos/%s/private-vulnerability-reporting", ctx$repo)))
    kit_pause(0.5)
  }
  if (needs("immutable_releases")) {
    record("immutable_releases", gh_api_json("PUT", sprintf("repos/%s/immutable-releases", ctx$repo)))
    kit_pause(0.5)
  }
  if (needs("pages")) {
    endpoint <- sprintf("repos/%s/pages", ctx$repo)
    payload <- list(build_type = "workflow")
    res <- if (isTRUE(state$pages_exists)) gh_api_json("PUT", endpoint, payload) else {
      first <- gh_api_json("POST", endpoint, payload)
      if (!first$ok && grepl("409", first$err, fixed = TRUE)) gh_api_json("PUT", endpoint, payload) else first
    }
    record("pages", res)
    kit_pause(0.5)
  }
  errors
}

print_read_back <- function(ctx, before, after, errors) {
  cat(sprintf("Applied repository settings to %s (%s). Read-back:\n", ctx$repo, if (ctx$public) "public" else "private"))
  failed <- character()
  if (ctx$public) {
    rs_err <- errors$ruleset %||% after$ruleset$error
    if (!is.null(rs_err) || identical(after$ruleset$status, "error")) {
      why <- if (identical(before$ruleset$status, "error")) {
        sprintf("failed (%s); nothing created", rs_err)
      } else if (!is.null(errors$ruleset)) {
        sprintf("apply failed (%s)", errors$ruleset)
      } else {
        sprintf("read-back failed (%s)", rs_err %||% after$ruleset$current)
      }
      cat(sprintf('- Ruleset "%s": %s\n', ruleset_name, why))
      failed <- c(failed, sprintf('Ruleset "%s"', ruleset_name))
    } else if (identical(before$ruleset$status, "existing")) {
      cat(sprintf("- Ruleset: %s\n", after$ruleset$current))
    } else if (identical(after$ruleset$status, "existing") && isTRUE(after$ruleset$full_match)) {
      cat(sprintf('- Ruleset "%s": ok (%s)\n', ruleset_name, ruleset_summary(ctx$checks)))
    } else {
      cat(sprintf('- Ruleset "%s": did not take (current: %s; wanted: %s)\n', ruleset_name, after$ruleset$current, ruleset_summary(ctx$checks)))
      failed <- c(failed, sprintf('Ruleset "%s"', ruleset_name))
    }
  }
  for (item in applicable_items(after$items)) {
    err <- errors[[item$group]]
    if (item$matches) {
      cat(sprintf("- %s: ok (%s)\n", item$label, item$wanted))
    } else {
      detail <- if (!is.null(err)) sprintf("apply error: %s; ", err) else ""
      cat(sprintf("- %s: did not take (%scurrent: %s; wanted: %s)\n", item$label, detail, item$current, item$wanted))
      failed <- c(failed, item$label)
    }
  }
  print_skipped(after)
  if (length(failed) > 0L) {
    message("Some settings did not take: ", paste(failed, collapse = ", "), ".")
    return(1L)
  }
  cat("All applied settings took.\n")
  0L
}

# --- Entry point --------------------------------------------------------------------------------------------------

cmd_repo_settings <- function(args) {
  if (wants_help(args)) {
    cat(
      "Usage: Rscript cli/launchr.R repo-settings [options]",
      "",
      "Shows, and with --yes applies, the GitHub repository settings for the current package.",
      "Creates a default-branch ruleset only when none exists on the repository; leaves any",
      "existing default-branch ruleset untouched. On a private repository, skips settings",
      "GitHub's free plan refuses.",
      "Options:",
      "  --yes                  Apply the settings and read each one back (default: dry run)",
      "  --repo owner/name      Target GitHub repository (default: current remote)",
      "  --help, -h             Show this help and exit",
      sep = "\n"
    )
    return(0L)
  }
  if (!file.exists("DESCRIPTION")) {
    message("Run this from the package's folder.")
    return(1L)
  }
  rm(list = ls(kit_cache), envir = kit_cache)
  found <- tryCatch(find_repo(args), usage_error = function(e) { message(conditionMessage(e)); NULL })
  if (is.null(found)) return(1L)
  apply_now <- has_flag(args, "yes")
  if (!found$connected) {
    cat(found$why, "\n")
    if (apply_now) {
      message("Nothing was changed, because there is no repository to change.")
      return(1L)
    }
  }
  ctx <- list(
    connected = found$connected,
    repo = if (found$connected) found$repo else "",
    branch = if (found$connected) found$branch else "main",
    public = if (found$connected) identical(found$visibility, "PUBLIC") else TRUE,
    checks = package_summary_checks(),
    has_pkgdown = file.exists(file.path(".github", "workflows", "pkgdown.yaml"))
  )
  before <- collect_repo_settings(ctx)
  if (!apply_now) {
    print_dry_run(ctx, before)
    return(0L)
  }
  errors <- apply_repo_settings(ctx, before)
  after <- collect_repo_settings(ctx)
  print_read_back(ctx, before, after, errors)
}
