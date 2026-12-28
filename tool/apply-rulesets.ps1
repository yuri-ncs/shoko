# Preview by default. Use -Apply to create missing rulesets on GitHub.
param([switch]$Apply)

$ErrorActionPreference = 'Stop'
$endpoint = 'repos/yuri-ncs/shoko/rulesets'
$folder = Join-Path $PSScriptRoot '../.github/rulesets'

if ($Apply) {
    $existing = gh api --hostname github.com $endpoint --paginate --jq '.[].name'
    if ($LASTEXITCODE -ne 0) { throw 'Cannot read GitHub rulesets. Check the plan and admin access.' }
}

foreach ($file in 'master-history.json', 'master-reviews.json') {
    $path = Join-Path $folder $file
    $ruleset = Get-Content -Raw -LiteralPath $path | ConvertFrom-Json
    if (-not $Apply) {
        $ruleset | ConvertTo-Json -Depth 10
        continue
    }
    if ($existing -contains $ruleset.name) {
        Write-Warning "Already exists. Verify manually in Settings > Rules > Rulesets. $($ruleset.name)"
        continue
    }
    gh api --hostname github.com $endpoint --method POST --input $path --jq '.name, .enforcement'
    if ($LASTEXITCODE -ne 0) { throw "Could not create $($ruleset.name)" }
}
