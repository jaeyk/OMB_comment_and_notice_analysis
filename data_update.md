# Data update: the final docket (167,872 comments) vs. the 51k snapshot

*Written 2026-09-23; updated 2026-09-30 with Betsy's corrected attachment run (notebook v5). Details and full tables are in [`docs/CLASSIFICATION_RESULTS.md`](docs/CLASSIFICATION_RESULTS.md) ("Final-docket re-run").*

**Short answer:** the comments posted after our snapshot are **2.3 times as many** as the snapshot itself. They differ in some real ways: more organizations, different form-letter campaigns, and more emphasis on a few topics. But they **don't overturn any earlier finding, except one that turned out to be a data problem**. Opposition was already overwhelming and is slightly stronger (94.1%). The main number that moves is support, from 5.7% to 3.3%. That is almost entirely because the one big pro-rule form letter makes up a smaller share of the later comments, not because later commenters think differently.

**The attachment problem is fixed (2026-09-30).** The first run (v4) never read the attachments of 1,736 comments because of a narrow text filter, which made organizations look far more "unclear" than they are. The corrected run (v5) reads them. Organizations are **85% oppose and 2.5% unclear**, not 67% and 24%. The finding that organizations are often "unclear" no longer holds. 79 of the 1,736 attachments are scans with no readable text and stay `unclear`; we decided not to OCR them. See section 5.

All numbers below are from the v5 run unless marked v4.

## 1. What Betsy did

- **New data.** She got the final regulations.gov export (`data/raw/Public-comments_12Sept2026_FINAL.csv`, exported 2026-09-12). It has 167,872 public comments, posted 2026-05-29 to 2026-08-17. Our earlier work used a 51,055-comment snapshot from 2026-07-09, plus 1,267 comments fetched on 2026-07-14. The final export contains all of those.
- **Full re-classification.** She classified all 141,434 distinct comment texts with the same method as before (`gpt-5-mini`, rule-level stance plus stance on each codebook topic), using the 20-topic v2 codebook. Everything is in one notebook, [`python/OMB-rule-stance-analysis_v4.ipynb`](python/OMB-rule-stance-analysis_v4.ipynb).
- **Attachments, first pass (v4).** For comments whose text starts with "see attached," she downloaded and read the attachments (about 6,200 files). This gave a stance to 4,384 comments that would otherwise have been blank. Comments worded differently ("Please see attached…") were missed. See section 5.
- **Attachments, corrected (v5, 2026-09-25).** She re-ran only the attachment step, in [`python/OMB-rule-stance-analysis_v5.ipynb`](python/OMB-rule-stance-analysis_v5.ipynb). This time she read the attachments of **every** comment that has one (12,053 files on 8,624 comments). An attachment's label now also replaces an `unclear` label from the comment text. The comment-text classifications are byte-for-byte the same as v4's, so no comment text was re-classified.
- **Extras.**
  - A split of organizations into national bodies vs. single institutions (by keyword rules; not yet hand-checked).
  - Flags for coordinated submissions.
  - A spreadsheet for checking classification quality.
  - A contrast of the arguments supporters and opponents make.
- **Safety checks.** An earlier draft of the notebook inflated the row count. This version checks the row count after every merge, and the counts reconcile. In v5: 161,646 stances from comment text + 4,384 from an attachment (text gave no label) + 1,657 from an attachment (replacing `unclear`) + 187 unclassified = 167,874 rows.

**Is her classification consistent with ours?** Yes. On the original 51k comments, her run and our earlier run give the same stance label **98.9%** of the time (98.4% in v4). So any differences below come from the new comments, not from a change in the classifier.

## 2. The comments posted after the snapshot

"Snapshot" means the 51,055 comments in our original file. "Remainder" means the other **116,817** public comments. Nearly all of them (107,446) were posted in August, after the deadline, as OMB worked through its backlog. Both groups are compared using Betsy's v5 classifications. Source: [`outputs/final_run_v5/snapshot_vs_remainder/`](outputs/final_run_v5/snapshot_vs_remainder/), built by [`python/final_run_snapshot_vs_remainder.py`](python/final_run_snapshot_vs_remainder.py). (The v4 version is in `outputs/final_run/snapshot_vs_remainder/`.)

### Who is commenting

