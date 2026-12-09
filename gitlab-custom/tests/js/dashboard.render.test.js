// 集計画面の描画テスト（ブラウザの代わりに jsdom を使い、GitLab の API は偽物で返す）
//   JSDOM_PATH=<jsdom の場所> node --test tests/js/dashboard.render.test.js
// jsdom がない環境では飛ばす（npm install jsdom で入れる）。
'use strict';

const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const path = require('node:path');

let JSDOM;
try {
  ({ JSDOM } = require(process.env.JSDOM_PATH || 'jsdom'));
} catch (e) {
  JSDOM = null;
}

const root = path.join(__dirname, '..', '..', 'overlay', 'public', 'ops-dashboard');
const aggregateSrc = fs.readFileSync(path.join(root, 'aggregate.js'), 'utf8');
const dashboardSrc = fs.readFileSync(path.join(root, 'dashboard.js'), 'utf8');

const config = {
  enabled: true, menu_title: '集計', timezone: 'Asia/Tokyo', type_prefix: '種別:', priority_prefix: '優先度:',
  type_labels: ['種別:アラート', '種別:問い合わせ', '種別:不具合'],
  priority_labels: ['優先度:緊急', '優先度:高', '優先度:中', '優先度:低'],
  status_labels: ['アラート対応中', '経過観察', '問い合わせ受付', '開発対応待ち', '開発中', '完了'],
  development_status_labels: ['開発中', '完了'],
  alert_type: '種別:アラート', inquiry_type: '種別:問い合わせ', recurrence_label: '再発',
  exclude_title_prefixes: ['週次アラートログ'], weekly_alert_log_prefix: '週次アラートログ',
  group_id: 7, group_path: 'maintenance', group_name: 'maintenance', api_base: '/api/v4', web_base: '', initial_project: ''
};

function now(offsetDays) {
  return new Date(Date.now() + offsetDays * 86400000).toISOString();
}

const issues = [
  { id: 1, iid: 1, project_id: 1, title: '<img src=x onerror=alert(1)>応答遅延', labels: ['種別:アラート', '優先度:高', '完了'],
    created_at: now(-3), closed_at: null, state: 'opened', references: { full: 'maintenance/ai-ocr#1' }, web_url: 'http://x/1' },
  { id: 2, iid: 2, project_id: 1, title: '精度の問い合わせ', labels: ['種別:問い合わせ', '優先度:中', '開発対応待ち'],
    created_at: now(-2), closed_at: null, state: 'opened', references: { full: 'maintenance/ai-ocr#2' }, web_url: 'http://x/2' },
  { id: 3, iid: 3, project_id: 1, title: '精度改善', labels: ['種別:不具合', '優先度:中', '開発中'],
    created_at: now(-2), closed_at: null, state: 'opened', references: { full: 'maintenance/ai-ocr#3' }, web_url: 'http://x/3' },
  { id: 4, iid: 1, project_id: 2, title: '週次アラートログ 今週', labels: ['種別:アラート'],
    created_at: now(-1), closed_at: null, state: 'opened', references: { full: 'maintenance/ops-lab#1' }, web_url: 'http://x/4' }
];

function fakeFetch(requests) {
  return (url) => {
    requests.push(url);
    let body = [];
    if (url.startsWith('/api/v4/groups/7/issues')) body = issues;
    else if (url.startsWith('/api/v4/projects/2/issues/1/notes')) body = [{ system: false, created_at: now(-1) }, { system: true, created_at: now(-1) }];
    else if (url.startsWith('/api/v4/projects/1/issues/2/links')) body = [{ labels: ['種別:不具合', '開発中'] }];
    return Promise.resolve({
      ok: true, status: 200,
      headers: { get: () => '' },
      json: () => Promise.resolve(body)
    });
  };
}

function settle(window) {
  return new Promise((resolve) => window.setTimeout(resolve, 50)).then(() => new Promise((r) => window.setTimeout(r, 50)));
}

test('集計画面が描画され、数字・グラフ・一覧が出る', { skip: !JSDOM && 'jsdom がありません' }, async () => {
  const dom = new JSDOM(
    `<!DOCTYPE html><div id="ops-dashboard" data-config='${JSON.stringify(config).replace(/'/g, '&#39;')}'></div>`,
    { url: 'http://gitlab.test/groups/maintenance/-/ops_dashboard', runScripts: 'outside-only' }
  );
  const { window } = dom;
  const requests = [];
  window.fetch = fakeFetch(requests);
  window.eval(aggregateSrc);
  window.eval(dashboardSrc);
  await settle(window);

  const doc = window.document;
  const text = doc.getElementById('ops-dashboard').textContent;
  assert.ok(!/読み込みに失敗/.test(text), text.slice(0, 200));
  assert.ok(text.includes('種別ごとの件数'));
  assert.ok(doc.querySelectorAll('svg.ops-chart').length === 2, 'グラフが2つ');
  assert.ok(doc.querySelectorAll('svg.ops-chart rect').length >= 1, '棒が描かれている');

  const cards = [...doc.querySelectorAll('.ops-card-value')].map((e) => e.textContent);
  assert.deepStrictEqual(cards, ['3', '0', '3', '1'], '起票3（週次ログは除く）・クローズ0・未完了3・開発で恒久対策1');

  const rows = [...doc.querySelectorAll('.ops-table tr')].map((tr) => tr.textContent);
  assert.ok(rows.some((r) => r.startsWith('うち開発イシューあり') && r.endsWith('1')), '問い合わせのリンクを数える');

  // タイトルは HTML として解釈しない（img 要素ができない）
  assert.strictEqual(doc.querySelectorAll('.ops-table img').length, 0);
  assert.ok(text.includes('<img src=x onerror=alert(1)>応答遅延'));

  // 週次ログのコメントは system を除いて 1 件
  const big = [...doc.querySelectorAll('.ops-big')].map((e) => e.textContent);
  assert.deepStrictEqual(big, ['1 件']);

  // 絞り込みを適用すると URL に反映される
  const form = doc.querySelector('form.ops-filters');
  form.querySelector('input[name="type"][value="種別:アラート"]').checked = true;
  form.dispatchEvent(new window.Event('submit', { cancelable: true }));
  await settle(window);
  assert.ok(decodeURIComponent(window.location.search).includes('type=種別:アラート'));
  const cards2 = [...doc.querySelectorAll('.ops-card-value')].map((e) => e.textContent);
  assert.strictEqual(cards2[0], '1', '種別:アラートだけに絞ると起票1');

  // CSV の出力でエラーにならない
  window.URL.createObjectURL = () => 'blob:x';
  window.URL.revokeObjectURL = () => {};
  const buttons = [...doc.querySelectorAll('button')].filter((b) => b.textContent.includes('CSV'));
  assert.strictEqual(buttons.length, 2);
  buttons.forEach((b) => b.click());
});
