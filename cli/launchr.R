#!/usr/bin/env Rscript
# launchR's command line. All the work is in the functions under R/; this file only starts them.
#
#   Rscript cli/launchr.R new mypkg       create a package; asks its questions, or --yes --owner NAME [--plan a-d] (README.md lists the flags)
#   Rscript cli/launchr.R gate [mode]     run the quality gate in the current package
#   Rscript cli/launchr.R github-setup    show, then make, the GitHub changes (--dry-run, --yes, --repo owner/name,
#                                         --remove-other-labels, --root ISSUE, --no-root)
#   Rscript cli/launchr.R repo-settings   show, then apply, repository settings; leaves an existing ruleset as is (--yes, --repo owner/name)
#   Rscript cli/launchr.R eject           copy launchR's CI into the current package
#   Add --help to any command for its options.

script <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1])
cli_dir <- dirname(normalizePath(script))
for (file in list.files(file.path(cli_dir, "R"), pattern = "[.]R$", full.names = TRUE)) sys.source(file, envir = globalenv())
options(kit.root = dirname(cli_dir))

status <- kit_main(commandArgs(TRUE))
quit(save = "no", status = status)
