# Let MiKTeX install the packages a document needs while it compiles. Left at
# its default it asks in a window, which stalls latexmk, pdflatex and agents.
# install.ps1 runs this after it installs MiKTeX; a MiKTeX that was already
# there is not touched.
$ErrorActionPreference = 'Stop'

& initexmf '--set-config-value=[MPM]AutoInstall=1'
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
