<#
.SYNOPSIS
  ShortWatch step 4: resolve which physical establishments actually make each
  shortage drug.

.DESCRIPTION
  Closes the labeler-is-not-manufacturer gap, which is the whole point of the
  project and the part no public tool does.

  The crosswalk, which does exist but is not obvious:

      drug/ndc  ->  openfda.spl_set_id
                ->  DailyMed SPL document (HL7 v3 XML)
                ->  <assignedOrganization> establishment blocks
                ->  establishment name + DUNS + business operations

  Business operations matter: an establishment that only PACKs or LABELs is not
  a manufacturing dependency, while one that MANUFACTUREs or does API
  MANUFACTURE is. Only the latter count toward plant concentration.

  Worked example found while building this. Hospira's carboplatin injection, a
  current US shortage drug, is labelled by Hospira, Inc. of Lake Forest,
  Illinois and manufactured at Hospira Australia Pty Ltd, DUNS 758967652. The
  labeler tells you nothing about where the supply physically comes from.

.NOTES
  Only the parsed establishment records are cached, not the SPL XML - the
  documents average ~260 KB and there are thousands of them.
  Resumable: re-running skips anything already cached.
#>
[CmdletBinding()]
param(
    [string]$DataDir = (Join-Path $PSScriptRoot 'data'),
    [string[]]$Bands = @('Single supplier','Two suppliers','Concentrated'),
    [int]$ThrottleMs = 250,
    [switch]$AllBands
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$RunDate  = (Get-Date).ToString('yyyy-MM-dd')
$SplCache = Join-Path $DataDir 'spl-cache'
$NdcCache = Join-Path $DataDir 'ndc-cache'
if (-not (Test-Path $SplCache)) { New-Item -ItemType Directory -Path $SplCache -Force | Out-Null }

# Operations that constitute a real manufacturing dependency.
$MakeOps = @('MANUFACTURE','API MANUFACTURE','ACTIVE PHARMACEUTICAL INGREDIENT MANUFACTURE')

function Get-SplEstablishments {
    <#  Returns a wrapper @{ ok; establishments } for one SPL set_id.

        Deliberately NOT an array-or-null return: PowerShell collapses an empty
        array to $null on return, which made "document fetched fine but names no
        establishment" indistinguishable from "fetch failed". That conflation
        produced a reported 29% failure rate when the true rate was zero.
    #>
    param([string]$SetId)

    $cache = Join-Path $SplCache "$SetId.json"
    if (Test-Path $cache) {
        $c = Get-Content $cache -Raw | ConvertFrom-Json
        # A failure record is {ok:false, error:...} with no establishments key at
        # all, and StrictMode throws on reading an absent property. Probe it.
        $ok = $false; $ests = @()
        try { $ok = [bool]$c.ok } catch { $ok = $false }
        if ($ok) { try { $ests = @($c.establishments) } catch { $ests = @() } }
        return @{ ok = $ok; establishments = $ests }
    }

    $uri = "https://dailymed.nlm.nih.gov/dailymed/services/v2/spls/$SetId.xml"
    try {
        $resp = Invoke-WebRequest -Uri $uri -TimeoutSec 90 -MaximumRedirection 3
        $doc  = [xml]$resp.Content
    } catch {
        @{ ok = $false; error = $_.Exception.Message } | ConvertTo-Json |
            Set-Content -Path $cache -Encoding utf8
        return @{ ok = $false; establishments = @() }
    }

    $ns = New-Object System.Xml.XmlNamespaceManager($doc.NameTable)
    $ns.AddNamespace('h','urn:hl7-org:v3')

    $out = [System.Collections.Generic.List[object]]::new()
    foreach ($o in $doc.SelectNodes('//h:assignedOrganization',$ns)) {
        $nmNode = $o.SelectSingleNode('./h:name',$ns)
        $idNode = $o.SelectSingleNode('./h:id',$ns)
        if (-not $nmNode -or -not $idNode) { continue }   # wrapper node, not an establishment

        $ops = @($o.SelectNodes('.//h:performance/h:actDefinition/h:code',$ns) |
                 ForEach-Object { [string]$_.displayName } |
                 Where-Object { $_ } | Sort-Object -Unique)

        $out.Add([ordered]@{
            name = [string]$nmNode.InnerText
            duns = [string]$idNode.extension
            ops  = $ops
        })
    }

    @{ ok = $true; establishments = $out.ToArray() } | ConvertTo-Json -Depth 6 |
        Set-Content -Path $cache -Encoding utf8
    @{ ok = $true; establishments = $out.ToArray() }
}

# --- Scope ------------------------------------------------------------------
$exposure = Get-Content (Join-Path $DataDir "exposure-$RunDate.json") -Raw | ConvertFrom-Json
$scope = if ($AllBands) { $exposure.molecules }
         else { @($exposure.molecules | Where-Object { $_.band -in $Bands }) }

Write-Host "Establishment resolution - $($scope.Count) molecules in scope" -ForegroundColor Cyan

# --- Collect the set_ids per molecule --------------------------------------
$work = [System.Collections.Generic.List[object]]::new()
$allSetIds = @{}
foreach ($m in $scope) {
    $f  = ($m.molecule -replace '[^A-Za-z0-9]+','_').Trim('_').ToLower()
    $cp = Join-Path $NdcCache "$f.json"
    if (-not (Test-Path $cp)) { continue }

    # Use the SAME product set the supplier count was computed from. Step 2
    # writes it as supplier_product_ndcs: form- and route-matched, finished,
    # unexpired, repackagers and private labels removed. Walking every finished
    # product instead made the two steps contradict each other - bacitracin was
    # one ophthalmic supplier in step 2 and twenty manufacturing plants here,
    # because the plants were first-aid firms making topical ointment.
    $ndcFilter = $null
    try {
        $listed = @($m.supplier_product_ndcs)
        if ($listed.Count -gt 0) {
            $ndcFilter = [System.Collections.Generic.HashSet[string]]::new(
                             [string[]]$listed, [System.StringComparer]::OrdinalIgnoreCase)
        }
    } catch { $ndcFilter = $null }

    $pairs = [System.Collections.Generic.List[object]]::new()
    foreach ($pr in (Get-Content $cp -Raw | ConvertFrom-Json)) {
        if ($pr.finished -ne $true) { continue }
        if ($null -ne $ndcFilter -and -not $ndcFilter.Contains([string]$pr.product_ndc)) { continue }
        # openfda is absent on some products and is not always an object, so
        # probe it inside a try rather than walking PSObject under StrictMode.
        $sid = $null
        try {
            $of = $pr.openfda
            if ($of) { $v = $of.spl_set_id; if ($v) { $sid = @($v)[0] } }
        } catch { $sid = $null }
        if (-not $sid) { continue }
        $pairs.Add([ordered]@{ set_id = $sid; labeler = [string]$pr.labeler_name; ndc = [string]$pr.product_ndc })
        $allSetIds[$sid] = $true
    }
    $work.Add([ordered]@{ molecule = $m.molecule; band = $m.band; products = $pairs.ToArray() })
}

$cached  = @(Get-ChildItem $SplCache -Filter *.json -ErrorAction SilentlyContinue).Count
Write-Host "  $($allSetIds.Count) distinct SPL documents needed, $cached already cached`n"

# --- Fetch ------------------------------------------------------------------
$i = 0; $fetched = 0; $failed = 0; $noEst = 0
foreach ($sid in $allSetIds.Keys) {
    $i++
    $existed = Test-Path (Join-Path $SplCache "$sid.json")
    $r = Get-SplEstablishments -SetId $sid
    if (-not $existed) { $fetched++; Start-Sleep -Milliseconds $ThrottleMs }
    if (-not $r.ok) { $failed++ }
    elseif (@($r.establishments).Count -eq 0) { $noEst++ }
    if ($i % 200 -eq 0) {
        Write-Host ("  {0}/{1}  ({2} fetched, {3} fetch-failed, {4} name no establishment)" -f `
            $i, $allSetIds.Count, $fetched, $failed, $noEst)
    }
}
Write-Host ("  done: {0} documents, {1} newly fetched, {2} fetch failures, {3} naming no establishment`n" -f `
    $i, $fetched, $failed, $noEst)

# --- Join: molecule -> manufacturing establishments ------------------------
$moleculeEst = [System.Collections.Generic.List[object]]::new()
$plantIndex  = @{}

foreach ($w in $work) {
    $ests = @{}      # manufacturing sites
    $packOnly = @{}  # sites named only as packager/relabeler/analyst
    foreach ($p in $w.products) {
        $r = Get-SplEstablishments -SetId $p.set_id
        if (-not $r.ok) { continue }
        foreach ($e in @($r.establishments)) {
            # -contains is case-insensitive, which matters: SPL documents use
            # both "MANUFACTURE" and "manufacture" for the same operation.
            $isMaker = $false
            foreach ($op in @($e.ops)) { if ($MakeOps -contains $op) { $isMaker = $true; break } }
            $key = if ($e.duns) { $e.duns } else { $e.name }
            $target = if ($isMaker) { $ests } else { $packOnly }
            if (-not $target.ContainsKey($key)) {
                $target[$key] = [ordered]@{ name = $e.name; duns = $e.duns; ops = @($e.ops); labelers = @() }
            }
            if ($target[$key].labelers -notcontains $p.labeler) {
                $target[$key].labelers += $p.labeler
            }
        }
    }

    $list = @($ests.Keys | ForEach-Object { $ests[$_] })
    $moleculeEst.Add([ordered]@{
        molecule              = $w.molecule
        band                  = $w.band
        products_considered   = $w.products.Count
        manufacturing_sites   = $list.Count
        sites                 = $list
        # Sites disclosed only as packager, relabeler or analyst. Recorded
        # separately because "we found a site" and "we found the maker" are
        # different claims, and conflating them would overstate what is known.
        non_manufacturing_sites = @($packOnly.Keys | ForEach-Object { $packOnly[$_] })
        single_plant          = ($list.Count -eq 1)
        established           = ($list.Count -gt 0)
    })

    # Invert for the plant-dependency view
    foreach ($k in $ests.Keys) {
        if (-not $plantIndex.ContainsKey($k)) {
            $plantIndex[$k] = [ordered]@{
                name = $ests[$k].name; duns = $ests[$k].duns
                molecules = [System.Collections.Generic.List[string]]::new()
            }
        }
        $plantIndex[$k].molecules.Add($w.molecule)
    }
}

# Sort BEFORE projecting to [ordered]: Sort-Object cannot see keys of an
# ordered dictionary as properties, which silently left the list unsorted.
$plants = @($plantIndex.Keys |
    ForEach-Object {
        [pscustomobject]@{
            name           = $plantIndex[$_].name
            duns           = $plantIndex[$_].duns
            molecule_count = @($plantIndex[$_].molecules | Sort-Object -Unique).Count
            molecules      = @($plantIndex[$_].molecules | Sort-Object -Unique)
        }
    } | Sort-Object @{ Expression = 'molecule_count'; Descending = $true },
                    @{ Expression = 'name'; Descending = $false })

$out = [ordered]@{
    run_date   = $RunDate
    scope      = $(if ($AllBands) { 'all bands' } else { $Bands -join ', ' })
    spl_documents_used     = $allSetIds.Count
    spl_fetch_failures     = $failed
    spl_naming_no_establishment = $noEst
    molecules  = $moleculeEst.ToArray()
    plants     = $plants
}
$outPath = Join-Path $DataDir "establishments-$RunDate.json"
$out | ConvertTo-Json -Depth 8 | Set-Content -Path $outPath -Encoding utf8

# --- Report -----------------------------------------------------------------
Write-Host "Wrote $outPath" -ForegroundColor Green
$resolved = @($moleculeEst | Where-Object { $_.established })
$single   = @($moleculeEst | Where-Object { $_.single_plant })
Write-Host ""
Write-Host "ESTABLISHMENT RESOLUTION" -ForegroundColor Cyan
$packOnlyMols = @($moleculeEst | Where-Object {
    -not $_.established -and @($_.non_manufacturing_sites).Count -gt 0 })
Write-Host ("  molecules in scope             {0}" -f $moleculeEst.Count)
Write-Host ("  manufacturing site identified  {0}" -f $resolved.Count)
Write-Host ("  only packager/relabeler named  {0}" -f $packOnlyMols.Count)
Write-Host ("  no establishment disclosed     {0}" -f `
    ($moleculeEst.Count - $resolved.Count - $packOnlyMols.Count))
Write-Host ("  depending on ONE plant         {0}" -f $single.Count) -ForegroundColor Red
Write-Host ("  distinct plants identified     {0}" -f $plants.Count)
Write-Host ""
Write-Host "PLANTS CARRYING THE MOST SHORTAGE MOLECULES" -ForegroundColor Cyan
foreach ($p in ($plants | Select-Object -First 15)) {
    Write-Host ("  {0,3}  {1} (DUNS {2})" -f $p.molecule_count, $p.name, $p.duns)
}
