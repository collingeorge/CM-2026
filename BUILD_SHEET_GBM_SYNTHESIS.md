# Build sheet: publishing the glioblastoma synthesis

How the glioblastoma manuscript and the HLA approximation study get onto
collinbgeorge.com, what each change does, and what to check once it is live.

Written 8 December 2026. Everything below was run and verified in a build
session, not recalled.

---

## 1. Repositories

| Repository | What it holds | Pull request |
|---|---|---|
| [collingeorge/gbm-hybrid-mrna-framework](https://github.com/collingeorge/gbm-hybrid-mrna-framework) | The manuscript: `main.tex`, `references.bib`, the two TikZ figures, and now a Markdown rendition, a compiled PDF and figure images | [#1](https://github.com/collingeorge/gbm-hybrid-mrna-framework/pull/1) |
| [collingeorge/hla-approximation-glioma](https://github.com/collingeorge/hla-approximation-glioma) | The pre-specified study rebuilding the withdrawn computational section | [#2](https://github.com/collingeorge/hla-approximation-glioma/pull/2) |
| [collingeorge/CM-2026](https://github.com/collingeorge/CM-2026) | The site itself: manifests, build pipeline, homepage | [#80](https://github.com/collingeorge/CM-2026/pull/80) |

The manuscript repository is the one to hand to anyone who asks where the
paper lives:

```
https://github.com/collingeorge/gbm-hybrid-mrna-framework
```

---

## 2. What is being published

A project page at `/projects/gbm-synthesis/`, a library row under **Evidence
reviews**, and two homepage cards — one for the paper, one for the HLA study,
each linking to the other.

The manuscript renders as prose rather than as a wall of LaTeX because the
paper repository now carries `MANUSCRIPT.md`, a Markdown rendition generated
from `main.tex`. `main.tex` stays canonical and is published alongside it as a
source record, with `main.pdf` and the figure sources.

Nothing in the paper's substance changed. The site copy paraphrases the
manuscript's own hedges and does not strengthen them: no original data, a
working draft that has not been peer reviewed, Evidence Support Levels that
are manuscript-specific and explicitly **not GRADE**, hypothesis generation
rather than clinical guidance.

`main.tex` sha256 is unchanged and still matches the SSRN submission record:

```
2ae4c202b90208d9bb94ca46fab7406ba9b00d8e5967b349bddbf222073ef321  main.tex
```

---

## 3. Merge order

Merge in this order. The site's manifests name specific commits in the other
two repositories, so those commits have to exist first.

1. **gbm-hybrid-mrna-framework #1**
2. **hla-approximation-glioma #2**
3. **CM-2026 #80**

**Use merge commits, not squashes.** `tools/site/source-pins.json` pins
commit shas on the two branches. A merge commit keeps those commits reachable
from `main`, so `prepare.py` can still fetch them. A squash rewrites them, and
the pinned sha becomes unreachable — the build then fails closed at the fetch
step. The repository has merged this way so far, so this is the default.

If either of the first two is squashed, the pin in CM-2026 #80 has to be
updated to the new `main` sha before #80 merges. The file contents are what
the integrity manifest verifies, so nothing silently publishes wrong — the
build simply refuses to run.

---

## 4. What happens on merge

Merging CM-2026 #80 touches `tools/site/**`, which triggers
`.github/workflows/full-html-site.yml`. The workflow runs, in order:

| Step | What it does |
|---|---|
| `prepare.py` | Fetches every pinned repository by sha and verifies all 473 files against `source-integrity.json`. Fails closed on any mismatch, extra file or missing file. |
| `build-site.mjs` | Renders the whole site from the verified sources |
| `check-site.py` | Checks every link, anchor, image size and canonical |
| `security-validate.py` | Checks the security invariants and JavaScript syntax |
| upload artifact | Publishes `cloudflare-static-site` |
| deploy | `cloudflare/wrangler-action`, gated on the token secret **and** on the event not being a pull request |

Deployment happens only through this workflow. Nothing in Cloudflare is
configured by hand as part of this change: no DNS, no routes, no WAF, no
account settings.

A pull request now runs the same four gates without deploying, so a failure
shows up before the merge rather than after it.

---

## 5. Check after deploy

- `/projects/gbm-synthesis/` returns 200
- The manuscript page renders as prose, not as a `<pre>` code block — it
  should show section headings, the "Nature of this work" notice and the six
  Key Interpretations as quoted blocks, a search-query table, both figures,
  and a 20-entry reference list
- The library row appears under **Evidence reviews**
- Both homepage cards resolve, to `/projects/gbm-synthesis/` and
  `/projects/hla-glioma/`
- The twelve new URLs are in `sitemap.xml`
- Both cross-links resolve: the paper's README links to the HLA study and the
  HLA study's README links back

---

## 6. Regenerating the manuscript artifacts

`MANUSCRIPT.md`, `main.pdf`, `Figure1.png` and `Figure2.png` are all generated
from the files already in the paper repository. To rebuild them you need a
LaTeX toolchain and pandoc:

```bash
apt-get install -y --no-install-recommends \
  texlive-latex-base texlive-pictures texlive-latex-extra \
  texlive-fonts-recommended cm-super poppler-utils pandoc
```

`texlive-fonts-recommended` and `cm-super` are not optional: without scalable
Type 1 fonts, `microtype`'s font expansion aborts the build and no PDF is
produced.

```bash
# The manuscript PDF. Four passes: bibtex needs the first pass's .aux,
# and the citations need two passes after that to settle.
pdflatex -interaction=nonstopmode main.tex
bibtex main
pdflatex -interaction=nonstopmode main.tex
pdflatex -interaction=nonstopmode main.tex

# The figures, as standalone TikZ documents, then rasterised at 160 dpi
pdflatex -interaction=nonstopmode Figure1.tex
pdftoppm -png -r 160 -singlefile Figure1.pdf Figure1
```

Expected: 41 pages, 20 resolved citations, no undefined references.

`MANUSCRIPT.md` is produced from `main.tex` and `main.bbl` by a conversion
that preserves the callout boxes as blockquotes, numbers citations in the
order BibTeX assigned them for the PDF, rebuilds the reference list from the
same `.bbl`, and resolves LaTeX cross-references to the numbers the compiled
document uses. If the manuscript is revised, regenerate it rather than
editing it by hand, so the two cannot drift.

---

## 7. Still open

- **The site masthead reads "PRE-MEDICAL STUDENT · PATIENT CARE AT UW
  MEDICINE"** and appears on the manuscript's page. The paper is independent
  work conducted outside the scope of employment, and its own byline and
  standing notice say so, but the masthead is site-wide. Worth deciding
  whether that is acceptable on this page.
- **Pins lag the tip.** CM-2026 is pinned at the commit carrying the homepage
  cards, so later commits on the branch — the workflow change and the
  `prepare.py` fix — are not in the published snapshot. That matches how the
  pin has always trailed, and the next pin bump will pick them up.
