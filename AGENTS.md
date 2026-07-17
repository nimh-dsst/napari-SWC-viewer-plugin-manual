# Portable Manuscript Repository Instructions

## Purpose and scope

This file is a portable specification for building and maintaining a LaTeX
manuscript repository that uses:

- GitHub as the canonical source repository;
- Paperpile as the bibliography manager;
- a committed `paperpile.bib` snapshot for reproducible builds;
- Tectonic plus Biber for local compilation; and
- a dedicated, flat publishing worktree for Overleaf Git integration.

These instructions apply to the entire repository.

If this file is copied into an otherwise fresh repository, scaffold the setup
described below when the user asks to initialize or set up the manuscript. If
the repository already contains a manuscript or build workflow, inspect it
first and preserve it. Do not silently restructure an existing project merely
because it differs from this template; migrate it only when the user explicitly
asks.

## Core design

Maintain one authoritative manuscript tree:

```text
repository/
├── AGENTS.md
├── README.md
├── Makefile
├── .gitignore
├── latex/
│   ├── main.tex
│   ├── preamble.tex
│   ├── metadata.tex
│   ├── article.tex
│   ├── paperpile.bib
│   ├── figures/
│   └── tables/
├── scripts/
│   ├── push_overleaf.sh
│   └── check_bibliography.py
├── results/
└── docs/
```

`latex/` is the only authoritative manuscript source. Never maintain duplicate
copies of `main.tex`, `article.tex`, `preamble.tex`, `metadata.tex`, or
`paperpile.bib` at the repository root. Overleaf's required flat layout is a
generated publishing snapshot, not a second source tree.

Generated tables and figures needed to compile the paper must live under
`latex/tables/` and `latex/figures/` and should normally be committed so that
Overleaf and fresh clones can compile without access to private analysis data.
Analysis outputs that are useful for reproducibility belong in `results/`.

## Configuration values

Use configurable values rather than machine- or person-specific paths. Support
these variables in the Makefile and publishing script:

```text
PAPERPILE_URL          Dynamic Paperpile BibTeX export URL
PAPERPILE_BIB          Default: latex/paperpile.bib
PDF_NAME               Default: manuscript.pdf
OVERLEAF_REMOTE        Default: overleaf
OVERLEAF_BRANCH        Default: master
OVERLEAF_PUBLISH_BRANCH Default: overleaf-publish
OVERLEAF_WORKTREE      Default: .overleaf-publish under the repository root
OVERLEAF_LATEX_SRC     Default: latex under the repository root
```

Do not hardcode a virtual environment, home directory, username, Overleaf
project ID, access token, or password. Treat the Paperpile export URL as a
potentially sensitive sharing URL. Prefer passing it through the environment or
an ignored local `config.mk`. Only commit a real Paperpile URL if the user
explicitly wants it versioned and understands the repository's visibility.

If required project-specific values are unknown during scaffolding, use clear
`REPLACE_ME` placeholders and document them in the README instead of guessing.

## LaTeX architecture

`latex/main.tex` is the document entry point. It should load the other source
files and print the bibliography:

```tex
\documentclass[11pt,letterpaper]{article}
\input{preamble.tex}
\input{metadata.tex}

\begin{document}
\maketitle
\input{article.tex}
\printbibliography
\end{document}
```

Configure Paperpile in `latex/preamble.tex` with `biblatex` and Biber. Use this
as the default unless the manuscript's journal template requires something
else:

```tex
\usepackage[
    backend=biber,
    style=science,
    maxcitenames=2,
    maxbibnames=99,
    sorting=none,
    doi=true,
    url=false
]{biblatex}
\addbibresource{paperpile.bib}
```

Load `hyperref` after `biblatex`. Keep citations in `article.tex` keyed to the
citekeys emitted by Paperpile. Do not invent a parallel `references.bib` file.

Use Tectonic plus Biber for the default local build, but discover both from
`PATH`; do not assume a particular installation directory. The `compile` target
must compile from inside `latex/` so its paths match Overleaf's flat snapshot.
Copy or rename Tectonic's `main.pdf` to the configured `PDF_NAME` only when the
user wants a descriptive committed PDF.

## Paperpile integration

Paperpile is the editable source for bibliography metadata.
`latex/paperpile.bib` is a committed export snapshot and the only bibliography
file consumed by LaTeX.

Implement `make update-refs` with the following behavior:

1. Require a non-placeholder `PAPERPILE_URL`.
2. Download with `curl -fsSL` to a temporary file in the destination directory.
3. Verify the download is nonempty and contains at least one BibTeX entry.
4. In `doi` and `url` fields only, replace Paperpile's escaped `\_` with `_`.
   Preserve escapes in titles and all other fields.
5. Atomically replace `latex/paperpile.bib` only after validation succeeds.
6. Leave the resulting change visible for review and commit; never commit it
   automatically.

Do not fetch Paperpile implicitly during compilation or Overleaf publishing.
Fetching once, reviewing the diff, and committing the snapshot keeps local,
GitHub, and Overleaf builds reproducible.

Do not hand-edit generated bibliography records as a durable fix. Correct bad
metadata in Paperpile, or add a documented deterministic post-processing rule
when Paperpile's export itself requires repair.

Provide `make check-refs`, backed by `scripts/check_bibliography.py`, which uses
only the Python standard library and reports:

- every citation key used by the manuscript but missing from
  `latex/paperpile.bib`;
- duplicate BibTeX keys; and
- optionally, bibliography entries that are currently uncited.

