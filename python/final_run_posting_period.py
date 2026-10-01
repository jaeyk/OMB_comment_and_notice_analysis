"""Stance by posting period for a final-docket run, plus agreement with the earlier run.

Takes per-comment rule stance from python/final_run_labels.py (one notebook run's saved
classifications, no API calls). Then:

1. tabulates stance by posting month and by batch (original 51k snapshot / 1,267
   post-deadline batch / everything posted after 2026-07-14) ->
   <run output dir>/stance_summary/stance_by_posting_period.csv
2. prints agreement between this run and the earlier run
   (data/processed/classification_joined_final.csv) on the original 51k comments.

Usage, from the repo root (needs pandas):
  python python/final_run_posting_period.py      # v5 run -> outputs/final_run_v5/
  python python/final_run_posting_period.py v4   # v4 run -> outputs/final_run/
"""
import sys

import pandas as pd

from final_run_labels import RUNS, load_labeled

RUN = sys.argv[1] if len(sys.argv) > 1 else 'v5'
OUT_CSV = RUNS[RUN]['out'] / 'stance_summary' / 'stance_by_posting_period.csv'
STANCES = ['oppose', 'support', 'unclear', 'mixed', 'unclassified']


def ids(path):
    return set(pd.read_csv(path, dtype=str, usecols=['Document ID'])['Document ID'])


df = load_labeled(RUN)
df['stance'] = df['rule_stance'].fillna('unclassified')
df['posted_month'] = df['Posted Date'].str[:7]
old_ids, new_ids = ids('data/raw/comments_raw.csv'), ids('data/raw/comments_new_20260714T151838Z.csv')
df['batch'] = 'posted after 2026-07-14'
df.loc[df['Document ID'].isin(new_ids), 'batch'] = '1,267 post-deadline batch'
df.loc[df['Document ID'].isin(old_ids), 'batch'] = 'original 51k snapshot'

out = []
for grouping in ['posted_month', 'batch']:
    tab = pd.crosstab(df[grouping], df['stance']).reindex(columns=STANCES, fill_value=0)
    pct = (100 * tab.div(tab.sum(axis=1), axis=0)).round(2).add_prefix('pct_')
    pct.insert(0, 'n', tab.sum(axis=1))
    out.append(pct.rename_axis('group').reset_index().assign(grouping=grouping))
out = pd.concat(out)[['grouping', 'group', 'n'] + [f'pct_{s}' for s in STANCES]]
OUT_CSV.parent.mkdir(parents=True, exist_ok=True)
out.to_csv(OUT_CSV, index=False)
print(out.to_string(index=False))

# agreement with the earlier run; the 10 duplicated Document IDs are excluded (not unique keys)
final = df[~df['Document ID'].duplicated(keep=False) & df['rule_stance'].notna()]
earlier = pd.read_csv('data/processed/classification_joined_final.csv', dtype=str,
                      usecols=['comment_id', 'rule_stance'], keep_default_na=False)
earlier = earlier[~earlier['rule_stance'].isin(['', 'NA'])]
pairs = earlier.merge(final[['Document ID', 'rule_stance']], left_on='comment_id',
                      right_on='Document ID', suffixes=('_earlier', '_final'))
agree = (pairs['rule_stance_earlier'] == pairs['rule_stance_final'])
print(f'\nagreement with earlier run: {agree.sum():,} / {len(pairs):,} = {100 * agree.mean():.2f}%')
print(pairs[~agree].value_counts(['rule_stance_earlier', 'rule_stance_final']).to_string())
