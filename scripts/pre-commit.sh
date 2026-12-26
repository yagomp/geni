#!/bin/bash
# Scan the staged blobs, including binary assets, without copying their contents into the shell.
# Install via: bash scripts/install-hooks.sh
set -eo pipefail
export LC_ALL=C

patterns=()
labels=()
terms=()
rule() {
  patterns+=("$1")
  labels+=("$2")
  terms+=(-e "$1")
}
rule 'AKIA[0-9A-Z]{16}' 'AWS Access Key'
rule 'sk-[a-zA-Z0-9]{32,}' 'Generic secret key'
rule 'ghp_[a-zA-Z0-9]{36}' 'GitHub personal token'
rule 'ghs_[a-zA-Z0-9]{36}' 'GitHub app token'
rule 'BEGIN RSA PRIVATE KEY|BEGIN EC PRIVATE KEY|BEGIN OPENSSH PRIVATE KEY' 'Private key'
rule 'MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQ' 'App Store Connect p8 key'

# With blob IDs as arguments, -l returns only IDs, never the matching lines. Search all
# patterns together on the common clean path. Only a hit needs per-rule diagnostics.
scan_batch() {
  local hits rc i k
  if hits=$(git grep --threads=1 --no-color --no-textconv -a -l -E "${terms[@]}" "${objects[@]}" --); then
    found=1
    for i in "${!objects[@]}"; do
      [[ "$hits" == *"${objects[i]}"* ]] || continue
      for k in "${!patterns[@]}"; do
        if git grep --threads=1 --no-textconv -a -q -E -e "${patterns[k]}" "${objects[i]}" --; then
          printf 'SECRET DETECTED in %q (pattern: %s)\n' "${files[i]}" "${labels[k]}"
        else
          rc=$?
          [[ $rc == 1 ]] || return "$rc"
        fi
      done
    done
  else
    rc=$?
    # Only 1 means no match. Any other Git failure must stop the commit.
    [[ $rc == 1 ]] || return "$rc"
  fi
}

scan_index() {
  local header file mode object found=0
  local -a objects=() files=()
  while IFS= read -r -d '' header; do
    IFS= read -r -d '' file || return 2
    # --raw -z --no-renames gives a header and one literal path. Gitlinks are commits.
    read -r _ mode _ object _ <<< "$header"
    [[ $mode == 160000 || $file == scripts/pre-commit.sh ]] && continue
    objects+=("$object")
    files+=("$file")
    if (( ${#objects[@]} == 256 )); then
      scan_batch
      objects=()
      files=()
    fi
  done
  if (( ${#objects[@]} )); then scan_batch; fi
  if (( found )); then
    echo 'Commit blocked. Remove secrets before committing.'
    exit 1
  fi
}

git diff --cached --raw --no-abbrev --no-renames --no-ext-diff --diff-filter=ACMT -z -- | scan_index
