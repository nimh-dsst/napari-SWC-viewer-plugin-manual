#!/usr/bin/env bash
set -euo pipefail

die() {
    printf 'push-overleaf: %s\n' "$*" >&2
    exit 1
}

repo_root=$(git rev-parse --show-toplevel 2>/dev/null) || die "run this script from a Git worktree"
repo_root=$(cd "$repo_root" && pwd -P)
cd "$repo_root"

python_cmd=${PYTHON:-python3}
command -v "$python_cmd" >/dev/null 2>&1 || die "$python_cmd is required on PATH"

resolve_from_root() {
    "$python_cmd" - "$repo_root" "$1" <<'PY'
from pathlib import Path
import sys

root = Path(sys.argv[1])
candidate = Path(sys.argv[2]).expanduser()
if not candidate.is_absolute():
    candidate = root / candidate
print(candidate.resolve())
PY
}

remote=${OVERLEAF_REMOTE:-overleaf}
remote_branch=${OVERLEAF_BRANCH:-master}
publish_branch=${OVERLEAF_PUBLISH_BRANCH:-overleaf-publish}
source_path=$(resolve_from_root "${OVERLEAF_LATEX_SRC:-latex}")
worktree_path=$(resolve_from_root "${OVERLEAF_WORKTREE:-.overleaf-publish}")