Missing or duplicate keys must make the check exit nonzero. Uncited entries are
informational unless the user requests stricter behavior.

## Overleaf publishing model

GitHub is canonical. Overleaf is a rendered collaboration/publishing target.
Publish a flat snapshot of `latex/` through a separate worktree and branch:

```text
development branch on GitHub
          |
          | exact committed latex/ snapshot
          v
local overleaf-publish worktree/branch
          |
          v
overleaf/master
```

Do not push the full development branch directly to Overleaf. Do not merge
Overleaf's flat branch into the development branch. Do not force-push to
Overleaf.

The publishing script must:

1. Use `set -euo pipefail`.
2. Resolve the repository root and all source/worktree paths explicitly.
3. Refuse to proceed if the `overleaf` remote is missing, required source files
   are missing, the main worktree is dirty, or the publishing directory resolves
   to the repository root or another unsafe path.
4. Fetch the configured Overleaf branch.
5. Create or reuse an ignored `.overleaf-publish` Git worktree, based on the
   latest `overleaf/master` history.
6. Replace only the contents of that validated publishing worktree.
7. Copy `main.tex`, `article.tex`, `preamble.tex`, `metadata.tex`, and
   `paperpile.bib` from `latex/` to the publishing root.
8. Copy `latex/figures/` and `latex/tables/` recursively.
9. Add a minimal publishing `.gitignore` for LaTeX auxiliary files and
   `main.pdf`.
10. Commit the snapshot only when it differs from Overleaf's current branch.
11. Push `HEAD` to the configured Overleaf branch with a normal, non-force push.

The publishing script must not download Paperpile data. It publishes the exact
bibliography snapshot already reviewed and committed on the development branch.

The flat Overleaf snapshot should contain only files needed to compile the
paper. Do not include analysis code, raw data, credentials, local configuration,
or repository documentation unless the user explicitly requests it.

Manual edits made in the Overleaf web editor will be replaced by the next
publish. Before publishing, fetch Overleaf and help the user inspect or port any
needed remote edits into `latex/`. Preserve Overleaf history so overwritten work
remains recoverable, but keep the direction of authority explicit.

## Required Make targets

Keep the Makefile small and self-documenting. Provide at least:

```text
make help           List targets and required configuration
make doctor         Check for curl, Python, Tectonic, Biber, Git, and rsync
make update-refs    Refresh the committed Paperpile export working copy
make check-refs     Validate citation and BibTeX keys
make compile        Compile latex/main.tex locally
make clean          Remove only known LaTeX auxiliary files
make push-overleaf  Publish the current clean committed LaTeX snapshot
make push-all       Push GitHub first, then publish the same commit to Overleaf
```

`push-all` must not stage or commit files automatically. It must:

1. require a clean working tree;
2. run bibliography validation;
3. push the current branch to `origin` first; and
4. only after that succeeds, publish the same committed snapshot to Overleaf.

This order ensures GitHub remains the recoverable source of truth if Overleaf
publishing fails.

If the manuscript has data-generation code, add explicit targets such as
`tables`, `figures`, or `results`. Do not make expensive or private-data-dependent
generation an implicit prerequisite of `compile` or publishing.

## Git and ignore rules

At minimum, ignore:

```gitignore
.overleaf-publish/
config.mk
latex/main.pdf
*.aux
*.log
*.out
*.bbl
*.blg
*.bcf
*.run.xml
*.synctex.gz
*.fls
*.fdb_latexmk
*.toc
*.lof
*.lot
*.xdv
.DS_Store
__pycache__/
*.pyc
```

Never commit Overleaf credentials, Git credential files, local environment
files, raw private datasets, or API tokens. Configure remotes locally:

```bash
git remote add origin <github-url>
git remote add overleaf <overleaf-git-url>
```

Adding remotes does not authorize pushing. Do not create remote repositories,
push commits, publish to Overleaf, or otherwise change external state unless the
user asks.

## Normal author workflow

Document this sequence in the README:

```bash
# After changing references in Paperpile
make update-refs
git diff -- latex/paperpile.bib
make check-refs
make compile

# Review, then commit the manuscript and bibliography together
git add latex/
git commit -m "Update manuscript and references"

# When explicitly ready to publish
make push-all
```

If the user is only editing prose and has not changed Paperpile, omit
`make update-refs`; compile and publish the existing committed bibliography.

## Documentation requirements

The README must identify:

- `latex/` as the canonical source;
- the exact local compile command;
- how to obtain and provide `PAPERPILE_URL` without exposing secrets;
- how to configure the GitHub and Overleaf remotes;
- Overleaf's main document (`main.tex` at the Overleaf project root);
- the expected Overleaf compiler/Biber configuration;
- the one-way nature of publishing; and
- the standard update, validation, commit, and publish workflow.

Keep documentation aligned with executable behavior. When changing file names,
Make targets, bibliography behavior, branches, or publishing direction, update
the README and this file in the same change.

## Verification and definition of done

For manuscript or workflow changes, run the narrowest relevant checks. A full
setup is complete when:

- there is only one authoritative manuscript tree;
- `make doctor` explains any missing local tools;
- `make check-refs` passes;
- `make compile` produces a PDF without unresolved citations;
- `paperpile.bib` is committed and no `references.bib` duplicate exists;
- the publishing worktree is ignored;
- the publish script passes a shell syntax check;
- no credentials or personal paths are committed; and
- the README accurately describes the commands that exist.

Do not test external pushes unless the user authorizes publishing. A dry-run or
local structural verification is sufficient when external access is not in
scope.
