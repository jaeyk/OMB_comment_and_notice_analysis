"""Compare the 2026-07-09 snapshot with the rest of the final docket, under one classification run.

Splits data/raw/Public-comments_12Sept2026_FINAL.csv into
  snapshot:  ids also in data/raw/comments_raw.csv (51,055 rows)
  remainder: every other Public Submission (the comments posted after the snapshot)
and compares them using one notebook run's saved classifications (no API calls), so any
difference is in the comments, not the classifier. Labels and commenter type come from
python/final_run_labels.py (commenter type follows R/00_setup.R, not the notebook).

Usage, from the repo root (needs pandas):
  python python/final_run_snapshot_vs_remainder.py      # v5 run -> outputs/final_run_v5/snapshot_vs_remainder/
  python python/final_run_snapshot_vs_remainder.py v4   # v4 run -> outputs/final_run/snapshot_vs_remainder/
"""
import sys

import pandas as pd

from final_run_labels import RUNS, STANCES, load_labeled, pct_table, topic_labels

RUN = sys.argv[1] if len(sys.argv) > 1 else 'v5'
OUT_DIR = RUNS[RUN]['out'] / 'snapshot_vs_remainder'
OUT_DIR.mkdir(parents=True, exist_ok=True)

# --- load + label every comment ---
raw = load_labeled(RUN)
raw = raw[raw['Document Type'] == 'Public Submission'].copy()
snapshot_ids = set(pd.read_csv('data/raw/comments_raw.csv', dtype=str, usecols=['Document ID'])['Document ID'])
raw['part'] = raw['Document ID'].isin(snapshot_ids).map({True: 'snapshot', False: 'remainder'})
raw['n_chars'] = raw['Comment'].str.len()
cls = pd.read_csv(RUNS[RUN]['proc'] / 'stance_classifications_openai.csv', dtype=str)
topic_cols = [c for c in cls.columns if c.startswith('topic')]

topic_label = topic_labels()
parts = ['snapshot', 'remainder']
classified = raw[raw['rule_stance'].notna()]

# --- 1. composition: size, posting dates, who, attachments, length, duplication ---
rows = []
for p in parts:
    d = raw[raw['part'] == p]
    tb = d[(d['Comment'].str.strip() != '') & ~d['is_see_attached']]
    copies = tb.groupby('text_hash').size()
    rows.append({
        'part': p, 'n': len(d),
        'posted_from': d['Posted Date'].min()[:10], 'posted_to': d['Posted Date'].max()[:10],
        **{f'pct_{t}': round(100 * (d['commenter_type'] == t).mean(), 2)
           for t in ['individual', 'anonymous', 'organization']},
        'pct_has_attachment': round(100 * d['has_attachment'].mean(), 2),
        'pct_see_attached': round(100 * d['is_see_attached'].mean(), 2),
        'median_chars': int(tb['n_chars'].median()),
        'distinct_texts': len(copies),
        'pct_in_exact_dup_group': round(100 * copies[copies > 1].sum() / copies.sum(), 2),
        'largest_group': int(copies.max()),
        'pct_classified': round(100 * d['rule_stance'].notna().mean(), 2),
    })
composition = pd.DataFrame(rows).set_index('part')
composition.to_csv(OUT_DIR / 'composition.csv')

# --- 2. form letters: biggest texts overall, copies in each part ---
tb_all = raw[(raw['Comment'].str.strip() != '') & ~raw['is_see_attached']]
top = tb_all.groupby('text_hash').size().nlargest(10).index
form = (tb_all[tb_all['text_hash'].isin(top)]
        .groupby(['text_hash', 'part']).size().unstack(fill_value=0).reindex(columns=parts, fill_value=0))
form['total'] = form.sum(axis=1)
form['rule_stance'] = cls.set_index('text_hash')['rule_stance'].reindex(form.index)
form['text_start'] = tb_all.drop_duplicates('text_hash').set_index('text_hash')['Comment'].str[:80].reindex(form.index)
form = form.sort_values('total', ascending=False)
form.to_csv(OUT_DIR / 'top_form_letters.csv')
# how much of the remainder repeats a text already seen in the snapshot
snap_hashes = set(tb_all.loc[tb_all['part'] == 'snapshot', 'text_hash'])
rem_tb = tb_all[tb_all['part'] == 'remainder']
pct_rem_repeats_snapshot_text = round(100 * rem_tb['text_hash'].isin(snap_hashes).mean(), 2)

# --- 3. stance: overall, distinct-text, by commenter type ---
stance = pct_table(classified, 'part', 'rule_stance', STANCES).reindex(parts)
distinct = pct_table(classified[~classified['is_see_attached']].drop_duplicates(['part', 'text_hash']),
                     'part', 'rule_stance', STANCES).reindex(parts)
stance.to_csv(OUT_DIR / 'stance_raw.csv')
distinct.to_csv(OUT_DIR / 'stance_distinct_text.csv')
by_type = pd.concat({p: pct_table(classified[classified['part'] == p], 'commenter_type', 'rule_stance', STANCES)
                     for p in parts}, names=['part'])
by_type.to_csv(OUT_DIR / 'stance_by_commenter_type.csv')

# --- 4. topics: % of classified comments invoking each topic, and % support among invokers ---
trows = []
for col in topic_cols:
    r = {'topic': topic_label[col]}
    for p in parts:
        d = classified[classified['part'] == p]
        inv = d[col].isin(['support', 'oppose', 'mixed'])
        r[f'pct_invoking_{p}'] = round(100 * inv.mean(), 2)
        r[f'pct_support_among_invokers_{p}'] = round(100 * (d.loc[inv, col] == 'support').mean(), 2) if inv.any() else None
    trows.append(r)
topics = pd.DataFrame(trows)
topics['invoking_diff_pp'] = (topics['pct_invoking_remainder'] - topics['pct_invoking_snapshot']).round(2)
topics = topics.sort_values('pct_invoking_snapshot', ascending=False)
topics['rank_snapshot'] = range(1, len(topics) + 1)
topics['rank_remainder'] = topics['pct_invoking_remainder'].rank(ascending=False, method='min').astype(int)
topics.to_csv(OUT_DIR / 'topics.csv', index=False)
# topic invocation by commenter type within each part (organizations' topic-4 emphasis etc.)
inv = classified[topic_cols].isin(['support', 'oppose', 'mixed'])
topic_by_type = (100 * inv.groupby([classified['part'], classified['commenter_type']]).mean()).round(2)
topic_by_type.columns = [topic_label[c] for c in topic_by_type.columns]
topic_by_type.to_csv(OUT_DIR / 'topics_by_commenter_type.csv')

pd.set_option('display.width', 250)
pd.set_option('display.max_columns', 30)
pd.set_option('display.max_colwidth', 60)
print(composition.T, '\n')
print(form, '\n')
print('remainder text-bearing comments repeating a snapshot text:', pct_rem_repeats_snapshot_text, '%\n')
print('stance raw\n', stance, '\n\nstance distinct\n', distinct, '\n\nby type\n', by_type, '\n')
print(topics.to_string(index=False), '\n')
print(topic_by_type.iloc[:, :6])
