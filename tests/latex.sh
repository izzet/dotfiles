#!/bin/sh
# Compiles tests/latex/sample.tex to a PDF with the LaTeX the latex tag installs:
# latexmk with TeX Live where there is one, tectonic otherwise. It needs the
# tag installed and, unlike the other suites, a network for tectonic.
set -eu
# shellcheck source-path=SCRIPTDIR source=helpers.sh
. "$(dirname "$0")/helpers.sh"

echo "== syntax"
sh -n tests/latex.sh
if have shellcheck; then shellcheck -x --severity=warning tests/latex.sh; fi

echo "== sample.tex compiles to a PDF"
cp tests/latex/sample.tex tests/latex/refs.bib "$t/"
cd "$t"
if command -v latexmk >/dev/null 2>&1 && command -v pdflatex >/dev/null 2>&1; then
    engine=latexmk
    # nonstopmode and a timeout: a missing package must fail here, not wait.
    timeout 600 latexmk -pdf -interaction=nonstopmode -halt-on-error sample.tex >build.log 2>&1 ||
        { tail -30 build.log >&2; fail "latexmk failed"; }
    if grep -q 'Citation .* undefined' sample.log; then fail "citation unresolved after the last pass"; fi
    if grep -q 'Reference .* undefined' sample.log; then fail "reference unresolved after the last pass"; fi
elif have tectonic; then
    engine=tectonic
    timeout 600 tectonic -X compile sample.tex >build.log 2>&1 ||
        { tail -30 build.log >&2; fail "tectonic failed"; }
else
    exit 0
fi
[ -s sample.pdf ] || fail "$engine produced no sample.pdf"
[ "$(head -c 4 sample.pdf)" = '%PDF' ] || fail "sample.pdf is not a PDF"
echo "compiled with $engine"

echo "All latex checks passed"
