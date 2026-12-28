[CmdletBinding()]
param([ValidateSet('debug','release')][string]$Configuration = 'debug')

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$image = 'swift:6.1.2-noble'
$inputs = 'Package.swift','Core','CoreTests','Fixtures'
$mounts = foreach ($item in $inputs) {
    $source = (Resolve-Path -LiteralPath (Join-Path $root $item)).Path
    '--mount'
    "type=bind,src=$source,dst=/work/$item,readonly"
}
$cases = Import-Csv -LiteralPath (Join-Path $root 'Fixtures/ENV06-cases.csv') -Encoding UTF8
$expected = @($cases | Where-Object layer -eq 'W' | ForEach-Object id | Sort-Object)
if ($expected.Count -ne 16) { throw 'Expected the frozen W01-W16 catalog.' }

$folder = Join-Path $root 'artifacts/S00-W'
New-Item -ItemType Directory -Path $folder -Force | Out-Null
$log = Join-Path $folder ("{0}-{1}.log" -f $Configuration, (Get-Date -Format 'yyyyMMdd-HHmmss-fff'))
# Keep stderr diagnostics and use the exit status of the test process.
docker run --rm --network none --pull=never @mounts -w /work $image swift test --scratch-path /tmp/build -c $Configuration -Xswiftc -warnings-as-errors *> $log
$status = $LASTEXITCODE
$lines = Get-Content -LiteralPath $log
$lines | Select-Object -Last 10
Write-Output "Log: $log"
if ($status -ne 0) { throw "Swift test exited with $status" }

$passed = @($lines | ForEach-Object {
    if ($_ -match "Test Case '.*\.test(W[0-9]{2})[^']*' passed") { $Matches[1] }
} | Sort-Object)
if (($passed -join ',') -ne ($expected -join ',')) { throw 'Missing or duplicate W results.' }
if ($lines -match "Test Case .* (skipped|failed)") { throw 'Skipped or failed tests.' }
Write-Output "Verified: $passed"
