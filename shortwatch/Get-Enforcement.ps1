<#
.SYNOPSIS
  ShortWatch step 5: ingest drug recall enforcement and attach it to corporate
  parents.

.DESCRIPTION
  The spec wanted FDA inspection classifications (NAI / VAI / OAI) as the
  primary enforcement signal, because an Official Action Indicated finding at a
  plant is the strongest available predictor of a supply interruption. That data
  is NOT reachable from an unauthenticated client:

    - api-datadashboard.fda.gov requires credentials from FDA's OII Unified
      Logon, which this project will not hold.
    - The Data Dashboard's own "Download Inspections Dataset" is a Qlik Sense
      export bound to a browser session, not a static URL.

  So this uses what IS openly published: openFDA drug/enforcement, which carries
  every drug recall with its Class I / II / III classification, the recalling
  firm, and the stated reason. 18,202 records in total.

  A recall is a weaker signal than an OAI classification - it is downstream of
  the problem rather than upstream of it - and the report says so.

  Pulls the whole window once and matches client-side rather than issuing one
  query per firm, which is both faster and far kinder to the API.
#>
[CmdletBinding()]
param(
    [string]$DataDir   = (Join-Path $PSScriptRoot 'data'),
    [string]$RulesPath = (Join-Path $PSScriptRoot 'reference\labeler-rules.json'),
    [int]$YearsBack    = 3
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$Endpoint = 'https://api.fda.gov/drug/enforcement.json'
$RunDate  = (Get-Date).ToString('yyyy-MM-dd')
$from     = (Get-Date).AddYears(-$YearsBack).ToString('yyyyMMdd')
$to       = (Get-Date).ToString('yyyyMMdd')

$rules       = Get-Content $RulesPath -Raw | ConvertFrom-Json
$parentRules = $rules.parent_map.rules

function Resolve-Parent {
    param([string]$Name)
    if ([string]::IsNullOrWhiteSpace($Name)) { return $null }
    foreach ($r in $parentRules) { if ($Name -like "*$($r.match)*") { return $r.parent } }
    $n = $Name
    foreach ($suf in @(', Inc.',' Inc.',', LLC',' LLC',', Ltd.',' Ltd.',' Limited',
                       ', Corp.',' Corp.',' Corporation',', L.P.',' L.P.',' USA',' US')) {
        $n = [regex]::Replace($n, [regex]::Escape($suf) + '\s*$', '', 'IgnoreCase')
    }
    $n.Trim()
}

Write-Host "Enforcement ingest - recalls $from to $to" -ForegroundColor Cyan

$search = "report_date:[$from+TO+$to]"
$first  = Invoke-RestMethod -Uri "${Endpoint}?search=$search&limit=1" -TimeoutSec 60
$total  = [int]$first.meta.results.total
Write-Host "  $total drug recall records in window (dataset updated $($first.meta.last_updated))"

$records = [System.Collections.Generic.List[object]]::new()
for ($skip = 0; $skip -lt $total -and $skip -lt 26000; $skip += 1000) {
    $page = Invoke-RestMethod -Uri "${Endpoint}?search=$search&limit=1000&skip=$skip" -TimeoutSec 120
    foreach ($r in $page.results) { $records.Add($r) }
    Write-Host ("  fetched {0}/{1}" -f $records.Count, $total)
    Start-Sleep -Milliseconds 300
}

# --- Attach to parents ------------------------------------------------------
$byParent = @{}
foreach ($r in $records) {
    $p = Resolve-Parent ([string]$r.recalling_firm)
    if (-not $p) { continue }
    if (-not $byParent.ContainsKey($p)) {
        $byParent[$p] = [System.Collections.Generic.List[object]]::new()
    }
    $byParent[$p].Add([ordered]@{
        classification   = [string]$r.classification
        recall_number    = [string]$r.recall_number
        firm             = [string]$r.recalling_firm
        product          = [string]$r.product_description
        reason           = [string]$r.reason_for_recall
        report_date      = [string]$r.report_date
        initiation_date  = [string]$r.recall_initiation_date
        status           = [string]$r.status
        voluntary        = [string]$r.voluntary_mandated
    })
}

$parents = @($byParent.Keys | ForEach-Object {
    $list = $byParent[$_]
    [pscustomobject]@{
        parent        = $_
        total         = $list.Count
        class_i       = @($list | Where-Object { $_.classification -eq 'Class I' }).Count
        class_ii      = @($list | Where-Object { $_.classification -eq 'Class II' }).Count
        class_iii     = @($list | Where-Object { $_.classification -eq 'Class III' }).Count
        ongoing       = @($list | Where-Object { $_.status -eq 'Ongoing' }).Count
        recalls       = @($list | Sort-Object { $_.report_date } -Descending | Select-Object -First 25)
    }
} | Sort-Object @{ Expression = 'class_i'; Descending = $true },
                @{ Expression = 'total';   Descending = $true })

$out = [ordered]@{
    run_date      = $RunDate
    source        = $Endpoint
    window_from   = $from
    window_to     = $to
    records_total = $records.Count
    note          = 'FDA inspection classifications (NAI/VAI/OAI) are not included: the Data Dashboard API requires FDA OII credentials and its dataset download is a session-bound Qlik export. Recalls are a weaker, downstream signal.'
    parents       = $parents
}
$outPath = Join-Path $DataDir "enforcement-$RunDate.json"
$out | ConvertTo-Json -Depth 8 | Set-Content -Path $outPath -Encoding utf8

Write-Host "`nWrote $outPath" -ForegroundColor Green
Write-Host ("  {0} recalls mapped to {1} corporate parents" -f $records.Count, $parents.Count)
Write-Host "`nPARENTS WITH THE MOST CLASS I RECALLS" -ForegroundColor Cyan
foreach ($p in ($parents | Select-Object -First 12)) {
    Write-Host ("  I={0,-3} II={1,-4} III={2,-3}  {3}" -f $p.class_i, $p.class_ii, $p.class_iii, $p.parent)
}
