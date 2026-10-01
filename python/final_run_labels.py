"""Per-comment stance labels for the final-docket runs, rebuilt from saved classifications (no API calls).

Two runs of the notebook classified data/raw/Public-comments_12Sept2026_FINAL.csv with the same
comment-text classifications but different attachment steps:
  v4  python/OMB-rule-stance-analysis_v4.ipynb  read attachments only for comments whose text
      starts with "see attached", and an attachment label only filled a BLANK text label.
  v5  python/OMB-rule-stance-analysis_v5.ipynb  read attachments for every comment that has one,
      and an attachment label also REPLACES an `unclear` text label (data_update.md, section 5).

load_labeled(run) returns one row per row of the raw CSV with the notebook's merge rule applied, plus
  commenter_type    R/00_setup.R's classify_commenter_type() (anon* names count as anonymous),
                    not the notebook's (blank name = anonymous)
  org_subtype       the notebook's national / institution / unknown keyword heuristic (organizations only)
  stance_source     comment_text | attachment_fill (text had no label) |
                    attachment_replaces_unclear | unclassified
  attachment_status for comments with an attachment: classified | no_text_extracted | download_failed

Run as a script (python python/final_run_labels.py [v4|v5], default v5) to write
  data/processed/final_run_v5/comment_labels.csv       per-comment labels (gitignored)
  outputs/final_run_v5/stance_summary/stance_source.csv, stance_by_commenter_type_repo.csv,
  stance_by_org_subtype_repo.csv, unread_attachments.csv
Needs pandas. Run from the repo root.
"""
import hashlib
import json
import re
import sys
from pathlib import Path

import pandas as pd

FINAL_CSV = 'data/raw/Public-comments_12Sept2026_FINAL.csv'
RUNS = {
    'v4': {'proc': Path('data/processed/final_run'), 'out': Path('outputs/final_run'), 'replace_unclear': False},
    'v5': {'proc': Path('data/processed/final_run_v5'), 'out': Path('outputs/final_run_v5'), 'replace_unclear': True},
}
STANCES = ['oppose', 'support', 'unclear', 'mixed']

# the notebook's org_subtype() keyword rules
NATIONAL = re.compile(r'\b(national|american|associ|society|coalition|federation|council|'
                      r'alliance|consortium|institute of|academy|conference of|league|network|'
                      r'foundation)\b', re.I)
WITHHELD = re.compile(r'^(withheld|anonymous|n/?a|none|self|individual|the united states)', re.I)


def normalize(t):
    return re.sub(r'\s+', ' ', t.strip().lower())


def text_hash(t):
    # identical to the notebook's text_hash()
    return hashlib.sha1(normalize(t).encode('utf-8')).hexdigest()[:16]


def commenter_type(df):
    # R/00_setup.R's classify_commenter_type()
    full_name = (df['First Name'].str.strip() + ' ' + df['Last Name'].str.strip()).str.strip()
    anon = full_name.str.contains(r'\banon\w*\b', case=False, regex=True) | (full_name == '')
    return (pd.Series('individual', index=df.index)
            .mask(anon, 'anonymous')
            .mask(df['Organization Name'].str.strip() != '', 'organization'))


def org_subtype(name):
    # the notebook also tracks confidence (INSTITUTION match, both, neither); the label only
    # depends on whether a NATIONAL keyword is present
    if not name or WITHHELD.search(name):
        return 'unknown'
    return 'national' if NATIONAL.search(name) else 'institution'


def has_attachment(s):
    # the notebook's _has_attach()
    return any(p.strip().startswith('http') for p in re.split(r'[,\s]+', str(s)))


def topic_labels():
    return {f"topic{t['id']}_stance": f"{t['id']}. {t['label']}"
            for t in json.load(open('python/codebook_hypotheses_v2.json'))['topics']}


