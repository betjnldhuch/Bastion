param([Parameter(Mandatory)][string]$Destination, [string]$Python = 'python')
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path "$PSScriptRoot\..\..").Path
$view = Join-Path $Destination 'ui'
New-Item -ItemType Directory -Force $view, "$Destination\fonts" | Out-Null
Copy-Item "$repo\mobile\launcher\app\src\main\assets\ui\*" $view -Recurse -Force
Copy-Item "$repo\launcher\fonts\RussoOne-Regular.ttf" "$Destination\fonts"
Copy-Item "$repo\client-mods\map\preview.png" "$view\atlas.png"
Copy-Item "$repo\launcher\source\loadscreens\vinewood_sunset.jpg" "$view\arrival.jpg"
Copy-Item "$PSScriptRoot\ui\desktop.*" $view
& $Python "$repo\client-mods\tools\export_map_markers.py" --out $view
if ($LASTEXITCODE -ne 0) { throw 'Bastion map export failed' }
$page = Get-Content -LiteralPath "$view\index.html" -Raw -Encoding utf8
if (!$page.Contains('</body>')) { throw 'Bastion UI has no body' }
$page = $page.Replace('</body>', '<link rel="stylesheet" href="desktop.css"><script src="map-markers.js"></script><script src="desktop.js"></script></body>')
[IO.File]::WriteAllText((Resolve-Path "$view\index.html").Path, $page, [Text.UTF8Encoding]::new($false))
