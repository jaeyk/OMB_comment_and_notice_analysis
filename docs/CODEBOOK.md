# Task 2 codebook: 19 key debate points

Reference taxonomy for coding comment arguments in the "primary arguments for and against" analysis (see [README.md](../README.md), Task 2).

**Source:** Elizabeth Ginexi, ["Summary of Key Changes in OMB's Proposed..."](https://elizabethginexi.substack.com/p/summary-of-key-changes-in-ombs-proposed), Substack. This is a secondary, opposition-framed summary of docket OMB-2026-0034 — useful as a starting set of categories, not as ground truth. Cross-check the cited 2 CFR 200 section against the actual NPRM text before relying on a category for precise claims, and see the "Using this codebook" notes at the bottom.

| # | Label | Section | What it covers | Framing in source |
| --- | --- | --- | --- | --- |
| 1 | Political control of grant awards | §200.205 | Political appointees conduct mandatory "pre-issuance review" of discretionary grants; can block awards on listed topics; awards must advance presidential priorities | Concern: political veto over science |
| 2 | Peer review loses binding status | §200.205(d) | Peer review recommendations become advisory, not determinative; appointees can override without cause | Impact: dismantles merit-based review system (NIH/NSF/DOE/NASA) |
| 3 | "Gold standard science" undefined test | §200.205 | Grants must show compliance with an undefined standard tied to Executive Order 14303 | Concern: undefined criteria enable discretion based on political alignment |
| 4 | Mid-award grant termination | §200.340 | Agencies can terminate active grants if "inconsistent with program goals or agency priorities," no fraud finding required | Problem: undermines multi-year research commitments |
| 5 | DEI and gender research restrictions | §200.300 | Prohibits funding DEI activities, "gender ideology"-related work, or gender transition assistance for under-19s, government-wide | Issue: affects research using separate funding streams for this work |
| 6 | International collaboration limits | §200.220 | Bars funds (including indirect costs) for collaboration with "covered foreign countries"/affiliated entities, beyond China alone | Concern: disrupts climate, astrophysics, genomics, epidemiology partnerships |
| 7 | Domestic-first research framework | §200.202(e) | International R&D elements require affirmative justification; foreign-entity awards need senior appointee approval | Impact: reverses standard collaborative practice |
| 8 | Organizational affiliation disqualification | §200.206 | Applicants can be denied for membership in organizations "advocating government overthrow" or "undermining safety/national security" | Risk: broad framing could chill civil rights/environmental/public health advocacy ties |
| 9 | E-Verify mandate | §200.303 | All recipients/subrecipients must enroll in DHS E-Verify; must report Final Nonconfirmations | Burden: administrative complexity; risk to institutions employing foreign researchers |
| 10 | OMB direct binding authority | — | OMB guidance in 2 CFR Subtitle A becomes binding regulation government-wide, effective 2026-10-01 | Consequence: agencies lose flexibility to shield programs via their own implementing rules |
| 11 | Conference attendance pre-approval | §200.432 | Conference costs require express agency pre-approval, written into award terms in advance | Impact: political gatekeeping of professional community access |
| 12 | Professional membership restrictions | §200.454 | Memberships require prior written approval and must be "necessary"; journal subscriptions categorically unallowable; advocacy memberships prohibited | Concern: restricts access to scientific literature and networks |
| 13 | Publication costs presumptively unallowable | §200.461 | Journal fees, article processing charges, open-access fees unallowable by default, case-by-case pre-approval required | Conflict: tension with 2022 OSTP open-access mandates |
| 14 | Public communication restricted | §200.421 | Public relations costs unallowable unless statutorily required | Effect: limits researchers communicating findings to public/press |
| 15 | Issue advocacy prohibition | §200.450 | Bars funding messaging for/against "particular social, political, or public policy positions" unrelated to statutory objectives; bars voter registration / influencing state executives | Concern: could bar discussion of findings on climate/public health if framed as "divisive ideologies" |
| 16 | Program goals must align with administration policies | §200.202 | Federal grant program goals must explicitly align with administration policies, embedded in regulatory text | Shift: solicitations structured around political agenda vs. scientific/statutory need |
| 17 | Funding opportunity posting exemptions | §200.204 | Agency heads may exempt competitions from public Grants.gov posting for "national security risk" or "national interest" | Concern: broad language could move entire competitions outside public view |
| 18 | Nonprofit eligibility restrictions | §200.202(d) | Agencies may restrict eligibility to specific IRS nonprofit categories | Potential: could exclude advocacy-affiliated scientific/civil-society orgs |
| 19 | OMB institutional oversight authority | — | OMB gains authority to require agency reporting on specific award recipients over time | Departure: historically insulated function becomes subject to political oversight |
| 20 | Waste, fraud, and abuse protections | — | Framing that the rule "improve[s] protections against waste, fraud, or abuse" in federal grant spending | Support: a primary argument cited by supporters of the rule — added post-hoc (2026-07-12), not from the original Substack source; see "Recoding log" below |

## Using this codebook

- **Multi-label, not single-label.** A single comment often invokes several of these points (e.g., peer review + international collaboration). Code as multi-label, not forced single-category.
- **Track direction separately from topic.** Two comments can both invoke point 5 (DEI/gender research restrictions) — one arguing it protects taxpayer neutrality, another arguing it censors research. Code (topic, stance) pairs, not just topic presence.
- **"Other" bucket is required.** Comments on procedural grounds (comment period length, agency process, drafting clarity) or substantive points outside this list should not be forced into one of the 19 — log them separately and revisit whether they warrant a 20th+ category if they recur.
- **Pro-rule arguments are under-specified here.** Because the source list is written critically of the rule, it's better at cataloguing objections than at cataloguing the affirmative case for each provision (e.g., accountability rationale for #4, cost-control rationale for #12/#13). Build out the "for" side of each topic inductively from actual supportive comments rather than assuming the inverse of the "Concern" column.

## Recoding log (post-hoc review of `data/processed/classification_results.csv`)

Maria Folino Gallo's review of an OpenAI-based classification run (see [`CLASSIFICATION_RESULTS.md`](CLASSIFICATION_RESULTS.md)) identified three phrase-based recoding rules, applied by [`R/15_recode_classification_results.R`](../R/15_recode_classification_results.R):

1. **New topic #20, "Waste, fraud, and abuse protections"** (table above) — a primary argument cited by supporters, not present in the original 19-point list (expected, per the "pro-rule arguments are under-specified" note above — this list was built from an opposition-framed source). Detected via the phrase "waste, fraud, or/and abuse" (case-insensitive, comma-tolerant).
2. **Topic #9 (E-Verify mandate) broadened** to also match "strengthening verification requirements" phrasing, not just literal "E-Verify" mentions — the same underlying provision (§200.303), described more casually.
3. **Topic #19 (OMB institutional oversight authority) broadened** to match the general phrase "OMB oversight," wider than the original narrow Substack-sourced definition (OMB's specific new reporting-authority provision) — retained deliberately per Maria Folino Gallo's review, even though it's a broader usage than the source's own definition.

**Stance for all three is tied to the comment's own overall `rule_stance`, not hardcoded to `[support]`** — checked empirically before implementing, since the recoding request was based on the premise that these phrases are characteristically used by supporters:

| Rule | Distinct texts matched | Stance split |
| --- | --- | --- |
| Topic 20 (waste/fraud/abuse) | 341 | 217 support / 120 oppose / 4 mixed |
| Topic 9 (verification requirements) | 191 | 189 support / 2 oppose |
| Topic 19 (OMB oversight) | 19 | 18 oppose / 1 unclear / **0 support** |

Topic 19's split is the reverse of "cited by supporters" — every matched comment found was an opponent warning about new OMB oversight authority (e.g. "the US will pay a heavy price if this new OMB oversight comes to pass"), not a supporter. The topic itself (OMB gaining oversight authority) is still correctly identified by the phrase; only the assumed stance direction was wrong, which is exactly why stance is tied to each comment's own `rule_stance` rather than hardcoded. Topic 20 is more mixed than expected too (a third of matches are opponents, likely critiquing the rule's stated justification rather than endorsing it). Topic 9 is the one rule where the original "cited by supporters" premise holds up well (189 of 191).

Rows with `rule_stance == "unclear"` are left un-recoded for that topic (no valid support/oppose/mixed value to assign) and flagged in the output's `recode_notes` column instead of guessed.

## Task 3 codebook: organization type taxonomy

Reference taxonomy for classifying the 360 comments in `comments_raw.csv` with a non-blank `Organization Name` (see README's Goal 3, [`docs/DATA_OVERVIEW.md`](DATA_OVERVIEW.md)'s Table 3/4/5). Built by reading all 349 distinct organization names in this docket directly (not a keyword/regex classifier, and not an external database match — Carpenter et al.'s wealth-database matching doesn't apply here, see [`METHODS_NOTES.md`](METHODS_NOTES.md)) — the full 349-row mapping is [`organization_type_lookup.csv`](organization_type_lookup.csv), joined onto comments by `Organization Name` in `R/13_organization_types.R`.

| # | Type | What it covers | Examples from this docket |
| --- | --- | --- | --- |
| 1 | `professional_scientific_society` | Discipline-based professional/scientific/medical societies and academies (not disease-specific patient advocacy, not industry trade groups) | American Chemical Society, American Mathematical Society, American College of Physicians, Radiological Society of North America |
| 2 | `university_higher_ed` | Universities, colleges, university-affiliated research/policy units, and associations of universities/academic programs | Duke University, MIT, Yale University, Association of American Universities, UCLA EPSS |
| 3 | `research_institute_foundation` | Independent or hospital-affiliated research institutes/foundations that aren't degree-granting universities | Dana-Farber Cancer Institute, Benaroya Research Institute, Kessler Foundation, Mass General Brigham |
| 4 | `disease_patient_advocacy` | Disease- or condition-specific patient advocacy and research-funding foundations | ALS Network, American Lung Association, Cure SMA, National Tay-Sachs & Allied Diseases Association |
| 5 | `industry_trade_association` | Trade/business/professional (non-scientific) associations representing a sector or occupation | American Public Transportation Association, Appraisal Institute, Grant Professionals Association, Chamber of Southern Arizona |
| 6 | `government_or_quasi_government` | Municipal/state government bodies, school districts, workforce boards, government-employee unions | Alaska Municipal League, Waller ISD, Delaware Developmental Disabilities Council |
| 7 | `company_or_consultancy` | For-profit businesses, consultancies, sole proprietorships | AIQ Global Inc., Big Glasses Consulting, HHM CPAs |
| 8 | `general_nonprofit_social_services` | Community/social-service nonprofits, museums, arts/environmental orgs, religious organizations, and general (non-disease-specific) policy/advocacy nonprofits | Ability360, All Saints Episcopal Church Pasadena, Southern Environmental Law Center, Third Way |
| 9 | `coalition_or_joint_letter` | Explicit multi-organization sign-on submissions (not a standing organization in its own right) | "323 multi-sector organizations requesting a 90-day comment period," "CORRECTED 323 Joint Commenters for Extension of Time" |
| 10 | `unclear_or_other` | Ambiguous acronyms, placeholder/blank-equivalent names, or names that don't resolve to a real identifiable organization | "AHA" (ambiguous acronym), "Anonymous," "N/A," "Withheld for safety reasons" |

**Notes on this codebook:**

- **Single-label, unlike the 19-point argument codebook above** — each organization gets exactly one type, since it's classifying *who* is speaking, not *what* they argue.
- **Judgment calls are flagged in `organization_type_lookup.csv`'s `notes` column**, not silently made — e.g. ambiguous acronyms ("AHA," "NEA," "CalCSA"), organizations that could plausibly sit in more than one bucket (religious orgs and general community nonprofits are both folded into `general_nonprofit_social_services` rather than split out, since there are few of each), and cases inferred from a name alone without external verification. Treat these as reasonable best guesses, not verified facts — a manual spot-check against a sample would be worth doing before treating org-type splits as precise (same "Validation sample" principle as the stance classifier, see README's Reproducibility requirements).
- **`coalition_or_joint_letter` is small (3 orgs) but structurally distinct** — these are one-time multi-signer submissions, not standing organizations, so their "commenter" isn't really comparable to the other 346 rows.
