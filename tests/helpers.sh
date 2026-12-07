# shellcheck shell=sh
# Shared setup for the tests in this folder. Source it from a test:
#   . "$(dirname "$0")/helpers.sh"
# It moves to the repository root, sets $repo and $t (a temp dir removed on
# exit), and defines fail and have. Tools that are missing are skipped locally
# and are an error when CI=true.

repo=$(cd "$(dirname "$0")/.." && pwd)
cd "$repo"
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
have() {
    command -v "$1" >/dev/null 2>&1 && return 0
    [ "${CI:-}" != true ] || fail "$1 is required in CI"
    echo "skip: no $1"
    return 1
}