| | Snapshot | Remainder |
| --- | --- | --- |
| Comments | 51,055 | 116,817 |
| Individuals | 76.4% | 72.5% |
| Anonymous | 22.9% | 25.2% |
| **Organizations** | **0.7% (360)** | **2.3% (2,663)** |
| Has an attachment | 3.4% | 5.9% |
| Median length | 743 characters | 858 characters |

**Most of the organizational voice arrived late.** 88% of all organization comments are in the remainder. Many are the formal letters groups file near the deadline, which is also why attachments are more common.

### Campaigns

The share of comments that are exact copies of another comment is similar in both groups: 14.7% in the snapshot and 16.0% in the remainder. But **the campaigns themselves are mostly new**:

- Only 6.6% of remainder comments repeat a text already seen in the snapshot.
- Four new opposition form letters appear only in the remainder, with 856, 737, 730 and 569 copies. One of them is from American Foundation for Suicide Prevention volunteers.
- The big pro-rule letter kept coming, but more slowly: 2,383 copies in the snapshot, 1,418 more in the remainder, 3,801 in total. It was 4.7% of the snapshot but only 1.2% of the remainder.

### Stance

| | Snapshot | Remainder |
| --- | --- | --- |
| **All comments** (each comment counts once) | | |
| oppose | 91.3% | 95.3% |
| support | 5.7% | 2.3% |
| unclear | 2.6% | 1.8% |
| mixed | 0.4% | 0.7% |
| **Distinct texts** (each unique text counts once, so a form letter counts once) | | |
| oppose | 95.7% | 96.6% |
| support | 1.1% | 1.0% |

**This is the key result.** Count each unique text once, and the snapshot and remainder have almost the same opinion. The gap in support when counting all comments is the pro-rule form letter being a smaller share of the later comments. There's no sign that support among independent commenters changed.

By commenter type:

| Support rate | Snapshot | Remainder |
| --- | --- | --- |
| Individuals | 7.2% | 2.8% |
| Anonymous | 0.8% | 0.8% |
| Organizations | 3.1% | 3.4% |

The drop for individuals is again the form letter, which is signed with real names. Anonymous commenters and organizations didn't change.

### Topics

The ranking of topics is nearly the same. The top four (political control of awards, peer review, OMB oversight, mid-award termination) are the top four in both groups. But the remainder puts more weight on several objections. This holds even when each unique text is counted once, so it isn't just the new form letters:

| Topic | Snapshot | Remainder |
| --- | --- | --- |
| 1. Political control of grant awards | 66% | 76% |
| 2. Peer review loses binding status | 35% | 45% |
| 14. Public communication restricted | 7% | 14% |
| 8. Organizational affiliation disqualification | 3% | 10% |
| 6. International collaboration limits | 13% | 18% |

Each cell is the share of comments that raise the topic.

Organizations still stand out on mid-award grant termination (topic 4): 68% of organization comments raise it in the remainder, vs. 36% of individuals (51% vs. 29% in the snapshot). Reading their attachments made this gap larger: in v4 it was 48% vs. 36%.

## 3. Does this change the earlier findings?

Only one finding changes, and it was a data problem. Finding by finding:

| Earlier finding (51k snapshot) | Final data | Verdict |
| --- | --- | --- |
| Opposition is overwhelming (91.6%) | 94.1% | **Holds, slightly stronger** |
| Support is ~5.8%, mostly from one form letter | 3.3%; that letter is still 68% of all support; ~1% when each unique text counts once | **Number changes, conclusion holds.** Report 3.3% as the headline. |
| Individuals support far more than anonymous commenters (7.3% vs 0.8%) | 4.2% vs 0.8% overall | **Holds, but the gap shrinks.** It was always the form letter, and now more clearly so. |
| Organizations are often "unclear" (19%) because their argument is in an attachment | 2.5% unclear once attachments are read (24% in v4); 84.7% oppose, 9.5% mixed | **Doesn't hold.** It was unread attachments, not organizational ambivalence (see section 5). Organizations oppose at nearly the rate individuals do (93.6%). They are more often `mixed` (9.5% vs. 0.3%). |
| Topics 1 and 2 dominate every commenter type | For individuals and anonymous commenters, even more so in the remainder. For organizations in the remainder, topic 4 (68%) now edges out topic 1 (58%). | **Holds, except for organizations** |
| Organizations emphasize mid-award termination (topic 4) | Yes (68% vs 36% for individuals, in the remainder) | **Holds, stronger** |
| Supporters' topics form one block (topics 4, 9, 19, 20), because they come from the form letter | Same block, smaller share | **Holds** |
| Topic 19 ("OMB oversight") is defined too broadly | Now the #2–3 topic overall | **Holds; still needs a tighter definition** |
| ~13% of comments are exact duplicates | ~15.8% | **Holds**, though the specific campaigns are mostly new |