def load_labeled(run='v5'):
    cfg = RUNS[run]
    proc = cfg['proc']
    raw = pd.read_csv(FINAL_CSV, dtype=str, keep_default_na=False)
    raw['text_hash'] = raw['Comment'].map(text_hash)
    raw['commenter_type'] = commenter_type(raw)
    raw['org_subtype'] = raw['Organization Name'].str.strip().map(org_subtype).where(
        raw['commenter_type'] == 'organization', 'n/a')
    raw['has_attachment'] = raw['Attachment Files'].map(has_attachment)
    raw['is_see_attached'] = raw['Comment'].map(normalize).str.match(r'^see\s+attach(ed|ment)')

    cls = pd.read_csv(proc / 'stance_classifications_openai.csv', dtype=str)
    stance_cols = ['rule_stance'] + [c for c in cls.columns if c.startswith('topic')]
    n_raw = len(raw)
    raw = raw.merge(cls.drop(columns='n_comments_with_this_text'), on='text_hash', how='left')
    assert len(raw) == n_raw, 'text_hash merge inflated rows'

    # one attachment label per comment: the longest extracted attachment, as in the notebook
    att = pd.read_csv(proc / 'attachment_classifications.csv', dtype=str)
    texts = pd.read_csv(proc / 'attachment_texts.csv', usecols=['comment_id', 'char_count'])
    longest = texts.sort_values('char_count', ascending=False).drop_duplicates('comment_id')
    att = (att.merge(longest, on='comment_id', how='left')
              .sort_values('char_count', ascending=False)
              .drop_duplicates('comment_id')
              .set_index('comment_id'))
    a = pd.DataFrame({c: raw['Document ID'].map(att[c]) for c in stance_cols})

    raw['text_rule_stance'] = raw['rule_stance']
    raw['attach_rule_stance'] = a['rule_stance']
    blank = raw['rule_stance'].isna() & a['rule_stance'].notna()
    unclear = (raw['rule_stance'] == 'unclear') & a['rule_stance'].notna() & cfg['replace_unclear']
    for c in stance_cols:
        raw.loc[blank | unclear, c] = a.loc[blank | unclear, c]
    raw['stance_source'] = 'comment_text'
    raw.loc[blank, 'stance_source'] = 'attachment_fill'
    raw.loc[unclear, 'stance_source'] = 'attachment_replaces_unclear'
    raw.loc[raw['rule_stance'].isna(), 'stance_source'] = 'unclassified'

    failed = set(pd.read_csv(proc / 'attachment_download_failures.csv', dtype=str)['comment_id'])
    raw['attachment_status'] = ''
    raw.loc[raw['has_attachment'], 'attachment_status'] = 'no_text_extracted'
    raw.loc[raw['has_attachment'] & raw['Document ID'].isin(failed), 'attachment_status'] = 'download_failed'
    raw.loc[raw['has_attachment'] & a['rule_stance'].notna(), 'attachment_status'] = 'classified'
    return raw


def pct_table(df, by, col='rule_stance', cats=STANCES):
    tab = pd.crosstab(df[by], df[col]).reindex(columns=cats, fill_value=0)
    out = (100 * tab.div(tab.sum(axis=1), axis=0)).round(2).add_prefix('pct_')
    out.insert(0, 'n', tab.sum(axis=1))
    return out


if __name__ == '__main__':
    run = sys.argv[1] if len(sys.argv) > 1 else 'v5'
    cfg = RUNS[run]
    out_dir = cfg['out'] / 'stance_summary'
    out_dir.mkdir(parents=True, exist_ok=True)
    df = load_labeled(run)
    keep = ['Document ID', 'Document Type', 'Posted Date', 'text_hash', 'commenter_type', 'org_subtype',
            'has_attachment', 'attachment_status', 'stance_source', 'text_rule_stance',
            'attach_rule_stance'] + ['rule_stance'] + [c for c in df.columns if c.startswith('topic')]
    df[keep].rename(columns={'Document ID': 'comment_id'}).to_csv(cfg['proc'] / 'comment_labels.csv', index=False)

    src = df['stance_source'].value_counts().rename_axis('stance_source').reset_index(name='n')
    src.to_csv(out_dir / 'stance_source.csv', index=False)
    labeled = df[df['rule_stance'].notna()]
    by_type = pct_table(labeled, 'commenter_type')
    by_type.to_csv(out_dir / 'stance_by_commenter_type_repo.csv')
    by_sub = pct_table(labeled[labeled['commenter_type'] == 'organization'], 'org_subtype')
    by_sub.to_csv(out_dir / 'stance_by_org_subtype_repo.csv')
    status = (df[df['has_attachment']]
              .groupby(['attachment_status', 'text_rule_stance'], dropna=False).size()
              .unstack(fill_value=0))
    unread = df[df['has_attachment'] & (df['attachment_status'] != 'classified')]
    unread[['Document ID', 'commenter_type', 'attachment_status', 'text_rule_stance', 'rule_stance',
            'Attachment Files']].rename(columns={'Document ID': 'comment_id'}).to_csv(
        out_dir / 'unread_attachments.csv', index=False)

    pd.set_option('display.width', 200)
    print(f'run {run}: {len(df):,} rows\n')
    print(src.to_string(index=False), '\n')
    print(pct_table(labeled.assign(all='all'), 'all'), '\n')
    print(by_type, '\n')
    print(by_sub, '\n')
    print('comments with an attachment, by attachment status x text label:\n', status, '\n')
    still_unclear = unread[unread['text_rule_stance'].isin(['unclear']) | unread['text_rule_stance'].isna()]
    print(f'attachment never read and no usable text label: {len(still_unclear):,}')
    print(still_unclear['commenter_type'].value_counts().to_string())
