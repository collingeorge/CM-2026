<#
.SYNOPSIS
  ShortWatch step 3: render the exposure table as a self-contained HTML report.

.DESCRIPTION
  Reads the dated baseline and exposure files and emits site/index.html.

  Two conventions carried over from FleetWatch and enforced here:
    - colour is always paired with a text label, never load-bearing alone
    - every band is "review priority, not a verdict", and the resolution
      confidence sits beside every number it qualifies
#>
[CmdletBinding()]
param(
    [string]$DataDir = (Join-Path $PSScriptRoot 'data'),
    [string]$OutDir  = (Join-Path $PSScriptRoot 'site')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$RunDate = (Get-Date).ToString('yyyy-MM-dd')
if (-not (Test-Path $OutDir)) { New-Item -ItemType Directory -Path $OutDir -Force | Out-Null }

$baseline = Get-Content (Join-Path $DataDir "baseline-$RunDate.json") -Raw | ConvertFrom-Json
$exposure = Get-Content (Join-Path $DataDir "exposure-$RunDate.json") -Raw | ConvertFrom-Json
$mols     = $exposure.molecules

# Establishment and enforcement layers are optional: the report renders without
# them so a partial run still produces something honest.
$estPath = Join-Path $DataDir "establishments-$RunDate.json"
$enfPath = Join-Path $DataDir "enforcement-$RunDate.json"
$est = if (Test-Path $estPath) { Get-Content $estPath -Raw | ConvertFrom-Json } else { $null }
$enf = if (Test-Path $enfPath) { Get-Content $enfPath -Raw | ConvertFrom-Json } else { $null }

$estByMol = @{}
if ($est) { foreach ($m in $est.molecules) { $estByMol[$m.molecule] = $m } }
$enfByParent = @{}
if ($enf) { foreach ($p in $enf.parents) { $enfByParent[$p.parent] = $p } }

function Esc { param([string]$s) if ($null -eq $s) { '' } else { [System.Net.WebUtility]::HtmlEncode($s) } }

$bandOrder = @{ 'Single supplier'=0; 'Two suppliers'=1; 'Concentrated'=2; 'Diversified'=3; 'Unresolved'=4 }
# The unresolved-name branch of Resolve-Suppliers emits a narrower record, so
# read every optional field defensively rather than assuming it is present.
function Field { param($o, [string]$n, $default = 0)
    if ($o.PSObject.Properties.Name -contains $n -and $null -ne $o.$n) { $o.$n } else { $default } }

$sorted = $mols | Sort-Object `
    @{ Expression = { $bandOrder[$_.band] } }, `
    @{ Expression = { -(Field $_ 'current_records') } }, `
    @{ Expression = { $_.molecule } }

# --- Rows -------------------------------------------------------------------
$rows = foreach ($m in $sorted) {
    $bandClass = switch ($m.band) {
        'Single supplier' { 'b-single' }; 'Two suppliers' { 'b-two' }
        'Concentrated'    { 'b-conc' };   'Diversified'   { 'b-div' }
        default           { 'b-unres' }
    }
    $confClass = "c-$($m.resolution)"
    $parents = if ($m.independent_parents -gt 0) { (@($m.parents) -join ' · ') } else { '—' }
    $cur = Field $m 'current_records'

    # Plants: how many distinct manufacturing sites were identified from SPL
    $e = $estByMol[$m.molecule]
    $plantCell = if (-not $e) { '<span class="dim">—</span>' }
                 elseif ($e.manufacturing_sites -eq 1) { '<span class="band b-single">1 plant</span>' }
                 elseif ($e.manufacturing_sites -gt 1) { "$($e.manufacturing_sites)" }
                 elseif (@(Field $e 'non_manufacturing_sites' @()).Count -gt 0) { '<span class="dim">packager only</span>' }
                 else { '<span class="dim">not disclosed</span>' }

    # Recalls across this molecule's corporate parents, last 3 years
    $c1 = 0; $c2 = 0
    foreach ($pp in @($m.parents)) {
        if ($enfByParent.ContainsKey($pp)) { $c1 += $enfByParent[$pp].class_i; $c2 += $enfByParent[$pp].class_ii }
    }
    $recallCell = if (-not $enf) { '<span class="dim">—</span>' }
                  elseif ($c1 -gt 0) { "<span class=""band b-single"">$c1 &middot; I</span> <span class=""dim"">$c2 &middot; II</span>" }
                  elseif ($c2 -gt 0) { "<span class=""dim"">$c2 &middot; II</span>" }
                  else { '<span class="dim">none</span>' }
    @"
<tr>
  <td class="mol">$(Esc $m.molecule)<div class="sub">$(Esc $m.therapeutic_category) · $(Esc $m.dosage_forms)</div></td>
  <td><span class="band $bandClass">$(Esc $m.band)</span></td>
  <td class="num">$($m.independent_parents)</td>
  <td class="num dim">$($m.labelers_raw)</td>
  <td class="num">$plantCell</td>
  <td class="num">$recallCell</td>
  <td><span class="conf $confClass">$(Esc $m.resolution)</span></td>
  <td class="num">$cur</td>
  <td class="parents">$(Esc $parents)</td>
</tr>
"@
}

# --- Band + category summaries ---------------------------------------------
$bandRows = foreach ($b in @('Single supplier','Two suppliers','Concentrated','Diversified','Unresolved')) {
    $c = @($mols | Where-Object { $_.band -eq $b }).Count
    $pct = [math]::Round(100 * $c / $mols.Count, 1)
    "<tr><td>$b</td><td class=""num"">$c</td><td class=""num dim"">$pct%</td></tr>"
}

$topCompanies = foreach ($k in $baseline.top_companies.PSObject.Properties.Name | Select-Object -First 10) {
    $v = $baseline.top_companies.$k
    $pct = [math]::Round(100 * $v / $baseline.records_retrieved, 1)
    "<tr><td>$(Esc $k)</td><td class=""num"">$v</td><td class=""num dim"">$pct%</td></tr>"
}

$topCats = foreach ($k in $baseline.by_therapeutic_category.PSObject.Properties.Name | Select-Object -First 10) {
    "<tr><td>$(Esc $k)</td><td class=""num"">$($baseline.by_therapeutic_category.$k)</td></tr>"
}

$singles = @($mols | Where-Object { $_.band -eq 'Single supplier' -and $_.resolution -ne 'low' })
$share   = [math]::Round(100 * $baseline.top5_company_share, 1)

# --- Plant dependency -------------------------------------------------------
$plantRows = ''
$plantKpi  = '<span class="dim">not run</span>'
$singlePlant = 0
if ($est) {
    $singlePlant = @($est.molecules | Where-Object { $_.single_plant }).Count
    $plantKpi = @($est.plants).Count
    $plantRows = foreach ($p in (@($est.plants) | Select-Object -First 40)) {
        $flag = if ($p.molecule_count -ge 3) { '<span class="band b-single">chokepoint</span>' }
                elseif ($p.molecule_count -eq 2) { '<span class="band b-conc">shared</span>' }
                else { '<span class="dim">single use</span>' }
        @"
<tr><td class="mol">$(Esc $p.name)<div class="sub">DUNS $(Esc $p.duns)</div></td>
<td class="num">$($p.molecule_count)</td><td>$flag</td>
<td class="parents">$(Esc ((@($p.molecules) | Select-Object -First 8) -join ' · '))</td></tr>
"@
    }
}

$html = @"
<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>ShortWatch — US drug shortage supply exposure</title>
<!-- CM-2026's check-site.py requires exactly one canonical link per page, and
     resolves it: it must be an absolute https same-site URL that this very
     page is served at, without a redirect. /shortwatch/ serves this file.
     The simulator is exempt from this check; shortwatch/ deliberately is not. -->
<link rel="canonical" href="https://collinbgeorge.com/shortwatch/">
<style>
:root{--bg:#fbfbfa;--fg:#1a1a18;--dim:#6b6b66;--line:#e2e2dd;--card:#fff;
--red:#9f1239;--amber:#92400e;--ochre:#854d0e;--gray:#44403c;--slate:#57534e}
@media(prefers-color-scheme:dark){:root{--bg:#141413;--fg:#f0efea;--dim:#a1a19a;
--line:#2c2c29;--card:#1c1c1a;--red:#fb7185;--amber:#fbbf24;--ochre:#d6b35c;--gray:#d6d3d1;--slate:#a8a29e}}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--fg);
font:15px/1.6 ui-sans-serif,-apple-system,"Segoe UI",system-ui,sans-serif}
.wrap{max-width:1180px;margin:0 auto;padding:40px 24px 80px}
h1{font-size:30px;margin:0 0 6px;letter-spacing:-.02em}
h2{font-size:19px;margin:44px 0 12px;letter-spacing:-.01em}
.lede{color:var(--dim);margin:0 0 4px;font-size:16px}
.meta{color:var(--dim);font-size:13px;margin:14px 0 0;font-variant-numeric:tabular-nums}
.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(168px,1fr));gap:12px;margin:26px 0}
.kpi{background:var(--card);border:1px solid var(--line);border-radius:9px;padding:14px 16px}
.kpi .v{font-size:25px;font-weight:600;font-variant-numeric:tabular-nums;letter-spacing:-.02em}
.kpi .l{color:var(--dim);font-size:12px;margin-top:3px;line-height:1.35}
table{width:100%;border-collapse:collapse;font-size:13.5px;background:var(--card);
border:1px solid var(--line);border-radius:9px;overflow:hidden}
th,td{text-align:left;padding:9px 11px;border-bottom:1px solid var(--line);vertical-align:top}
th{font-weight:600;font-size:11.5px;text-transform:uppercase;letter-spacing:.055em;
color:var(--dim);background:var(--bg);position:sticky;top:0}
tr:last-child td{border-bottom:none}
.num{text-align:right;font-variant-numeric:tabular-nums;white-space:nowrap}
.dim{color:var(--dim)}
.mol{font-weight:500;max-width:300px}
.sub{color:var(--dim);font-size:11.5px;font-weight:400;margin-top:2px}
.parents{color:var(--dim);font-size:11.5px;max-width:330px}
.band,.conf{display:inline-block;padding:1px 7px;border-radius:4px;font-size:11.5px;
font-weight:600;white-space:nowrap;border:1px solid currentColor}
.b-single{color:var(--red)}.b-two{color:var(--amber)}.b-conc{color:var(--ochre)}
.b-div{color:var(--slate)}.b-unres{color:var(--dim)}
.conf{font-weight:500;border-color:var(--line);color:var(--dim)}
.c-high{color:var(--fg)}
.note{background:var(--card);border:1px solid var(--line);border-left:3px solid var(--amber);
border-radius:7px;padding:14px 17px;margin:20px 0;font-size:13.5px}
.note strong{display:block;margin-bottom:5px}
.note ul{margin:7px 0 0;padding-left:19px}.note li{margin:4px 0}
.cols{display:grid;grid-template-columns:1fr 1fr;gap:22px}
@media(max-width:780px){.cols{grid-template-columns:1fr}.parents,.sub{display:none}}
.scroll{max-height:620px;overflow:auto;border-radius:9px}
code{font:12.5px ui-monospace,SFMono-Regular,Menlo,monospace;background:var(--bg);
padding:1px 4px;border-radius:3px;border:1px solid var(--line)}
footer{margin-top:50px;padding-top:18px;border-top:1px solid var(--line);
color:var(--dim);font-size:12.5px}
</style></head><body><div class="wrap">

<h1>ShortWatch</h1>
<p class="lede">Supply exposure behind every drug currently in shortage in the United States.</p>
<p class="meta">Built $RunDate from openFDA <code>drug/shortages</code> (dataset updated $($baseline.dataset_last_updated))
and <code>drug/ndc</code>. $($baseline.records_retrieved) shortage records · $($mols.Count) molecules · labeler rules v$($exposure.rules_version)</p>

<div class="grid">
  <div class="kpi"><div class="v">$($baseline.current_total)</div><div class="l">drugs currently in shortage</div></div>
  <div class="kpi"><div class="v">$($baseline.by_status.'To Be Discontinued')</div><div class="l">to be discontinued</div></div>
  <div class="kpi"><div class="v">$($baseline.by_dosage_form.INJECTION)</div><div class="l">injectable records ($([math]::Round(100*$baseline.by_dosage_form.INJECTION/$baseline.records_retrieved,0))% of all)</div></div>
  <div class="kpi"><div class="v">$share%</div><div class="l">of all records from just 5 companies</div></div>
  <div class="kpi"><div class="v">$($baseline.distinct_companies)</div><div class="l">distinct companies in total</div></div>
  <div class="kpi"><div class="v">$($singles.Count)</div><div class="l">molecules resolving to a single supplier</div></div>
  <div class="kpi"><div class="v">$plantKpi</div><div class="l">manufacturing plants identified by name and DUNS</div></div>
  <div class="kpi"><div class="v">$singlePlant</div><div class="l">molecules traced to a single plant</div></div>
</div>

<div class="note">
<strong>What this is, and what it is not</strong>
This is an <em>exposure map</em>, not a forecast. It shows how concentrated the supply behind each
shortage drug appears to be, from public FDA data. It does not predict when a shortage will
start or end, does not know anyone's inventory, and is not clinical or purchasing advice.
A band is a <em>review priority, not a verdict</em>.
</div>

<h2>Supply concentration</h2>
<p class="lede" style="font-size:14px">Independent corporate suppliers per molecule, after removing repackagers,
private labels, bulk ingredient listings, expired listings, and products whose dosage form and
route do not match the shortage, then collapsing legal entities to corporate parents.</p>
<table><thead><tr><th>Band</th><th class="num">Molecules</th><th class="num">Share</th></tr></thead>
<tbody>$($bandRows -join "`n")</tbody></table>

<div class="note">
<strong>Why the raw labeler count is not the answer</strong>
Counting NDC labelers directly overstates supply diversity by $([math]::Round(($mols | Where-Object {$_.independent_parents -gt 0} | ForEach-Object { $_.labelers_raw - $_.independent_parents } | Measure-Object -Average).Average,1))
entries per molecule on average. Three examples found in this run:
<ul>
<li><strong>Lidocaine hydrochloride</strong> returns 609 NDC products, but only 222 are injections —
the rest are over-the-counter creams, gels and sprays. Counting those as supply for an
injectable shortage inverts the answer.</li>
<li><strong>Dr. Reddy's</strong> appears as both <code>Dr.Reddy's Laboratories Limited</code> and
<code>Dr. Reddy's Laboratories Inc.</code> — one company, counted twice.</li>
<li><strong>Bryant Ranch Prepack</strong>, <strong>Henry Schein</strong> and
<strong>Medical Purchasing Solutions</strong> hold labeler codes but repackage someone else's
product. They add no manufacturing capacity.</li>
</ul>
</div>

<h2>Every molecule</h2>
<p class="lede" style="font-size:14px">Sorted most concentrated first. <code>Suppliers</code> is the resolved count;
<code>Raw</code> is the unreduced NDC labeler count, shown so the reduction is visible.</p>
<div class="scroll">
<table><thead><tr>
<th>Molecule</th><th>Band</th><th class="num">Suppliers</th><th class="num">Raw</th>
<th class="num">Plants</th><th class="num">Recalls 3y</th>
<th>Resolution</th><th class="num">Current</th><th>Parents</th>
</tr></thead><tbody>
$($rows -join "`n")
</tbody></table></div>

$(if ($est) { @"
<h2>Plant dependency</h2>
<p class="lede" style="font-size:14px">Which physical establishments the shortage supply actually runs through,
resolved via <code>NDC &rarr; SPL set_id &rarr; DailyMed establishment records</code>, counting only sites with a
<strong>MANUFACTURE</strong> or <strong>API MANUFACTURE</strong> operation. Sites that only pack, label or
relabel are excluded. <em>This is the view that does not otherwise exist publicly.</em></p>
<div class="note">
<strong>Labeler is not manufacturer — worked example</strong>
Hospira's carboplatin injection, a current US shortage drug, is labelled by
<strong>Hospira, Inc.</strong> of Lake Forest, Illinois and manufactured at
<strong>Hospira Australia Pty Ltd</strong>, DUNS 758967652. Reading the labeler name tells you
nothing about where the supply physically comes from, or what else depends on the same plant.
</div>
<div class="scroll" style="max-height:460px">
<table><thead><tr><th>Establishment</th><th class="num">Shortage molecules</th><th>Role</th><th>Molecules</th></tr></thead>
<tbody>$($plantRows -join "`n")</tbody></table></div>
"@ })

<div class="cols">
<div><h2>Most-affected companies</h2>
<table><thead><tr><th>Company</th><th class="num">Records</th><th class="num">Share</th></tr></thead>
<tbody>$($topCompanies -join "`n")</tbody></table></div>
<div><h2>Therapeutic category</h2>
<table><thead><tr><th>Category</th><th class="num">Records</th></tr></thead>
<tbody>$($topCats -join "`n")</tbody></table></div>
</div>

<h2>What this cannot tell you</h2>
<div class="note">
<strong>Known limits of this build, stated rather than hidden</strong>
<ul>
<li><strong>Establishment coverage is partial, and that is a property of the source.</strong>
Manufacturing sites are read from SPL documents, but many SPLs name only a packager or
relabeler and never disclose who made the drug. Across the documents fetched here the
commonest declared operations were <code>repack</code> and <code>RELABEL</code>, not
<code>manufacture</code>. Where no site is shown, the data did not say — not that the
supply is diverse.</li>
<li><strong>Plant resolution covers the concentrated bands only</strong>
($(if ($est) { Esc $est.scope } else { 'not run' })), not all 205 molecules. Running it
across everything is a matter of time, not technique.</li>
<li><strong>FDA inspection classifications are missing, and could not be obtained.</strong>
An Official Action Indicated finding at a plant is the strongest public predictor of a supply
interruption, but FDA's Data Dashboard API requires credentials from its OII Unified Logon and
its bulk download is a session-bound Qlik export. Recalls are used instead: they are a real
signal but a <em>downstream</em> one, visible after a problem rather than before it.</li>
<li><strong>Recall counts are per corporate parent, not per plant or per product.</strong>
A Class I recall against a parent does not mean this molecule was recalled.</li>
<li><strong>Corporate parent mapping is curated judgment</strong>, held in
<code>reference/labeler-rules.json</code>. Only $(@($mols | Where-Object { $_.resolution -eq 'high' }).Count)
of $($mols.Count) molecules resolve with every labeler matched to a known parent; treat
<code>low</code> rows as unverified.</li>
<li><strong>$(@($mols | Where-Object { $_.band -eq 'Unresolved' }).Count) molecules are unresolved</strong>,
mostly multi-ingredient combination products whose shortage name has no clean NDC equivalent.
They are shown rather than dropped.</li>
<li><strong>Route is matched only where the shortage names one.</strong> An
<em>Ophthalmic</em> Ointment shortage is now held to ophthalmic products &mdash; which is what
takes bacitracin from 124 apparent suppliers to 1 &mdash; but a form such as <em>Injection</em> or
<em>Tablet</em> names no route and is constrained by form alone. A product that records no route
at all is kept rather than dropped, since absent data is not evidence of the wrong route.</li>
<li><strong>Salt names split molecules.</strong> <code>Methylphenidate</code> and
<code>Methylphenidate Hydrochloride</code> are counted separately, as FDA reports them.</li>
<li><strong>Oral solids are matched loosely</strong> on the form noun, so extended- and
immediate-release products are not distinguished.</li>
<li><strong>A shortage record is a report</strong> filed by a company under a reporting duty,
not a measurement of what is on a shelf.</li>
</ul>
</div>

<footer>
Source data: openFDA, US Food and Drug Administration. Shortage dataset last updated
$($baseline.dataset_last_updated); retrieved $RunDate. No API key, contact details or
patient data are used. Reproduce with <code>Get-Shortages.ps1</code>,
<code>Resolve-Suppliers.ps1</code>, <code>Build-Report.ps1</code>.
</footer>
</div></body></html>
"@

$outPath = Join-Path $OutDir 'index.html'
# Write LF, no BOM, and exactly one trailing newline, deterministically. This file
# is committed and its sha256 is recorded in CM-2026's source-integrity.json, so any
# line-ending normalisation between here and the repo would break the integrity check
# at build time. The trailing newline is not cosmetic: a here-string ends without one,
# and GitHub's web editor appends one on commit, so without this the committed file
# and the generator's output differ by a byte and every refresh shows a false diff.
$lf = ($html -replace "`r`n", "`n").TrimEnd("`n") + "`n"
[System.IO.File]::WriteAllText($outPath, $lf, (New-Object System.Text.UTF8Encoding($false)))
Write-Host "Wrote $outPath ($([math]::Round((Get-Item $outPath).Length/1kb,1)) KB)" -ForegroundColor Green
Write-Host "  $($mols.Count) molecules, $($singles.Count) single-supplier (excl. low confidence)"
