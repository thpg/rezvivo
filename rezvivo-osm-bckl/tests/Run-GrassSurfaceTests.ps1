param(
    [string]$OutputDirectory = (Join-Path $env:TEMP 'rezvivo-grass-tests'),
    [string]$Compiler = 'fpc',
    [string]$EngineRoot = $env:CASTLE_ENGINE_PATH,
    [string]$ResponseFile = ''
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$app = Join-Path $repo 'rezvivo-osm-bckl'
$units = Join-Path $OutputDirectory 'units'
New-Item -ItemType Directory -Force -Path $units | Out-Null
# Test the production worker implementation with private checks in the same unit.
$source = Get-Content -LiteralPath (Join-Path $repo 'Osm3d\Osm3dRenderGrass.pas') -Raw -Encoding UTF8
$source = $source.Replace('implementation', 'procedure RunGrassSurfaceTests;' + [Environment]::NewLine + 'implementation')
$checks = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'GrassSurfaceChecks.inc') -Raw -Encoding UTF8
# Check the same PrepareGrassTileSource and AdoptSource used by streaming.
$source = $source.Replace('initialization SunDirection', $checks + [Environment]::NewLine + 'initialization SunDirection')
[IO.File]::WriteAllText((Join-Path $OutputDirectory 'Osm3dRenderGrass.pas'), $source, [Text.UTF8Encoding]::new($false))
$argsList = @('-MObjFPC','-Scghi','-O2','-gl','-gh',('-FU'+$units),('-FE'+$OutputDirectory),('-Fu'+$OutputDirectory),('-Fi'+(Join-Path $repo 'Osm3d')))
# Use the source tree of the engine used by this checkout. Lazarus' old
# precompiled package need not contain the game's shadow API.
$response = Join-Path $app 'castle-engine-output\performance-release\release.rsp'
if ($ResponseFile) { $response = $ResponseFile }
if (Test-Path -LiteralPath $response) {
    $argsList += Get-Content -LiteralPath $response -Encoding UTF8 | Where-Object { $_ -cmatch '^-F[ui]' }
} else {
    $dirs = @($app,(Join-Path $app 'code'))
    foreach ($dir in @('Osm3d','tree-editor\core','tree-editor\render','TerrainGenerator','Bikeparametric','Mcp')) {
        $dirs += Join-Path $repo $dir
    }
    $dirs += (Get-ChildItem -LiteralPath (Join-Path $EngineRoot 'src') -Directory -Recurse).FullName
    foreach ($dir in $dirs) { $argsList += '-Fu'+$dir; $argsList += '-Fi'+$dir }
}
$argsList += '-Fu'+$OutputDirectory
$argsList += (Join-Path $PSScriptRoot 'GrassSurfaceTests.pas')
& $Compiler @argsList
if ($LASTEXITCODE -ne 0) { throw 'Grass tests did not compile' }
$priorHeap = $env:HEAPTRC
try {
    $env:HEAPTRC = 'log=heap.log'
    Push-Location -LiteralPath (Get-Item -LiteralPath $OutputDirectory).FullName
    try { & (Join-Path $OutputDirectory 'GrassSurfaceTests.exe') }
    finally { Pop-Location }
} finally { $env:HEAPTRC = $priorHeap }
if ($LASTEXITCODE -ne 0) { throw 'Grass tests failed' }
