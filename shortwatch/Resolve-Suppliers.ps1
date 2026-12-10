<#
.SYNOPSIS
  ShortWatch step 2: resolve how many independent suppliers each shortage
  molecule actually has.

.DESCRIPTION
  For every molecule in the shortage set, queries openFDA drug/ndc for the
  products marketed under that generic name and reduces the labeler list to a
  count of independent corporate suppliers.

  Four reductions, each of which matters:
    1. finished products only          - drops bulk API and unfinished listings
    2. unexpired listings only         - a dead listing is not supply
    3. repackagers and private labels removed - they add no capacity
    4. legal entities mapped to parents - one company counted once

  The raw labeler count overstates supply diversity badly. Decitabine shows 34
  labelers and resolves to far fewer real suppliers; carboplatin shows 18.
  Reporting the raw number would be the single biggest error this tool could
  make, because it is the number that looks authoritative.

  Reductions 3 and 4 read reference/labeler-rules.json, which is a curated
  judgment layer, not measured data. Every molecule therefore carries a
  resolution confidence and the full labeler list, so a reader can check the
  arithmetic.
#>
[CmdletBinding()]
param(
    [string]$DataDir   = (Join-Path $PSScriptRoot 'data'),
    [string]$RulesPath = (Join-Path $PSScriptRoot 'reference\labeler-rules.json'),
    [int]$ThrottleMs   = 300,
    [switch]$Refresh
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$NdcEndpoint = 'https://api.fda.gov/drug/ndc.json'
$RunDate     = (Get-Date).ToString('yyyy-MM-dd')
$CacheDir    = Join-Path $DataDir 'ndc-cache'
if (-not (Test-Path $CacheDir)) { New-Item -ItemType Directory -Path $CacheDir -Force | Out-Null }

$rules = Get-Content $RulesPath -Raw | ConvertFrom-Json
$repack  = $rules.repackager_patterns.patterns
$private = $rules.private_label_patterns.patterns
$parentRules = $rules.parent_map.rules

# --- Name handling ----------------------------------------------------------

$DosageSuffixes = @(
    'Tablet, Extended Release','Capsule, Extended Release','Film, Extended Release',
    'Powder, For Solution','Powder, For Suspension','Tablet, Chewable',
    'Ophthalmic Solution','Ophthalmic Ointment','Oral Suspension','Oral Solution',
    'Oral Powder','Topical Gel','Vaginal Gel','Injection','Tablet','Capsule',
    'Solution','Suppository','Irrigant','Concentrate','Ointment','Spray','Gel'
)

function Get-MoleculeName {
    param([string]$GenericName, [string]$DosageForm)
    $n = $GenericName
    if (-not [string]::IsNullOrWhiteSpace($DosageForm)) {
        $n = [regex]::Replace($n, ',?\s*' + [regex]::Escape($DosageForm) + '\s*$', '', 'IgnoreCase')
    }
    foreach ($s in $DosageSuffixes) {
        $n = [regex]::Replace($n, ',?\s*' + [regex]::Escape($s) + '\s*$', '', 'IgnoreCase')
    }
    # Strength and percentage tokens break the query syntax and are not part of
    # the molecule identity.
    # Run the suffix list twice: some names carry the form word without the
    # dosage_form field being populated (11 records have a blank dosage_form),
    # and some carry two stacked suffixes.
    foreach ($s in $DosageSuffixes) {
        $n = [regex]::Replace($n, ',?\s*' + [regex]::Escape($s) + '\s*$', '', 'IgnoreCase')
    }
    $n = [regex]::Replace($n, '\s*\d+(\.\d+)?\s*%', '')
    $n = [regex]::Replace($n, '\s*\d+(\.\d+)?\s*(mg|mcg|g|ml|unit|units)\b', '', 'IgnoreCase')
    $n = [regex]::Replace($n, '\s{2,}', ' ')
    $n.Trim().Trim(',').Trim()
}

# Dosage-form nouns, longest first so "ORAL SUSPENSION" is tried before
# "SUSPENSION" and the more specific noun wins.
$FormNouns = @(
    'SUPPOSITORY','SUSPENSION','CONCENTRATE','OINTMENT','TINCTURE','EMULSION',
    'IRRIGANT','INJECTION','SOLUTION','CAPSULE','AEROSOL','IMPLANT','LOTION',
    'TABLET','POWDER','INSERT','JELLY','LIQUID','PATCH','CREAM','DROPS',
    'SPRAY','FILM','KIT','GEL','OIL'
)

function Get-FormNoun {
    param([string]$Form)
    $u = $Form.ToUpper()
    foreach ($n in $FormNouns) { if ($u -match "\b$n\b") { return $n } }
    # Unknown vocabulary: fall back to the leading token
    ($u -split '[,/]')[0].Trim()
}

function Get-LeadToken {
    param([string]$Form)
    $u = ($Form -split '[,/]')[0].Trim().ToUpper()
    # NDC forms are form-first ("OINTMENT", "SOLUTION/ DROPS",
    # "INJECTION, SOLUTION"), so the leading token is the form noun.
    foreach ($n in $FormNouns) { if ($u -match "\b$n\b") { return $n } }
    $u
}

# Route qualifiers. The shortage dosage_form carries the route as a leading
# adjective ("Ophthalmic Ointment"), while NDC carries it in a separate `route`
# array using a longer vocabulary ("AURICULAR (OTIC)", "RESPIRATORY
# (INHALATION)"). Matching the route word as a SUBSTRING of the NDC value
# therefore handles both the plain and the parenthesised forms.
#
# This closes the error the README called the clearest residual case. Bacitracin
# is the proof: its shortage is the OPHTHALMIC ointment, but 339 of its 385 NDC
# products are ointments, and 332 of those are over-the-counter TOPICAL ointment.
# Without this filter the molecule resolves to 124 "independent suppliers" and
# bands as Diversified - the exact inversion this project exists to prevent,
# since it makes a concentrated supply look safe.
$RouteVocab = @('OPHTHALMIC','OTIC','TOPICAL','VAGINAL','RECTAL','NASAL',
                'INHALATION','TRANSDERMAL','URETHRAL','ORAL')

function Get-RouteQualifier {
    <#  The route named by a shortage dosage_form, or $null if it names none.
        Most forms name none ("Injection", "Tablet"), and those are left
        unfiltered rather than guessed at. #>
    param([string]$Form)
    if ([string]::IsNullOrWhiteSpace($Form)) { return $null }
    foreach ($r in $RouteVocab) { if ($Form -match "(?i)\b$r\b") { return $r } }
    $null
}

function Test-Route {
    <#  Does this NDC product serve one of the required routes?

        A product with no route data is KEPT, not dropped. Absent data is not
        evidence of the wrong route, and dropping on it would understate supply
        - an error in the alarming direction. The count of products kept this
        way is reported per molecule so the allowance stays visible.  #>
    param($Product, [string[]]$Required)
    $routes = @()
    try { $routes = @($Product.route) } catch { $routes = @() }
    $routes = @($routes | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($routes.Count -eq 0) { return 'unknown' }
    foreach ($pr in $routes) {
        foreach ($req in $Required) {
            if (([string]$pr).ToUpper().Contains($req)) { return 'match' }
        }
    }
    'miss'
}

function Test-Pattern {
    param([string]$Name, $Patterns)
    foreach ($p in $Patterns) { if ($Name -like "*$p*") { return $true } }
    $false
}

function Resolve-Parent {
    param([string]$LabelerName)
    foreach ($r in $parentRules) {
        if ($LabelerName -like "*$($r.match)*") { return $r.parent }
    }
    # No rule: treat the labeler as its own parent, normalising common suffixes
    $n = $LabelerName
    foreach ($suf in @(', Inc.',' Inc.',', LLC',' LLC',', Ltd.',' Ltd.',' Limited',
                       ', Corp.',' Corp.',' Corporation',', L.P.',' L.P.',' USA',' US')) {
        $n = [regex]::Replace($n, [regex]::Escape($suf) + '\s*$', '', 'IgnoreCase')
    }
    $n.Trim()
}

function Get-NdcProducts {
    param([string]$Molecule)

    $safe  = ($Molecule -replace '[^A-Za-z0-9]+','_').Trim('_').ToLower()
    $cache = Join-Path $CacheDir "$safe.json"
    if ((Test-Path $cache) -and -not $Refresh) {
        return (Get-Content $cache -Raw | ConvertFrom-Json)
    }

    $enc  = [uri]::EscapeDataString($Molecule)
    $all  = [System.Collections.Generic.List[object]]::new()
    $skip = 0
    do {
        $uri = "${NdcEndpoint}?search=generic_name:`"$enc`"&limit=1000&skip=$skip"
        try {
            $resp = Invoke-RestMethod -Uri $uri -TimeoutSec 90
        } catch {
            if ($skip -eq 0) { return $null }   # unresolvable name
            break
        }
        foreach ($p in $resp.results) { $all.Add($p) }
        $total = [int]$resp.meta.results.total
        $skip += 1000
        Start-Sleep -Milliseconds $ThrottleMs
    } while ($skip -lt $total -and $skip -lt 5000)

    $out = $all.ToArray()
    $out | ConvertTo-Json -Depth 8 | Set-Content -Path $cache -Encoding utf8
    $out
}

# --- Load shortages ---------------------------------------------------------

$rawPath = Join-Path $DataDir 'shortages-raw.json'
if (-not (Test-Path $rawPath)) { throw "Run Get-Shortages.ps1 first - $rawPath not found." }
$shortages = Get-Content $rawPath -Raw | ConvertFrom-Json

Write-Host "Resolving suppliers for $($shortages.Count) shortage records" -ForegroundColor Cyan

# Group shortage records into molecules
$byMolecule = @{}
foreach ($s in $shortages) {
    $df = if ($s.PSObject.Properties.Name -contains 'dosage_form') { [string]$s.dosage_form } else { '' }
    $mol = Get-MoleculeName -GenericName ([string]$s.generic_name) -DosageForm $df
    if ([string]::IsNullOrWhiteSpace($mol)) { continue }
    $key = $mol.ToLower()
    if (-not $byMolecule.ContainsKey($key)) {
        $byMolecule[$key] = [ordered]@{
            molecule = $mol; records = [System.Collections.Generic.List[object]]::new()
        }
    }
    $byMolecule[$key].records.Add($s)
}

Write-Host "  $($byMolecule.Count) distinct molecules`n"

$today   = Get-Date
$results = [System.Collections.Generic.List[object]]::new()
$i = 0

foreach ($key in ($byMolecule.Keys | Sort-Object)) {
    $i++
    $entry = $byMolecule[$key]
    $mol   = $entry.molecule
    $recs  = $entry.records

    Write-Host ("  [{0,3}/{1}] {2}" -f $i, $byMolecule.Count, $mol) -NoNewline

    $products = Get-NdcProducts -Molecule $mol

    if ($null -eq $products -or $products.Count -eq 0) {
        Write-Host "  -> UNRESOLVED" -ForegroundColor DarkYellow
        $results.Add([ordered]@{
            molecule = $mol; resolution = 'unresolved'
            shortage_records = $recs.Count
            shortage_companies = (@($recs | Group-Object company_name).Count)
            status_mix = (@($recs | Group-Object status | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join '; ')
            therapeutic_category = ([string]($recs[0].therapeutic_category -join ', '))
            dosage_forms = ((@($recs | Group-Object dosage_form | ForEach-Object { $_.Name }) | Where-Object { $_ }) -join ', ')
            ndc_products_total = 0
            labelers_raw = 0; labelers_finished = 0
            suppliers_excl_repackagers = 0; independent_parents = 0
            parents = @(); excluded_labelers = @()
            band = 'Unresolved'
        })
        continue
    }

    # Reduction 0: restrict to the dosage form actually in shortage.
    #
    # This is the single most important filter. Without it, generic_name alone
    # matches every form of the molecule: "Lidocaine Hydrochloride" returns 609
    # products, only 222 of them injections, the rest OTC creams, gels and
    # sprays. Counting topical lidocaine as supply for an injectable shortage
    # inverts the answer for the most consequential rows in the dataset -
    # injections are 62% of all shortage records.
    #
    # Matched on the first word of the shortage dosage_form, prefix-wise, so
    # "Injection" catches INJECTION, INJECTION, SOLUTION and INJECTION, POWDER.
    # This is deliberately loose on extended- vs immediate-release oral solids;
    # see the limitations note in the report.
    # The two FDA datasets use different dosage-form vocabularies, and naive
    # first-word matching fails on every route-qualified form:
    #   shortages "Ophthalmic Ointment"  vs  NDC "OINTMENT"
    #   shortages "Ophthalmic Solution"  vs  NDC "SOLUTION/ DROPS"
    #   shortages "Vaginal Gel"          vs  NDC "GEL"
    # So reduce each shortage form to its dosage-form NOUN from a known
    # vocabulary, then match that noun against the NDC form's leading token.
    # Form and route are matched as PAIRS, one pair per distinct shortage form,
    # never as two independent filters.
    #
    # Taking the union of forms and the union of routes and applying both would
    # be wrong whenever a molecule is short in more than one form. Furosemide is
    # the proof: 30 of its records are Injection and 3 are Oral Solution, so the
    # unions are forms {INJECTION, SOLUTION} and routes {ORAL}. Requiring both
    # drops every injectable and reports 2 suppliers for a 30-record injection
    # shortage that genuinely has 22. Pairing keeps "SOLUTION + oral" and
    # "INJECTION + any route" as the separate claims they are.
    $pairKeys = @{}
    foreach ($r in $recs) {
        $f = [string]$r.dosage_form
        if ([string]::IsNullOrWhiteSpace($f)) { continue }
        $noun = Get-FormNoun $f
        if (-not $noun) { continue }
        $rt = Get-RouteQualifier $f
        $pairKeys["$noun|$rt"] = [pscustomobject]@{ form = $noun; route = $rt }
    }
    $pairs = @($pairKeys.Values)
    $forms = @($pairs | ForEach-Object { $_.form } | Sort-Object -Unique)
    $routesRequired = @($pairs | ForEach-Object { $_.route } |
                        Where-Object { $_ } | Sort-Object -Unique)

    $formMatched = if ($pairs.Count -gt 0) {
        @($products | Where-Object {
            $prod = $_
            $lead = Get-LeadToken ([string]$prod.dosage_form)
            $ok = $false
            foreach ($p in $pairs) {
                if ($p.form -ne $lead) { continue }
                # A shortage form naming no route constrains the form only.
                if (-not $p.route) { $ok = $true; break }
                if ((Test-Route -Product $prod -Required @($p.route)) -ne 'miss') { $ok = $true; break }
            }
            $ok
        })
    } else { @($products) }

    # An if/else STATEMENT's output is enumerated on assignment, so a one-product
    # result arrives here as a bare object with no .Count. Re-wrap before reading.
    $formMatched = @($formMatched)

    # What the form noun alone would have kept, so the route reduction is visible
    # next to the number it replaced rather than hidden inside it.
    $beforeRoute = if ($forms.Count -gt 0) {
        @($products | Where-Object {
            $forms -contains (Get-LeadToken ([string]$_.dosage_form)) }).Count
    } else { $products.Count }
    $routeUnknownKept = if ($routesRequired.Count -gt 0) {
        @($formMatched | Where-Object {
            (Test-Route -Product $_ -Required $routesRequired) -eq 'unknown' }).Count
    } else { 0 }

    # Reduction 0b: drop bulk API and material for further processing. These are
    # not marketable finished doses and must not count as supply.
    $formMatched = @($formMatched | Where-Object {
        $pt = [string]$_.product_type
        $pt -notlike 'BULK INGREDIENT*' -and $pt -notlike 'DRUG FOR FURTHER PROCESSING*'
    })

    # Reduction 1 + 2: finished, unexpired
    $finished = @($formMatched | Where-Object { $_.finished -eq $true })
    $live = @($finished | Where-Object {
        $has = $_.PSObject.Properties.Name -contains 'listing_expiration_date'
        if (-not $has) { return $true }
        if ([string]::IsNullOrWhiteSpace($_.listing_expiration_date)) { return $true }
        $d = [datetime]::MinValue
        if ([datetime]::TryParseExact([string]$_.listing_expiration_date,'yyyyMMdd',
              [cultureinfo]::InvariantCulture,[System.Globalization.DateTimeStyles]::None,[ref]$d)) {
            return ($d -ge $today)
        }
        return $true
    })

    $labelersRaw      = @($products | Group-Object labeler_name | ForEach-Object { $_.Name })
    $labelersFinished = @($live     | Group-Object labeler_name | ForEach-Object { $_.Name })

    # Reduction 3: drop repackagers and private labels
    $excluded = [System.Collections.Generic.List[object]]::new()
    $kept     = [System.Collections.Generic.List[string]]::new()
    foreach ($ln in $labelersFinished) {
        if (Test-Pattern -Name $ln -Patterns $repack) {
            $excluded.Add([ordered]@{ labeler = $ln; reason = 'repackager' })
        } elseif (Test-Pattern -Name $ln -Patterns $private) {
            $excluded.Add([ordered]@{ labeler = $ln; reason = 'private_label' })
        } else {
            $kept.Add($ln)
        }
    }

    # The exact products behind the supplier count, so the plant resolution in
    # step 4 can work from the same set.
    #
    # Without this the two steps disagree: Resolve-Establishments walked every
    # finished product of the molecule, ignoring form and route entirely, and
    # reported 20 manufacturing plants for a bacitracin shortage this step had
    # already reduced to one ophthalmic supplier - the plants being first-aid
    # and cosmetics firms making topical ointment. Repackager and private-label
    # products are left out too: they add no manufacturing capacity, so their
    # establishments are not a supply dependency for this molecule.
    $keptSet = [System.Collections.Generic.HashSet[string]]::new(
                   [string[]]$kept, [System.StringComparer]::OrdinalIgnoreCase)
    $supplierNdcs = @($live |
        Where-Object { $keptSet.Contains([string]$_.labeler_name) } |
        ForEach-Object { [string]$_.product_ndc } |
        Where-Object { $_ } | Sort-Object -Unique)

    # Reduction 4: map to corporate parents
    $parentMap = @{}
    foreach ($ln in $kept) {
        $p = Resolve-Parent -LabelerName $ln
        if (-not $parentMap.ContainsKey($p)) { $parentMap[$p] = [System.Collections.Generic.List[string]]::new() }
        $parentMap[$p].Add($ln)
    }
    $parents = @($parentMap.Keys | Sort-Object)
    $n = $parents.Count

    # Banding. v1 measures supply concentration only - enforcement and
    # inspection signals are not ingested yet, so this is deliberately not
    # called an exposure score.
    $band = switch ($n) {
        0       { 'Unresolved' }
        1       { 'Single supplier' }
        2       { 'Two suppliers' }
        default { if ($n -le 4) { 'Concentrated' } else { 'Diversified' } }
    }

    # Any parent with an unmapped name is a lower-confidence resolution
    $unmapped = @($kept | Where-Object { $ln = $_; -not ($parentRules | Where-Object { $ln -like "*$($_.match)*" }) })
    $confidence = if ($n -eq 0) { 'unresolved' }
                  elseif ($unmapped.Count -eq 0) { 'high' }
                  elseif ($unmapped.Count -le [math]::Max(1, [int]($kept.Count / 2))) { 'medium' }
                  else { 'low' }

    $colour = switch ($band) {
        'Single supplier' { 'Red' }
        'Two suppliers'   { 'Yellow' }
        'Concentrated'    { 'DarkYellow' }
        default           { 'Gray' }
    }
    Write-Host ("  -> {0} ({1} parents, raw {2})" -f $band, $n, $labelersRaw.Count) -ForegroundColor $colour

    $results.Add([ordered]@{
        molecule                   = $mol
        resolution                 = $confidence
        shortage_records           = $recs.Count
        shortage_companies         = (@($recs | Group-Object company_name).Count)
        status_mix                 = (@($recs | Group-Object status | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join '; ')
        current_records            = (@($recs | Where-Object { $_.status -eq 'Current' }).Count)
        therapeutic_category       = ([string]($recs[0].therapeutic_category -join ', '))
        dosage_forms               = ((@($recs | Group-Object dosage_form | ForEach-Object { $_.Name }) | Where-Object { $_ }) -join ', ')
        earliest_posting           = (@($recs | ForEach-Object { $_.initial_posting_date } | Where-Object { $_ } | Sort-Object) | Select-Object -First 1)
        ndc_forms_matched          = ($forms -join ', ')
        ndc_routes_required        = ($routesRequired -join ', ')
        ndc_products_total         = $products.Count
        ndc_products_before_route  = $beforeRoute
        ndc_products_route_unknown = $routeUnknownKept
        ndc_products_form_matched  = $formMatched.Count
        ndc_products_finished      = $live.Count
        labelers_raw               = $labelersRaw.Count
        labelers_finished          = $labelersFinished.Count
        suppliers_excl_repackagers = $kept.Count
        supplier_product_ndcs      = $supplierNdcs
        independent_parents        = $n
        parents                    = $parents
        parent_detail              = ($parentMap.Keys | Sort-Object | ForEach-Object { [ordered]@{ parent = $_; labelers = @($parentMap[$_]) } })
        excluded_labelers          = $excluded.ToArray()
        band                       = $band
    })
}

$outPath = Join-Path $DataDir "exposure-$RunDate.json"
$payload = [ordered]@{
    run_date   = $RunDate
    rules_version = $rules._version
    molecules  = $results.ToArray()
}
$payload | ConvertTo-Json -Depth 10 | Set-Content -Path $outPath -Encoding utf8

Write-Host "`nWrote $outPath" -ForegroundColor Green

# --- Summary ----------------------------------------------------------------
Write-Host "`nSUPPLY CONCENTRATION, $($results.Count) molecules" -ForegroundColor Cyan
foreach ($b in @('Single supplier','Two suppliers','Concentrated','Diversified','Unresolved')) {
    $c = @($results | Where-Object { $_.band -eq $b }).Count
    Write-Host ("  {0,-18} {1}" -f $b, $c)
}
Write-Host "`nResolution confidence"
foreach ($c in @('high','medium','low','unresolved')) {
    Write-Host ("  {0,-12} {1}" -f $c, @($results | Where-Object { $_.resolution -eq $c }).Count)
}

$inflation = $results | Where-Object { $_.independent_parents -gt 0 } | ForEach-Object {
    $_.labelers_raw - $_.independent_parents
} | Measure-Object -Average -Sum
Write-Host ("`nLabeler-count inflation removed: {0} entries total, {1:N1} per molecule average" -f `
    $inflation.Sum, $inflation.Average)
