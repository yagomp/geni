#!/bin/bash
# Run with bash scripts/test-pre-commit.sh. Only the temporary index contains test values.
set -eo pipefail
hook="$(cd "$(dirname "$0")" && pwd)/pre-commit.sh"
fixture=$(mktemp -d "${TMPDIR:-/tmp}/geni-hook.XXXXXX")
trap 'rm -rf -- "${fixture:?}"' EXIT
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES
cd "$fixture"
git init -q
git config core.hooksPath /dev/null
git config user.name 'Hook test'
git config user.email 'test@example.invalid'

fail() { echo "FAIL: $1" >&2; exit 1; }
scan() {
  status=0
  output=$(bash "$hook" 2>&1) || status=$?
}
blocked() {
  scan
  [[ $status == 1 && $output == *"$1"* ]] || fail "expected a block for $1"
  [[ $output != *"$2"* ]] || fail 'the hook echoed staged content'
}

printf -v digits '%036d' 0
sample="ghp_$digits"
scan
[[ $status == 0 ]] || fail 'empty index'
printf 'safe\n' > file
git add -- file
printf '%s\n' "$sample" > file
scan
[[ $status == 0 ]] || fail 'unstaged changes must be ignored'
git commit --no-gpg-sign -qm base

git add -- file
printf 'safe again\n' > file
blocked 'GitHub personal token' "$sample"
git add -- file
printf '%s\n' "$sample" > 'a space.swift'
git add -- 'a space.swift'
blocked 'GitHub personal token' "$sample"
git rm -qf -- 'a space.swift'

# Cross the batch boundary. A binary match follows a NUL and the filename contains a newline.
for ((i = 0; i < 270; i++)); do printf '%d\n' "$i" > "part-$i"; done
git add -- part-*
odd=$'z\n[*].bin'
printf 'image\000%s\n' "$sample" > "$odd"
git --literal-pathspecs add -- "$odd"
blocked 'GitHub personal token' "$sample"
git --literal-pathspecs rm -qf -- "$odd"

# Duplicate staged objects and multiple rules in one file still get their own diagnostics.
printf '%s\n' "AKIA${digits:0:16}" "sk-$digits" "ghs_$digits" "BEGIN RSA PRIVATE"" KEY" \
  "MIGHAgEAMBMGByqGSM49Ag""EGCCqGSM49AwEHBG0wawIBAQ" > first
cp first second
git add -- first second
blocked 'AWS Access Key' "$digits"
for file in first second; do
  for rule in 'AWS Access Key' 'Generic secret key' 'GitHub app token' 'Private key' 'App Store Connect p8 key'; do
    [[ $output == *"in $file (pattern: $rule)"* ]] || fail "missing rule $rule on $file"
  done
done
git rm -qf -- first second
ln -s "$sample" link
git add -- link
blocked 'GitHub personal token' "$sample"
git rm -qf -- link

mkdir scripts
printf '%s\n' "$sample" > scripts/pre-commit.sh
git add -- scripts/pre-commit.sh
git rm -qf -- file
scan
[[ $status == 0 ]] || fail 'deletion, clean files and the hook itself'
# A Git lookup failure must not be mistaken for a clean scan.
printf -v missing '%040d' 1
git update-index --add --cacheinfo "100644,$missing,missing-blob"
scan
[[ $status != 0 ]] || fail 'an unreadable staged object must stop a commit'
echo 'Staged scan tests passed.'
