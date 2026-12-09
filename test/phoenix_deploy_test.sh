#!/usr/bin/env bash
set -euo pipefail

project_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
test_root=$(mktemp -d "$project_root/.tmp-phoenix-deploy-test.XXXXXX")
trap 'rm -rf "$test_root"' EXIT
mkdir -p "$test_root/bin"
unset BASH_ENV

# fj is a stub that only records its arguments: nothing is dispatched.
cat >"$test_root/bin/fj" <<SH
#!/usr/bin/env bash
echo "\$*" >"$test_root/fj.log"
SH
chmod +x "$test_root/bin/fj"
export PATH="$test_root/bin:$PATH"
fail() { printf '%s\n' "$1" >&2; exit "${2-1}"; }
export -f fail

export GIT_CONFIG_GLOBAL="$test_root/gitconfig" GIT_CONFIG_NOSYSTEM=1
git config --global alias.b 'rev-parse --abbrev-ref HEAD'
git config --global user.name test
git config --global user.email test@example.test
git init -q --bare "$test_root/origin.git"
git init -q -b master "$test_root/app"
cd "$test_root/app"
mkdir -p .forgejo/workflows
touch mix.exs .forgejo/workflows/deploy.yml
git add . && git commit -qm init
git remote add origin "$test_root/origin.git"
git push -q origin master
git switch -qc feature
git push -q origin feature

# expect <fj arguments or "refused"> <text in the output> [deploy options]
expect() {
  local want=$1 text=$2 out actual
  shift 2
  rm -f "$test_root/fj.log"
  out=$(echo y | bash "$project_root/bin/utilities/phoenix/deploy" "$@" 2>&1) || true
  actual=$(cat "$test_root/fj.log" 2>/dev/null || echo refused)
  if [[ $actual != "$want" || $out != *"$text"* ]]; then
    printf 'deploy %s\nExpected: %s (%s)\nActual:   %s\n%s\n' "$*" "$want" "$text" "$actual" "$out" >&2
    exit 1
  fi
}

expect 'actions dispatch deploy.yml feature' 'branch `feature` to staging'
expect 'actions dispatch deploy.yml master' 'branch `master` to production' --production
expect 'actions dispatch deploy.yml feature' 'branch `feature` to staging' --staging --branch feature
expect refused 'Only master deploys to production' --production --branch feature
expect refused 'master only deploys to production' --staging --branch master
expect refused 'is not on origin' --branch unpushed

git commit -q --allow-empty -m local
expect 'actions dispatch deploy.yml feature' 'WARNING: local feature'

git switch -q master
expect 'actions dispatch deploy.yml master' 'branch `master` to production'
echo 'phoenix deploy passed'
