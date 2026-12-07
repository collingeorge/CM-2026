<#
.SYNOPSIS
  ShortWatch step 1: ingest the complete openFDA drug shortage set.

.DESCRIPTION
  Pulls every record from api.fda.gov/drug/shortages.json, caches the raw
  response to data/shortages-raw.json, and writes a dated baseline summary.

  The endpoint does not support count= faceting, so this pages with skip and
  aggregates locally. No API key is used and no contact details are sent.

.NOTES
  Re-runnable. Each run writes a dated snapshot so the baseline can be diffed
  over time, which is what the change-log surface is built from later.
#>
[CmdletBinding()]
param(
    [string]$DataDir = (Join-Path $PSScriptRoot 'data'),
    [int]$PageSize = 1000
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$Endpoint = 'https://api.fda.gov/drug/shortages.json'
$RunDate  = (Get-Date).ToString('yyyy-MM-dd')

if (-not (Test-Path $DataDir)) { New-Item -ItemType Directory -Path $DataDir -Force | Out-Null }

Write-Host "ShortWatch ingest - $RunDate" -ForegroundColor Cyan

# --- Pull page 0 to learn the total and the dataset's own last_updated -------
$first = Invoke-RestMethod -Uri "${Endpoint}?limit=1" -TimeoutSec 60
$total       = [int]$first.meta.results.total
$lastUpdated = $first.meta.last_updated

Write-Host "  endpoint reports $total records, dataset last updated $lastUpdated"

# --- Page through the full set ----------------------------------------------
$records = [System.Collections.Generic.List[object]]::new()
for ($skip = 0; $skip -lt $total; $skip += $PageSize) {
    $uri = "${Endpoint}?limit=$PageSize&skip=$skip"
    Write-Host "  fetching skip=$skip ..." -NoNewline
    $page = Invoke-RestMethod -Uri $uri -TimeoutSec 120
    foreach ($r in $page.results) { $records.Add($r) }
    Write-Host " got $($page.results.Count) (running total $($records.Count))"
    Start-Sleep -Milliseconds 300   # stay well inside the public rate limit
}

if ($records.Count -ne $total) {
    Write-Warning "Retrieved $($records.Count) records but endpoint reported $total."
}

# --- Cache the raw set ------------------------------------------------------
$rawPath = Join-Path $DataDir 'shortages-raw.json'
$records | ConvertTo-Json -Depth 8 | Set-Content -Path $rawPath -Encoding utf8
Write-Host "  cached raw -> $rawPath"

# --- Baseline aggregation ---------------------------------------------------
function Get-Counts {
    param($Items, [string]$Field, [int]$Top = 0)
    $g = $Items | Group-Object -Property $Field | Sort-Object Count -Descending
    if ($Top -gt 0) { $g = $g | Select-Object -First $Top }
    $o = [ordered]@{}
    foreach ($x in $g) {
        $key = if ([string]::IsNullOrWhiteSpace($x.Name)) { '(blank)' } else { $x.Name }
        $o[$key] = $x.Count
    }
    $o
}

$current = @($records | Where-Object { $_.status -eq 'Current' })

$withNdc = @($current | Where-Object {
    $_.PSObject.Properties.Name -contains 'package_ndc' -and
    -not [string]::IsNullOrWhiteSpace($_.package_ndc)
}).Count

$baseline = [ordered]@{
    run_date              = $RunDate
    source                = $Endpoint
    dataset_last_updated  = $lastUpdated
    records_reported      = $total
    records_retrieved     = $records.Count
    by_status             = Get-Counts $records 'status'
    by_dosage_form        = Get-Counts $records 'dosage_form' 12
    by_therapeutic_category = Get-Counts $records 'therapeutic_category' 15
    top_companies         = Get-Counts $records 'company_name' 15
    top_generics          = Get-Counts $records 'generic_name' 15
    distinct_companies    = (@($records | Group-Object company_name)).Count
    distinct_generics     = (@($records | Group-Object generic_name)).Count
    current_total         = $current.Count
    current_with_ndc      = $withNdc
}

# Concentration: share of all records held by the top five companies
$topFive = ($records | Group-Object company_name | Sort-Object Count -Descending |
            Select-Object -First 5 | Measure-Object -Property Count -Sum).Sum
$baseline['top5_company_records'] = $topFive
$baseline['top5_company_share']   = [math]::Round($topFive / $records.Count, 4)

$basePath = Join-Path $DataDir "baseline-$RunDate.json"
$baseline | ConvertTo-Json -Depth 6 | Set-Content -Path $basePath -Encoding utf8
Write-Host "  baseline -> $basePath" -ForegroundColor Green

# --- Console report ---------------------------------------------------------
Write-Host ""
Write-Host "BASELINE $RunDate (dataset $lastUpdated)" -ForegroundColor Cyan
Write-Host ("  records            {0}" -f $records.Count)
foreach ($k in $baseline.by_status.Keys) {
    Write-Host ("    {0,-22} {1}" -f $k, $baseline.by_status[$k])
}
Write-Host ("  injections         {0}" -f $baseline.by_dosage_form['INJECTION'])
Write-Host ("  distinct companies {0}" -f $baseline.distinct_companies)
Write-Host ("  distinct generics  {0}" -f $baseline.distinct_generics)
Write-Host ("  top-5 concentration {0} of {1} = {2:P1}" -f `
    $topFive, $records.Count, $baseline.top5_company_share)
Write-Host ("  Current records carrying an NDC: {0} / {1}" -f $withNdc, $current.Count)
