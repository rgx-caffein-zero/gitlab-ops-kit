// 集計ロジックのテスト: node --test tests/js/
'use strict';

const test = require('node:test');
const assert = require('node:assert');
const A = require('../../overlay/public/ops-dashboard/aggregate.js');

const cfg = {
  timezone: 'Asia/Tokyo',
  type_prefix: '種別:',
  priority_prefix: '優先度:',
  type_labels: ['種別:アラート', '種別:問い合わせ', '種別:不具合', '種別:機能追加', '種別:保守作業'],
  priority_labels: ['優先度:緊急', '優先度:高', '優先度:中', '優先度:低'],
  status_labels: ['アラート受付', 'アラート対応中', '経過観察', '問い合わせ受付', '開発対応待ち', '開発受付', '開発中', 'レビュー中', '完了'],
  development_status_labels: ['開発受付', '開発中', 'レビュー中', '完了'],
  alert_type: '種別:アラート',
  inquiry_type: '種別:問い合わせ',
  recurrence_label: '再発',
  exclude_title_prefixes: ['週次アラートログ']
};

let seq = 0;
function issue(repo, labels, created, closed, title) {
  seq += 1;
  return {
    id: seq, iid: seq, project_id: repo === 'ai-ocr' ? 1 : 2, title: title || 't' + seq, labels,
    created_at: created, closed_at: closed || null, state: closed ? 'closed' : 'opened',
    references: { full: 'maintenance/' + repo + '#' + seq }, web_url: 'http://x/' + seq
  };
}

const issues = [
  issue('ai-ocr', ['種別:アラート', '優先度:高', '経過観察'], '2026-12-02T01:00:00Z', '2026-12-05T01:00:00Z'),
  issue('ai-ocr', ['種別:アラート', '優先度:中', '完了'], '2026-12-03T01:00:00Z', '2026-12-10T01:00:00Z'),
  issue('ai-ocr', ['種別:アラート', '優先度:緊急', '開発中', '再発'], '2026-12-08T01:00:00Z'),
  issue('avs', ['種別:アラート', '優先度:緊急', 'アラート対応中'], '2026-12-09T01:00:00Z'),
  issue('ai-ocr', ['種別:問い合わせ', '優先度:中', '開発対応待ち'], '2026-12-04T01:00:00Z'),
  issue('ai-ocr', ['種別:不具合', '優先度:中', 'レビュー中'], '2026-12-05T01:00:00Z'),
  issue('avs', ['種別:機能追加', '優先度:低', '開発受付'], '2026-11-20T01:00:00Z'),
  // 日本時間では 12/1 0:30（UTC では 11/30）
  issue('avs', ['種別:保守作業', '優先度:低', '開発受付'], '2026-11-30T15:30:00Z'),
  // 11月に作って12月にクローズ
  issue('avs', ['種別:不具合', '優先度:高', '完了'], '2026-11-10T01:00:00Z', '2026-12-01T03:00:00Z'),
  issue('ops-lab', ['種別:アラート'], '2026-12-07T00:00:00Z', null, '週次アラートログ 2026-12-07〜'),
  issue('ai-ocr', [], '2026-12-06T00:00:00Z')
];

const dec = { from: '2026-12', to: '2026-12' };

test('月の区切りは日本時間', () => {
  assert.strictEqual(A.monthKey('2026-11-30T15:30:00Z', 'Asia/Tokyo'), '2026-12');
  assert.strictEqual(A.monthKey('2026-11-30T14:59:59Z', 'Asia/Tokyo'), '2026-11');
});

test('月の一覧と加算', () => {
  assert.deepStrictEqual(A.monthsBetween('2026-11', '2027-02'), ['2026-11', '2026-12', '2027-01', '2027-02']);
  assert.strictEqual(A.addMonths('2026-12', -11), '2026-01');
  assert.strictEqual(A.addMonths('2026-12', 1), '2027-01');
});

test('週次アラートログは集計から除く', () => {
  const items = A.prepare(issues, cfg, {});
  assert.ok(!items.some((it) => it.issue.title.startsWith('週次アラートログ')));
});