**What's new rather than changed:**

- **Organizations are now a real group.** There are about 3,000 organization comments, up from about 360, so organizational breakdowns are now worth doing.
- **Later commenters put more weight on some objections.** Restrictions on public communication (topic 14) and disqualification based on organizational affiliation (topic 8) roughly doubled and tripled in prominence.

## 4. Caveats before using these numbers

- **A few attachments still can't be read.** The v5 run reads attachments for every comment that has one, but 559 comments' attachments gave no text: scans or images (552), or failed downloads (7). 79 of them stay `unclear` and 124 stay unclassified. We decided not to OCR them. See section 5.
- **Attachments only override an `unclear` label.** When a comment's own text already gave oppose, support or mixed, its attachment's label (and the topics raised only in the attachment) are not used. That affects 2,024 comments, and topic counts for them may be low.
- **The topic 20 split is mostly a definitional artifact.** Topic 20 (waste, fraud, and abuse) looks "contested," but 78% of the distinct texts supporting it oppose the rule. People endorse anti-fraud *goals* while rejecting the rule.
- **Organization categories cover only the snapshot.** Our 10-type organization categories (`R/13`) cover only the snapshot's organizations, not the 2,663 new ones. Betsy's national-vs-institution split has not been hand-checked (1,784 organizations are low-confidence). With attachments read, the two groups look the same: 84.9% vs. 84.6% oppose.
- **No new hand-validation was done.** The 98.9% agreement shows the two runs are consistent with each other, not that either is accurate.
- **"Posted" date isn't submission date.** The August spike reflects when OMB posted comments, not when people wrote them.

## 5. Fixed (2026-09-30): attachments that were never read

*This section first described a known problem in the v4 run. Betsy's v5 run fixes it. "What went wrong" and "How many cases" are kept as the record of v4. The rest is new.*

### What went wrong (v4)

The v4 notebook decides which comments to read attachments for by checking whether the comment *starts* with "see attached". Cell 8 (§4) of [`python/OMB-rule-stance-analysis_v4.ipynb`](python/OMB-rule-stance-analysis_v4.ipynb):

```python
attach_pattern = re.compile(r'^see\s+attach(ed|ment)', re.IGNORECASE)
raw['is_see_attached'] = raw['_norm'].str.match(attach_pattern)
...
tb = raw[raw['has_text'] & ~raw['is_see_attached']].copy()   # everything else is classified from its text
```

Both the `^` and pandas' `str.match()` tie the pattern to the very beginning of the text. So "See attached file(s)" matches, but "**Please** see attached", "See **the** attached letter", "Please find attached…" and "On behalf of X, attached is…" do not. Those comments are classified from their boilerplate text alone, which usually yields `unclear`.

Two later steps depend on the same flag:

- **Cell 10 (§5)** downloads attachments only for matching comments: `for _, r in raw[raw['is_see_attached']].iterrows():`
- **Cell 26 (§10)** lets an attachment's label fill a comment's stance only where the stance is *missing*: `merged[col] = merged[col].fillna(merged[acol])`. A "Please see attached" comment already has a label from its text (`unclear`), so even a downloaded attachment would not replace it.

### How many cases (v4)

| | Comments |
| --- | --- |
| Comments with an attachment | 8,624 |
| Attachment downloaded and read | 4,503 |
| **Attachment never read** | **4,121** (810 in the snapshot, 3,311 posted later) |
| …of which labeled `unclear` from their text alone | **1,736** (259 snapshot, 1,477 later) |
| …of which labeled oppose / mixed / support | 2,257 / 85 / 38. Stance is probably right, but topics raised only in the attachment are missed. |

The 1,736 unclear comments come from 682 organizations, 561 individuals and 493 anonymous commenters. The most common opening words are "please see" (805), "please find" (88), "on behalf" (54), "attached please" (30) and "please accept" (26). A looser regex wouldn't be enough: matching "see attach" *anywhere* in the text catches only 872 of the 1,736.

### The fix (v5)

