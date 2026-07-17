# SWC Viewer Plugin Manual

This repository uses GitHub as the source of truth for a portable LaTeX
manuscript. Paperpile supplies bibliography metadata, while Overleaf receives a
generated flat publishing snapshot. The only authoritative manuscript source
is [`latex/`](latex/); do not create duplicate manuscript or bibliography files
at the repository root.

## Repository layout

```text
latex/                    Canonical manuscript and committed bibliography
  main.tex                Document entry point
  preamble.tex            Packages and biblatex/Biber configuration
  metadata.tex            Title, authors, and date
  article.tex             Manuscript body
  paperpile.bib            Reviewed Paperpile export snapshot
  figures/                 Compile-ready generated figures
  tables/                  Compile-ready generated tables
scripts/                  Bibliography checks and Overleaf publishing
results/                  Reproducibility outputs not needed by LaTeX
docs/                     Supporting project documentation
```

## Local setup and compilation

Install `curl`, Python 3, Tectonic, Biber, Git, `rsync`, and `tar`, with each
command discoverable on `PATH`. Check the environment with:

```bash
make doctor
```

Validate the bibliography and compile from the repository root with:

```bash
make check-refs
make compile
```

`make compile` runs Tectonic and Biber from inside `latex/` and produces the
ignored build artifact `latex/main.pdf`. It never downloads bibliography data.
If a descriptively named PDF should be reviewed and intentionally committed,
run `make release-pdf`; it copies the build to `PDF_NAME`, which defaults to
`manuscript.pdf`.

## Paperpile bibliography

Paperpile is the editable source for reference metadata.
`latex/paperpile.bib` is the committed, reproducible snapshot consumed by
LaTeX. Obtain the dynamic BibTeX export URL from Paperpile, treat it like a
potentially sensitive sharing URL, and provide it without committing it:

```bash
PAPERPILE_URL='https://REPLACE_ME' make update-refs
```

For repeated use, put it in an ignored `config.mk`:

```make
PAPERPILE_URL := https://REPLACE_ME
```

`make update-refs` requires a real, non-placeholder URL. It downloads to a
temporary file beside `PAPERPILE_BIB`, validates the export, normalizes escaped
underscores only in `doi` and `url` fields, and atomically replaces the snapshot.
It does not commit anything. Correct durable metadata problems in Paperpile;
do not hand-edit generated records as the long-term fix.

`make check-refs` reports missing citation keys, duplicate BibTeX keys, and
informational uncited entries. Missing and duplicate keys fail the check.

## GitHub and Overleaf configuration

Configure remotes locally; replace both placeholders with the actual project
URLs. Adding a remote does not publish anything.

```bash
git remote add origin <github-url>
git remote add overleaf <overleaf-git-url>
```

The publishing defaults can be overridden through the environment, the `make`
command line, or ignored `config.mk`:

```make
OVERLEAF_REMOTE := overleaf
OVERLEAF_BRANCH := master
OVERLEAF_PUBLISH_BRANCH := overleaf-publish
OVERLEAF_WORKTREE := .overleaf-publish
OVERLEAF_LATEX_SRC := latex
```

In Overleaf, set the main document to `main.tex` at the project root. Use a
current TeX Live compiler such as pdfLaTeX; the committed `biblatex`
configuration selects Biber with `backend=biber`. The local Tectonic build and
the flat Overleaf project therefore resolve the same relative manuscript paths.

Publishing is intentionally one-way: the clean, committed `latex/` snapshot is
flattened into an ignored publishing worktree, committed on
`overleaf-publish`, and pushed normally to `overleaf/master`. The script never
force-pushes and never fetches Paperpile. It bases each snapshot on the latest
Overleaf history, so remote edits remain recoverable in Git history, but the
next publication replaces their file contents. Inspect and port wanted web
editor changes into `latex/` before publishing.

## Author workflow

After changing references in Paperpile:

```bash
make update-refs
git diff -- latex/paperpile.bib
make check-refs
make compile

# Review, then commit the manuscript and bibliography together
git add latex/
git commit -m "Update manuscript and references"

# Only when explicitly ready to publish
make push-all
```

For prose-only changes, omit `make update-refs` and use the existing committed
bibliography. `make push-all` refuses a dirty tree, validates references, pushes
the current branch to `origin`, and only then publishes that same commit to
Overleaf. Use `make push-overleaf` only when the GitHub push has already been
handled separately.
