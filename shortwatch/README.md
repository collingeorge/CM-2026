# ShortWatch

Supply exposure behind every drug currently in shortage in the United States,
built from public FDA data.

Five PowerShell scripts, no dependencies, no API key, no install. Runs on
Windows PowerShell 7+ as-is.

```powershell
.\Get-Shortages.ps1           # pull the shortage set, write a dated baseline
.\Resolve-Suppliers.ps1       # resolve independent suppliers per molecule
.\Resolve-Establishments.ps1  # resolve the physical plants, via SPL
.\Get-Enforcement.ps1         # attach drug recalls to corporate parents
.\Build-Report.ps1            # render site/index.html
```

`Resolve-Establishments.ps1` is the slow one — about twenty minutes for the
concentrated bands — and is cached and resumable, so a re-run only fetches what
changed.

---

## What it found, 7 December 2026

Measured, reproducible by re-running the scripts. The FDA dataset behind this
run was last updated 4 December 2026.

| | |
|---|---|
| Shortage records | 1,597 |
| Currently in shortage | 1,116 |
| To be discontinued | 422 |
| Injectables | 989 (62%) |
| Distinct companies | **126** |
| Records from the top 5 companies | **639 (40.0%)** |
| Molecules | 205 |

Top five companies: Hospira/Pfizer 205, Fresenius Kabi 183, Hikma 98, Teva 81,
Baxter 72. **126 companies in total, and five of them account for 40% of every
shortage record in the country.**

Largest therapeutic category is **anesthesia** (374 records), with bupivacaine,
lidocaine, ropivacaine and dexmedetomidine injection among the most-affected
molecules.

Every one of the 1,116 `Current` records carries a `package_ndc`, which is what
makes the supplier join possible at all.

**Bacitracin ophthalmic ointment resolves to a single supplier**, Bausch &
Lomb. Before route matching it resolved to 124 — the largest single error the
tool has made, and in the dangerous direction: it made a sole-source ophthalmic
antibiotic look like the most diversified molecule in the set.

---

## The actual engineering problem

A naive version of this tool counts NDC labelers per molecule and calls that
supply diversity. That number is wrong, and wrong in the direction that matters:
it makes concentrated supply look safe.

`Resolve-Suppliers.ps1` applies six reductions, in order:

| Reduction | Why |
|---|---|
| Match the dosage form in shortage | Lidocaine HCl returns 609 NDC products; only 222 are injections. The rest are OTC creams, gels and sprays. |
| Match the route in shortage | Bacitracin's shortage is the **ophthalmic** ointment. 339 of its 385 products are ointments, but only 7 are ophthalmic; the other 332 are over-the-counter topical. |
| Drop bulk ingredient and further-processing listings | Not marketable finished doses. |
| Finished products only | Drops unfinished listings. |
| Drop repackagers and private labels | Bryant Ranch Prepack, Henry Schein, Medical Purchasing Solutions hold labeler codes but add no capacity. |
| Collapse legal entities to corporate parents | `Dr.Reddy's Laboratories Limited` and `Dr. Reddy's Laboratories Inc.` are one company. |

Combined effect: **23.2 spurious labeler entries removed per molecule on
average.** Lidocaine goes from 214 apparent suppliers to 25. Aspirin from 263
to 1 — and that 1 is correct, because the aspirin shortage is for suppositories.
Bacitracin from 161 to 1.

Form and route are matched as **pairs**, one pair per distinct shortage form,
never as two independent filters. Furosemide shows why: 30 of its records are
Injection and 3 are Oral Solution, so the union of forms is {INJECTION,
SOLUTION} and the union of routes is {ORAL}. Requiring both would drop every
injectable and report 2 suppliers for a 30-record injection shortage that
genuinely has 22. A product with no route recorded is kept, not dropped —
absent data is not evidence of the wrong route — and the number kept on that
allowance is reported per molecule.

The last two reductions read `reference/labeler-rules.json`, which is a
**curated judgment layer, not measured data**. It is deliberately a separate,
readable file so it can be challenged. Every molecule carries a
`resolution` confidence (`high` / `medium` / `low` / `unresolved`) recording how
much of it rested on those rules.

---

## Current state, honestly

**Solid:** the ingest and the baseline. Numbers reproduce exactly against
openFDA and are independently checkable.