[[ "$remote" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || die "invalid OVERLEAF_REMOTE name"
git check-ref-format "refs/heads/$remote_branch" >/dev/null 2>&1 || die "invalid OVERLEAF_BRANCH"
git check-ref-format "refs/heads/$publish_branch" >/dev/null 2>&1 || die "invalid OVERLEAF_PUBLISH_BRANCH"

[[ "$source_path" == "$repo_root/"* ]] || die "OVERLEAF_LATEX_SRC must be inside the repository"
[[ "$worktree_path" == "$repo_root/"* ]] || die "OVERLEAF_WORKTREE must be inside the repository"
[[ "$worktree_path" != "$repo_root" ]] || die "publishing worktree cannot be the repository root"
[[ "$worktree_path" != "$repo_root/.git" && "$worktree_path" != "$repo_root/.git/"* ]] || \
    die "publishing worktree cannot be inside .git"
if [[ "$worktree_path" == "$source_path" ||
      "$worktree_path" == "$source_path/"* ||
      "$source_path" == "$worktree_path/"* ]]; then
    die "publishing worktree and LaTeX source must not overlap"
fi

source_relative=${source_path#"$repo_root/"}
worktree_relative=${worktree_path#"$repo_root/"}
git check-ignore -q -- "$worktree_relative/" || \
    die "OVERLEAF_WORKTREE must be ignored by the main repository"

git remote get-url "$remote" >/dev/null 2>&1 || die "Git remote '$remote' is not configured"
if [[ -n "$(git status --porcelain --untracked-files=all)" ]]; then
    die "main worktree is dirty; commit or stash all changes before publishing"
fi

source_commit=$(git rev-parse HEAD)
if [[ -n "${EXPECTED_SOURCE_COMMIT:-}" && "$source_commit" != "$EXPECTED_SOURCE_COMMIT" ]]; then
    die "HEAD no longer matches the commit already pushed to GitHub"
fi

required_files=(main.tex article.tex preamble.tex metadata.tex paperpile.bib)
for required_file in "${required_files[@]}"; do
    [[ -f "$source_path/$required_file" ]] || die "missing source file: $source_path/$required_file"
    git cat-file -e "HEAD:$source_relative/$required_file" 2>/dev/null || \
        die "$source_relative/$required_file is not committed at HEAD"
done
for required_directory in figures tables; do
    [[ -d "$source_path/$required_directory" ]] || die "missing source directory: $source_path/$required_directory"
done

printf 'Fetching %s/%s before publication...\n' "$remote" "$remote_branch"
git fetch "$remote" "$remote_branch"
remote_ref="refs/remotes/$remote/$remote_branch"
git show-ref --verify --quiet "$remote_ref" || die "fetched branch is unavailable as $remote_ref"
remote_commit=$(git rev-parse "$remote_ref")

registered=0
while IFS= read -r worktree_line; do
    if [[ "$worktree_line" == "worktree $worktree_path" ]]; then
        registered=1
        break
    fi
done < <(git worktree list --porcelain)

if [[ "$registered" -eq 1 ]]; then
    [[ -d "$worktree_path" ]] || die "registered publishing worktree is missing on disk"
    actual_root=$(git -C "$worktree_path" rev-parse --show-toplevel 2>/dev/null) || \
        die "publishing path is not a usable Git worktree"
    actual_root=$(cd "$actual_root" && pwd -P)
    [[ "$actual_root" == "$worktree_path" ]] || die "publishing worktree resolved to an unexpected path"
    current_branch=$(git -C "$worktree_path" symbolic-ref --quiet --short HEAD) || \
        die "publishing worktree has a detached HEAD"
    [[ "$current_branch" == "$publish_branch" ]] || \
        die "publishing worktree is on '$current_branch', expected '$publish_branch'"
    [[ -z "$(git -C "$worktree_path" status --porcelain --untracked-files=all)" ]] || \
        die "publishing worktree has uncommitted changes"

    local_commit=$(git -C "$worktree_path" rev-parse HEAD)
    if [[ "$local_commit" != "$remote_commit" ]]; then
        git merge-base --is-ancestor "$local_commit" "$remote_commit" || \
            die "local publishing branch contains commits not present on Overleaf"
        git -C "$worktree_path" merge --ff-only "$remote_ref"
    fi
else
    [[ ! -e "$worktree_path" && ! -L "$worktree_path" ]] || \
        die "publishing path exists but is not a registered Git worktree"
    if git worktree list --porcelain | grep -Fqx "branch refs/heads/$publish_branch"; then
        die "publishing branch is already checked out in another worktree"
    fi

    if git show-ref --verify --quiet "refs/heads/$publish_branch"; then
        local_commit=$(git rev-parse "refs/heads/$publish_branch")
        if [[ "$local_commit" != "$remote_commit" ]]; then
            git merge-base --is-ancestor "$local_commit" "$remote_commit" || \
                die "local publishing branch contains commits not present on Overleaf"
            git branch -f "$publish_branch" "$remote_ref"
        fi
        git worktree add "$worktree_path" "$publish_branch"
    else
        git worktree add -b "$publish_branch" "$worktree_path" "$remote_ref"
    fi
fi

staging_root=$(mktemp -d)
cleanup() {
    rm -rf -- "$staging_root"
}
trap cleanup EXIT

committed_source="$staging_root/source"
publish_source="$staging_root/publish"
mkdir -p "$committed_source" "$publish_source"
git archive --format=tar "HEAD:$source_relative" | tar -xf - -C "$committed_source"

for required_file in "${required_files[@]}"; do
    cp "$committed_source/$required_file" "$publish_source/$required_file"
done
for required_directory in figures tables; do
    mkdir -p "$publish_source/$required_directory"
    rsync -a --exclude='.gitkeep' \
        "$committed_source/$required_directory/" "$publish_source/$required_directory/"
done

printf '%s\n' \
    'main.pdf' \
    '*.aux' \
    '*.log' \
    '*.out' \
    '*.bbl' \
    '*.blg' \
    '*.bcf' \
    '*.run.xml' \
    '*.synctex.gz' \
    '*.fls' \
    '*.fdb_latexmk' \
    '*.toc' \
    '*.lof' \
    '*.lot' \
    '*.xdv' > "$publish_source/.gitignore"

rsync -a --delete --exclude='.git' "$publish_source/" "$worktree_path/"
git -C "$worktree_path" add -A

if git -C "$worktree_path" diff --cached --quiet; then
    printf 'Overleaf already matches source commit %s; nothing to publish.\n' "$source_commit"
    exit 0
fi

git -C "$worktree_path" commit -m "Publish manuscript snapshot from ${source_commit:0:12}"
git -C "$worktree_path" push "$remote" "HEAD:refs/heads/$remote_branch"
printf 'Published source commit %s to %s/%s.\n' "$source_commit" "$remote" "$remote_branch"
