SHELL := /bin/bash

-include config.mk

PYTHON ?= python3
PAPERPILE_URL ?= REPLACE_ME
PAPERPILE_BIB ?= latex/paperpile.bib
PDF_NAME ?= manuscript.pdf
OVERLEAF_REMOTE ?= overleaf
OVERLEAF_BRANCH ?= master
OVERLEAF_PUBLISH_BRANCH ?= overleaf-publish
OVERLEAF_WORKTREE ?= $(CURDIR)/.overleaf-publish
OVERLEAF_LATEX_SRC ?= $(CURDIR)/latex

export PYTHON
export PAPERPILE_URL PAPERPILE_BIB PDF_NAME
export OVERLEAF_REMOTE OVERLEAF_BRANCH OVERLEAF_PUBLISH_BRANCH
export OVERLEAF_WORKTREE OVERLEAF_LATEX_SRC

.PHONY: help doctor update-refs check-refs compile release-pdf clean push-overleaf push-all

help: ## List targets and configuration
	@printf '%s\n' \
	  'Portable manuscript targets:' \
	  '  make doctor         Check required local tools' \
	  '  make update-refs    Refresh PAPERPILE_BIB from PAPERPILE_URL' \
	  '  make check-refs     Check citation and bibliography keys' \
	  '  make compile        Build latex/main.pdf with Tectonic and Biber' \
	  '  make release-pdf    Copy latex/main.pdf to PDF_NAME intentionally' \
	  '  make clean          Remove known LaTeX auxiliary files' \
	  '  make push-overleaf  Publish the current clean commit to Overleaf' \
	  '  make push-all       Push origin first, then publish the same commit' \
	  '' \
	  'Configuration (environment, command line, or ignored config.mk):' \
	  '  PAPERPILE_URL            required only by update-refs' \
	  '  PAPERPILE_BIB            latex/paperpile.bib' \
	  '  PDF_NAME                 manuscript.pdf' \
	  '  OVERLEAF_REMOTE          overleaf' \
	  '  OVERLEAF_BRANCH          master' \
	  '  OVERLEAF_PUBLISH_BRANCH  overleaf-publish' \
	  '  OVERLEAF_WORKTREE        $(CURDIR)/.overleaf-publish' \
	  '  OVERLEAF_LATEX_SRC       $(CURDIR)/latex'

doctor: ## Check local tool availability
	@missing=0; \
	for command_name in curl "$(PYTHON)" tectonic biber git rsync tar; do \
		if command -v "$$command_name" >/dev/null 2>&1; then \
			printf 'found:   %s\n' "$$command_name"; \
		else \
			printf 'MISSING: %s\n' "$$command_name"; \
			missing=1; \
		fi; \
	done; \
	if [ "$$missing" -ne 0 ]; then \
		printf '%s\n' 'Install missing tools and ensure they are discoverable on PATH.'; \
	fi; \
	exit "$$missing"

update-refs: ## Download and atomically update the Paperpile snapshot
	@"$(PYTHON)" scripts/update_bibliography.py --output "$(PAPERPILE_BIB)"

check-refs: ## Validate manuscript citations and bibliography keys
	@"$(PYTHON)" scripts/check_bibliography.py latex "$(PAPERPILE_BIB)"

compile: check-refs ## Compile from latex/ so paths match Overleaf
	@command -v tectonic >/dev/null 2>&1 || { printf '%s\n' 'tectonic is required; run make doctor.' >&2; exit 1; }
	@command -v biber >/dev/null 2>&1 || { printf '%s\n' 'biber is required; run make doctor.' >&2; exit 1; }
	@cd latex && \
		tectonic --keep-intermediates --keep-logs main.tex && \
		biber main && \
		tectonic --keep-intermediates --keep-logs main.tex

release-pdf: compile ## Intentionally create a descriptively named PDF
	@cp latex/main.pdf "$(PDF_NAME)"
	@printf 'Copied latex/main.pdf to %s\n' "$(PDF_NAME)"

clean: ## Remove only known LaTeX auxiliary files
	@rm -f \
		latex/main.aux latex/main.bbl latex/main.bcf latex/main.blg \
		latex/main.fdb_latexmk latex/main.fls latex/main.lof latex/main.log \
		latex/main.lot latex/main.out latex/main.run.xml latex/main.synctex.gz \
		latex/main.toc latex/main.xdv

push-overleaf: check-refs ## Publish a flat snapshot; does not update references
	@./scripts/push_overleaf.sh

push-all: ## Push GitHub first, then the identical commit to Overleaf
	@set -eu; \
	if [ -n "$$(git status --porcelain --untracked-files=all)" ]; then \
		printf '%s\n' 'Refusing to publish: the main worktree is dirty.' >&2; \
		exit 1; \
	fi; \
	"$(PYTHON)" scripts/check_bibliography.py latex "$(PAPERPILE_BIB)"; \
	branch=$$(git symbolic-ref --quiet --short HEAD) || { \
		printf '%s\n' 'Refusing to publish from a detached HEAD.' >&2; \
		exit 1; \
	}; \
	source_commit=$$(git rev-parse HEAD); \
	git push origin "HEAD:refs/heads/$$branch"; \
	if [ "$$(git rev-parse HEAD)" != "$$source_commit" ] || \
	   [ -n "$$(git status --porcelain --untracked-files=all)" ]; then \
		printf '%s\n' 'Repository changed after the GitHub push; refusing Overleaf publication.' >&2; \
		exit 1; \
	fi; \
	EXPECTED_SOURCE_COMMIT="$$source_commit" ./scripts/push_overleaf.sh