test('種別ごとの件数（12月）', () => {
  const items = A.prepare(issues, cfg, {});
  const s = A.summary(items, cfg, dec, [5]);
  assert.deepStrictEqual(s.rows['種別:アラート'], { created: 4, closed: 2, openAtEnd: 2 });
  assert.deepStrictEqual(s.rows['種別:保守作業'], { created: 1, closed: 0, openAtEnd: 1 }, '日本時間の12/1は12月');
  assert.deepStrictEqual(s.rows['種別:不具合'], { created: 1, closed: 1, openAtEnd: 1 });
  assert.deepStrictEqual(s.rows['種別:機能追加'], { created: 0, closed: 0, openAtEnd: 1 }, '11月作成の未完了は期末未完了に入る');
  assert.strictEqual(s.alert.development, 2, '開発・作業ボードの状態のアラート（完了・開発中）');
  assert.strictEqual(s.alert.recurrence, 1);
  assert.strictEqual(s.inquiryLinked, 1);
  assert.strictEqual(s.rows[A.NONE_TYPE].created, 1, '種別なしも数える');
  assert.deepStrictEqual(s.types.slice(0, 2), ['種別:アラート', '種別:問い合わせ'], '定義の順に並ぶ');
});

test('絞り込み（リポジトリ・種別・優先度・状態）', () => {
  assert.strictEqual(A.prepare(issues, cfg, { repos: ['avs'] }).length, 4);
  assert.strictEqual(A.prepare(issues, cfg, { types: ['種別:アラート'] }).length, 4);
  assert.strictEqual(A.prepare(issues, cfg, { priorities: ['優先度:緊急'] }).length, 2);
  assert.strictEqual(A.prepare(issues, cfg, { statuses: ['開発受付'] }).length, 2);
  assert.strictEqual(A.prepare(issues, cfg, { repos: ['avs'], priorities: ['優先度:低'] }).length, 2);
});

test('月別の推移', () => {
  const items = A.prepare(issues, cfg, {});
  const m = A.monthly(items, cfg, ['2026-11', '2026-12']);
  const alert = m.createdByType.find((s) => s.name === '種別:アラート');
  assert.deepStrictEqual(alert.values, [0, 4]);
  assert.deepStrictEqual(m.closed, [0, 3]);
  // 11月末: 機能追加・不具合(11/10) の2件。12月末: 未完了は アラート2・問い合わせ1・不具合1(レビュー中)・機能追加1・保守作業1・種別なし1
  assert.deepStrictEqual(m.openAtEnd, [2, 7]);
});

test('内訳と一覧', () => {
  const items = A.prepare(issues, cfg, {});
  assert.deepStrictEqual(A.breakdown(items, dec, 'repo'), { 'ai-ocr': 6, avs: 2 });
  const pt = A.priorityByType(items, cfg, dec);
  assert.strictEqual(pt['種別:アラート']['優先度:緊急'], 2);
  const list = A.listInPeriod(items, dec);
  assert.strictEqual(list.length, 8);
  assert.ok(list[0].issue.created_at >= list[list.length - 1].issue.created_at, '新しい順');
});

test('週次アラートログのコメント数', () => {
  const notes = [
    { system: false, created_at: '2026-12-08T01:00:00Z' },
    { system: true, created_at: '2026-12-08T02:00:00Z' },
    { system: false, created_at: '2027-01-01T01:00:00Z' }
  ];
  assert.strictEqual(A.countLogNotes(notes, dec, 'Asia/Tokyo'), 1);
});

test('CSV は BOM 付きで、カンマや引用符をエスケープする', () => {
  const csv = A.toCsv([['a', 'b,c', 'd"e'], [1, null, '改行\nあり']]);
  assert.ok(csv.startsWith('﻿'));
  assert.strictEqual(csv.slice(1), 'a,"b,c","d""e"\r\n1,,"改行\nあり"\r\n');
});

test('CSV では数式として実行される文字列の先頭に \' を付ける（数値はそのまま）', () => {
  const csv = A.toCsv([['=HYPERLINK("http://x")', '+1', '-a', '@SUM(A1)', 'ふつう', -3, 5]]);
  assert.strictEqual(csv.slice(1), '"\'=HYPERLINK(""http://x"")",\'+1,\'-a,\'@SUM(A1),ふつう,-3,5\r\n');
});