[`python/OMB-rule-stance-analysis_v5.ipynb`](python/OMB-rule-stance-analysis_v5.ipynb) makes the changes recommended here:

- It selects comments by whether they **have an attachment file** (`has_attachment`), not by the wording of their text. It downloaded all 12,053 files on the 8,624 comments with an attachment.
- An attachment's label now **replaces** an `unclear` text label as well as filling a blank one. All of that comment's topic labels are taken from the attachment too.
- The comment-text classifications are unchanged (identical file), so the only differences from v4 come from attachments.

Per-comment labels, with a `stance_source` column saying where each stance came from, are rebuilt by [`python/final_run_labels.py`](python/final_run_labels.py) (no API calls).

### Result

Of the 1,736 comments, **1,657** now have an attachment label. It is oppose for 1,391, mixed for 191, unclear for 47 and support for 28. The other 79 are covered below.

| Group | v4 | Expected (predicted here, 2026-09-23) | v5 (actual) |
| --- | --- | --- | --- |
| All comments | 93.2% oppose, 3.3% support, 3.0% unclear, 0.5% mixed | 94.2 / 3.3 / 1.9 / 0.5 | **94.1 / 3.3 / 2.0 / 0.6** |
| Organizations | 67.2 / 2.9 / **24.0** / 5.9 | 87.8 / 3.3 / 1.6 / 7.3 | **84.7 / 3.4 / 2.5 / 9.5** |
| Individuals | 93.2 / 4.2 / 2.4 / 0.2 | 93.6 / 4.2 / 1.9 / 0.3 | **93.6 / 4.2 / 1.9 / 0.3** |
| Anonymous | 95.2 / 0.8 / 3.3 / 0.8 | 96.3 / 0.8 / 2.1 / 0.8 | **96.0 / 0.8 / 2.2 / 1.0** |

Columns are oppose / support / unclear / mixed, as a share of classified comments. Commenter type follows R/00 (`anon*` names count as anonymous).

- **The prediction held.** Overall, individuals and anonymous match the expected case to within 0.3 points.
- **Organizations: 85% oppose, 2.5% unclear.** That is a little less opposed than expected, because more of the recovered letters are `mixed` (9.5%). The `mixed` letters haven't been hand-checked yet. The "organizations are often unclear" finding was a data problem and should not be quoted.
- **National bodies vs. single institutions: no difference.** 84.9% vs. 84.6% oppose (v4 suggested national bodies were more often unclear, 28% vs. 21%).
- **Snapshot vs. later comments: unchanged.** Support is 5.7% in the snapshot and 2.3% in the remainder, as in v4.
- **Topics: essentially unchanged.** Every topic's support and oppose shares are within one point of v4, except topic 9 (E-Verify), where support fell from 25% to 20% as 168 more comments raising it were read. Topics 9 and 20 (waste, fraud, and abuse) are still the only "contested" topics.

### What is still not read: scanned attachments (no OCR)

A few attachments still give no stance, because no text could be extracted from them:

| | Comments |
| --- | --- |
| Attachment with no extractable text (image-only PDF, PNG/JPG scan, WordPerfect) | 552 |
| Attachment download failed (HTTP 403 from regulations.gov) | 7 |
| …of which the text label is `unclear` | **79** (55 anonymous, 17 organizations, 7 individuals; 3 in the snapshot) |
| …of which there is no label at all (part of the 187 unclassified) | **124** |
| …of which the text label is oppose / support / mixed | 356 |

Every file that did download gave 0–46 characters of text; they are pictures of letters, not text documents. Reading them would need OCR. **We decided not to OCR them (2026-09-30).** The 79 stay `unclear` and the 124 stay unclassified. That is 0.12% of all comments, so it cannot move any headline figure by more than about 0.1 point. For organizations, the 17 `unclear` letters are 0.6% of organization comments. The list is in [`outputs/final_run_v5/stance_summary/unread_attachments.csv`](outputs/final_run_v5/stance_summary/unread_attachments.csv) if anyone wants to read them by hand.

### Not fixed: attachments of comments whose text already has a label

v5 lets an attachment override only an `unclear` (or missing) text label. For the 2,024 comments whose text already says oppose, support or mixed and whose attachment was also classified, the attachment is ignored. Their stance is very likely right, but topics raised only in the attachment are not counted. A re-tabulation that also takes those topics would need no API calls; it hasn't been done.