**Provisional:** the supplier resolution. It runs over all 205 molecules and is
far better than the raw count, but only 24 of 205 resolve with every labeler
matched to a known parent. Known residual error classes, all visible in the
report's limitations section:

- **Salt names split molecules.** `Methylphenidate` and `Methylphenidate
  Hydrochloride` are separate rows, as FDA reports them.
- **Oral solids match loosely** on the form noun, so extended- and
  immediate-release are not distinguished.
- **40 molecules unresolved**, mostly multi-ingredient combination products
  whose shortage name has no clean NDC equivalent. Shown, not dropped.

---

## Closing the labeler-is-not-manufacturer gap

The NDC labeler is frequently not the manufacturer, and there is no public
`labeler → plant` table. There is, however, a path:

```
drug/ndc  →  openfda.spl_set_id  →  DailyMed SPL document  →  <assignedOrganization>
```

Every SPL names its establishments with a DUNS number **and a list of business
operations**. That last field is what makes it usable: a site declaring
`MANUFACTURE` or `API MANUFACTURE` is a real supply dependency, while one
declaring `repack`, `RELABEL` or `pack` is not. `Resolve-Establishments.ps1`
counts only the former, and records the latter separately — because "we found a
site" and "we found the maker" are different claims.

**Worked example.** Hospira's carboplatin injection, a current US shortage drug,
is labelled by **Hospira, Inc.** of Lake Forest, Illinois and manufactured at
**Hospira Australia Pty Ltd**, DUNS 758967652. The labeler name tells you
nothing about where the supply physically is, or what else depends on the same
plant.

**Both steps work from one product set.** `Resolve-Suppliers.ps1` writes the
exact `product_ndc` list behind each supplier count, and
`Resolve-Establishments.ps1` resolves plants only for those products.
Previously it walked every finished product of the molecule, which made the two
steps contradict each other — bacitracin was one ophthalmic supplier in step 2
and twenty manufacturing plants in step 4, the plants being first-aid and
cosmetics firms making topical ointment. Repackager and private-label products
are excluded here too: they add no manufacturing capacity, so their
establishments are not a supply dependency.

**A real limit of the source, not of the code.** Many SPLs name only a packager
or relabeler and never disclose who made the drug. Across the documents fetched
here, the commonest declared operations were `repack` and `RELABEL`, not
`manufacture`. Where no manufacturing site is shown, the data did not say — not
that the supply is diverse. The report prints "not disclosed" rather than
implying anything.

## What could not be obtained

**FDA inspection classifications.** An Official Action Indicated (OAI) finding
at a plant is the strongest public predictor of a supply interruption, and it is
the signal this project most wants. It is not reachable by an unauthenticated
client: the FDA Data Dashboard API requires credentials from its OII Unified
Logon, and the dashboard's own dataset download is a session-bound Qlik export.

Recalls are used instead, via openFDA `drug/enforcement` — 2,289 drug recalls
over three years, mapped to 410 corporate parents. That is a real signal but a
**downstream** one, visible after a problem rather than before it, and the
report says so rather than letting it pass as equivalent.

Because of this, the bands still measure **supply concentration**, not risk, and
are deliberately not called an exposure score.

---

## Design rules carried over from FleetWatch

- A band is a **review priority, not a verdict**.
- Colour is always paired with a text label, never load-bearing alone.
- The raw number is shown beside the reduced one, so the reduction is visible.
- Every page carries an explicit "what this cannot tell you".
- No onset prediction and no days-of-supply. A shortage warning that reaches
  buyers can cause the shortage through hoarding; structural exposure is durable
  and already public, so surfacing it does not move markets.

## Limits

Not clinical advice and not purchasing advice. No patient data, so no HIPAA and
no IRB. Makes no claim about diagnosis or treatment for any individual, so it is
not software as a medical device. A shortage record is a report filed by a
company under a reporting duty, not a measurement of what is on a shelf.

## Source

openFDA, US Food and Drug Administration: `drug/shortages.json` and
`drug/ndc.json`. No API key, no contact details, no identifying information is
sent in any request. The shortages endpoint does not support `count=` faceting,
so the scripts page with `skip` and aggregate locally. NDC responses are cached
under `data/ndc-cache/` so re-runs do not re-hit the API; pass `-Refresh` to
force.
