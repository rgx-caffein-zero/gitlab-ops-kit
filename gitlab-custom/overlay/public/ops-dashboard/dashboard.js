/*
 * 集計画面（GitLab の画面の枠の中に表示する）
 * データは見ている人の権限で GitLab の REST API から取得する（ブラウザのログインセッションを使う）。
 * 集計ロジックは aggregate.js（OpsDashboardAggregate）。
 *
 * 画面の文字列やイシューのタイトルは、すべて textContent で入れる（HTML として解釈させない）。
 */
(function () {
  'use strict';

  var A = window.OpsDashboardAggregate;
  var rootEl = document.getElementById('ops-dashboard');
  if (!rootEl || !A) return;

  var cfg = JSON.parse(rootEl.getAttribute('data-config') || '{}');
  cfg.timezone = cfg.timezone || 'Asia/Tokyo';
  cfg.type_labels = cfg.type_labels || [];
  cfg.priority_labels = cfg.priority_labels || [];
  cfg.status_labels = cfg.status_labels || [];
  cfg.development_status_labels = cfg.development_status_labels || [];

  var PALETTE = ['#1f75cb', '#dd2b0e', '#108548', '#ab6100', '#6f42c1', '#0b7285', '#c2255c', '#5c940d', '#495057', '#e67700'];
  var MAX_PAGES = 100; // 100件 × 100ページ = 1万件まで
  var STORAGE_KEY = 'ops-dashboard:' + cfg.group_path;

  var state = {
    issues: [],
    logIssues: [],
    logNotes: [],
    linkedInquiryIds: [],
    linkCache: {},
    filter: null,
    truncated: false
  };

  // ---------------------------------------------------------------- DOM ヘルパー

  function h(tag, attrs, children) {
    var el = document.createElement(tag);
    Object.keys(attrs || {}).forEach(function (k) {
      var v = attrs[k];
      if (v === null || v === undefined || v === false) return;
      if (k === 'text') el.textContent = v;
      else if (k === 'className') el.className = v;
      else if (k.indexOf('on') === 0) el.addEventListener(k.slice(2), v);
      else el.setAttribute(k, v === true ? '' : String(v));
    });
    (children || []).forEach(function (c) {
      if (c === null || c === undefined) return;
      el.appendChild(typeof c === 'string' ? document.createTextNode(c) : c);
    });
    return el;
  }

  function svg(tag, attrs, children) {
    var el = document.createElementNS('http://www.w3.org/2000/svg', tag);
    Object.keys(attrs || {}).forEach(function (k) {
      if (k === 'text') el.textContent = attrs[k];
      else el.setAttribute(k, String(attrs[k]));
    });
    (children || []).forEach(function (c) { if (c) el.appendChild(c); });
    return el;
  }

  function clear(el) {
    while (el.firstChild) el.removeChild(el.firstChild);
  }

  function fmtDate(iso) {
    if (!iso) return '';
    return new Intl.DateTimeFormat('ja-JP', { timeZone: cfg.timezone, year: 'numeric', month: '2-digit', day: '2-digit' })
      .format(new Date(iso));
  }

  function monthLabel(key) {
    return parseInt(key.slice(0, 4), 10) + '年' + parseInt(key.slice(5, 7), 10) + '月';
  }

  // ---------------------------------------------------------------- API

  function apiUrl(path, params) {
    var url = cfg.api_base + path;
    var q = new URLSearchParams(params || {}).toString();
    return q ? url + '?' + q : url;
  }

  function getJson(path, params) {
    return fetch(apiUrl(path, params), { credentials: 'same-origin', headers: { Accept: 'application/json' } })
      .then(function (res) {
        if (!res.ok) throw new Error('GitLab API ' + res.status + ': ' + path);
        return res.json().then(function (data) { return { data: data, next: res.headers.get('x-next-page') }; });
      });
  }

  function getAll(path, params, onPage) {
    var items = [];
    var page = 1;
    function step() {
      var p = Object.assign({}, params, { per_page: 100, page: page });
      return getJson(path, p).then(function (r) {
        items = items.concat(r.data || []);
        if (onPage) onPage(items.length);
        if (r.next && page < MAX_PAGES) {
          page = parseInt(r.next, 10);
          return step();
        }
        if (r.next) state.truncated = true;
        return items;
      });
    }
    return step();
  }

  // 同時に n 件ずつ処理する
  function mapLimit(list, n, fn) {
    var i = 0;
    var results = new Array(list.length);
    function worker() {
      if (i >= list.length) return Promise.resolve();
      var idx = i;
      i += 1;
      return Promise.resolve(fn(list[idx])).then(function (r) {
        results[idx] = r;
        return worker();
      });
    }
    var workers = [];
    for (var k = 0; k < Math.min(n, list.length); k += 1) workers.push(worker());
    return Promise.all(workers).then(function () { return results; });
  }

  // ---------------------------------------------------------------- 絞り込みの状態

  function currentMonth() {
    return A.monthKey(new Date().toISOString(), cfg.timezone);
  }

  function defaultFilter() {
    var to = currentMonth();
    return {
      from: A.addMonths(to, -11),
      to: to,
      repos: cfg.initial_project ? [cfg.initial_project.split('/').pop()] : [],
      types: [],
      priorities: [],
      statuses: []
    };
  }

  // URL → 前回の状態（ブラウザに保存）→ 既定、の順に使う
  function loadFilter() {
    var params = new URLSearchParams(window.location.search);
    if (params.has('from') || params.has('to')) {
      return {
        from: params.get('from') || defaultFilter().from,
        to: params.get('to') || defaultFilter().to,
        repos: params.getAll('repo'),
        types: params.getAll('type'),
        priorities: params.getAll('priority'),
        statuses: params.getAll('status')
      };
    }
    if (!cfg.initial_project) {
      try {
        var saved = JSON.parse(window.localStorage.getItem(STORAGE_KEY) || 'null');
        if (saved && saved.from && saved.to) return saved;
      } catch (e) { /* 保存領域が使えない環境では無視する */ }
    }
    return defaultFilter();
  }

  function saveFilter(f) {
    try {
      window.localStorage.setItem(STORAGE_KEY, JSON.stringify(f));
    } catch (e) { /* 無視 */ }
    var params = new URLSearchParams();
    params.set('from', f.from);
    params.set('to', f.to);
    f.repos.forEach(function (v) { params.append('repo', v); });
    f.types.forEach(function (v) { params.append('type', v); });
    f.priorities.forEach(function (v) { params.append('priority', v); });
    f.statuses.forEach(function (v) { params.append('status', v); });
    window.history.replaceState(null, '', window.location.pathname + '?' + params.toString());
  }

  // ---------------------------------------------------------------- 読み込み

  function setStatus(text) {
    var el = rootEl.querySelector('.ops-status');
    if (el) el.textContent = text;
  }

  function statusLine(text) {
    return h('p', { className: 'ops-status ops-muted', text: text });
  }

  // 画面を消して、見出し（画面名とグループ名）だけにする
  function resetWithHeader() {
    clear(rootEl);
    rootEl.appendChild(h('div', { className: 'ops-header' }, [
      h('h1', { className: 'ops-title', text: (cfg.menu_title || '集計') }),
      h('span', { className: 'ops-muted', text: cfg.group_name })
    ]));
  }

  function load() {
    resetWithHeader();
    rootEl.appendChild(statusLine('イシューを読み込んでいます…'));

    getAll('/groups/' + cfg.group_id + '/issues', { scope: 'all', state: 'all', order_by: 'created_at', sort: 'desc' },
      function (n) { setStatus('イシューを読み込んでいます…（' + n + '件）'); })
      .then(function (issues) {
        state.issues = issues;
        var prefix = cfg.weekly_alert_log_prefix;
        state.logIssues = prefix ? issues.filter(function (i) { return (i.title || '').indexOf(prefix) === 0; }) : [];
        setStatus('週次アラートログを読み込んでいます…');
        return mapLimit(state.logIssues, 4, function (i) {
          return getAll('/projects/' + i.project_id + '/issues/' + i.iid + '/notes', {}).catch(function () { return []; });
        });
      })
      .then(function (notesList) {
        state.logNotes = [].concat.apply([], notesList || []);
        state.filter = loadFilter();
        render();
      })
      .catch(function (e) {
        setStatus('読み込みに失敗しました: ' + e.message);
      });
  }

  // 期間中の問い合わせのうち、開発・作業ボードのイシューとリンクしているもの
  function loadInquiryLinks(items, period) {
    var targets = items.filter(function (it) {
      return it.c.type === cfg.inquiry_type && it.c.createdMonth >= period.from && it.c.createdMonth <= period.to &&
        state.linkCache[it.issue.id] === undefined;
    });
    return mapLimit(targets, 4, function (it) {
      return getAll('/projects/' + it.issue.project_id + '/issues/' + it.issue.iid + '/links', {})
        .then(function (links) {
          state.linkCache[it.issue.id] = links.some(function (l) {
            return (l.labels || []).some(function (lb) { return cfg.development_status_labels.indexOf(lb) >= 0; });
          });
        })
        .catch(function () { state.linkCache[it.issue.id] = false; });
    }).then(function () {
      state.linkedInquiryIds = Object.keys(state.linkCache)
        .filter(function (id) { return state.linkCache[id]; })
        .map(function (id) { return parseInt(id, 10); });
    });
  }

  // ---------------------------------------------------------------- 描画

  // 期間（from と to が逆に指定されても入れ替えて使う）
  function periodOf(f) {
    return { from: f.from <= f.to ? f.from : f.to, to: f.from <= f.to ? f.to : f.from };
  }

  function render() {
    var f = state.filter;
    var period = periodOf(f);
    var items = A.prepare(state.issues, cfg, f);
    var allItems = A.prepare(state.issues, cfg, {});

    resetWithHeader();
    rootEl.appendChild(renderFilters(allItems));

    if (state.truncated) {
      rootEl.appendChild(h('p', { className: 'ops-warning', text: 'イシューが多いため、新しいものから1万件までで集計しています。' }));
    }

    var body = h('div', { className: 'ops-body' }, [statusLine('問い合わせのリンクを確認しています…')]);
    rootEl.appendChild(body);

    loadInquiryLinks(items, period).then(function () {
      clear(body);
      var sum = A.summary(items, cfg, period, state.linkedInquiryIds);
      var months = A.monthsBetween(period.from, period.to);
      var mon = A.monthly(items, cfg, months);

      body.appendChild(renderCards(sum, period));
      body.appendChild(section('月別の起票件数（種別ごと）', [stackedBarChart(mon)]));
      body.appendChild(section('月別のクローズ件数と月末の未完了件数', [lineChart(mon)]));
      body.appendChild(section('種別ごとの件数', [summaryTable(sum)]));
      body.appendChild(section('優先度の内訳（期間中に起票）', [priorityTable(items, period, sum)]));
      body.appendChild(section('リポジトリ別（期間中に起票）', [countTable('リポジトリ', A.breakdown(items, period, 'repo'))]));
      body.appendChild(section('個別起票しなかったアラート（週次アラートログのコメント数）', [
        h('p', { className: 'ops-big', text: A.countLogNotes(state.logNotes, period, cfg.timezone) + ' 件' })
      ]));
      body.appendChild(section('イシュー一覧（期間中に起票）', [issueTable(A.listInPeriod(items, period))]));
      body.appendChild(h('p', { className: 'ops-muted ops-note', text:
        '起票・クローズの件数は日付で数えるため、後から変わりません。種別・優先度・状態の分類は今のラベルで数えるため、ラベルを付け替えると変わります。' +
        '見る権限のないリポジトリや機密のイシューは、集計に含まれません。' }));
    }).catch(function (e) {
      clear(body);
      body.appendChild(h('p', { className: 'ops-warning', text: '表示に失敗しました: ' + e.message }));
    });
  }

  function section(title, children) {
    return h('section', { className: 'ops-section' }, [h('h2', { text: title })].concat(children));
  }

  // ---- 絞り込み

  function checkboxGroup(name, label, options, selected) {
    var summaryText = selected.length ? label + '（' + selected.length + '）' : label + '（すべて）';
    var list = h('div', { className: 'ops-checks' }, options.map(function (opt) {
      return h('label', {}, [
        h('input', { type: 'checkbox', name: name, value: opt, checked: selected.indexOf(opt) >= 0 }),
        ' ' + opt
      ]);
    }));
    return h('details', { className: 'ops-dropdown' }, [h('summary', { text: summaryText }), list]);
  }

  function checked(form, name) {
    return Array.prototype.slice.call(form.querySelectorAll('input[name="' + name + '"]:checked'))
      .map(function (i) { return i.value; });
  }

  function renderFilters(allItems) {
    var f = state.filter;
    var repos = [];
    var types = cfg.type_labels.slice();
    allItems.forEach(function (it) {
      if (repos.indexOf(it.c.repo) < 0) repos.push(it.c.repo);
      if (types.indexOf(it.c.type) < 0) types.push(it.c.type);
    });
    repos.sort();
    var priorities = cfg.priority_labels.concat([A.NONE_PRIORITY]);
    var statuses = cfg.status_labels.concat([A.NONE_STATUS]);

    var form = h('form', { className: 'ops-filters' }, [
      h('label', { className: 'ops-field' }, ['期間 ', h('input', { type: 'month', name: 'from', value: f.from, required: true })]),
      h('span', { text: '〜' }),
      h('label', { className: 'ops-field' }, [h('input', { type: 'month', name: 'to', value: f.to, required: true })]),
      checkboxGroup('repo', 'リポジトリ', repos, f.repos),
      checkboxGroup('type', '種別', types, f.types),
      checkboxGroup('priority', '優先度', priorities, f.priorities),
      checkboxGroup('status', '状態', statuses, f.statuses),
      h('button', { type: 'submit', className: 'btn btn-confirm btn-md gl-button', text: '適用' }),
      h('button', { type: 'button', className: 'btn btn-default btn-md gl-button', text: 'リセット', onclick: function () {
        state.filter = defaultFilter();
        saveFilter(state.filter);
        render();
      } }),
      h('span', { className: 'ops-spacer' }),
      h('button', { type: 'button', className: 'btn btn-default btn-md gl-button', text: '集計をCSVで出力', onclick: exportSummary }),
      h('button', { type: 'button', className: 'btn btn-default btn-md gl-button', text: '一覧をCSVで出力', onclick: exportList })
    ]);
    form.addEventListener('submit', function (e) {
      e.preventDefault();
      state.filter = {
        from: form.elements.from.value,
        to: form.elements.to.value,
        repos: checked(form, 'repo'),
        types: checked(form, 'type'),
        priorities: checked(form, 'priority'),
        statuses: checked(form, 'status')
      };
      saveFilter(state.filter);
      render();
    });
    return form;
  }

  // ---- 数字

  function renderCards(sum, period) {
    function card(label, value) {
      return h('div', { className: 'ops-card' }, [h('div', { className: 'ops-card-label', text: label }), h('div', { className: 'ops-card-value', text: String(value) })]);
    }
    return h('div', { className: 'ops-cards' }, [
      card(monthLabel(period.from) + '〜' + monthLabel(period.to) + ' の起票', sum.total.created),
      card('クローズ', sum.total.closed),
      card(monthLabel(period.to) + '末の未完了', sum.total.openAtEnd),
      card('うち開発で恒久対策したアラート', sum.alert.development)
    ]);
  }

  function table(headers, rows, numericFrom) {
    var start = numericFrom === undefined ? 1 : numericFrom;
    return h('table', { className: 'ops-table' }, [
      h('thead', {}, [h('tr', {}, headers.map(function (x, i) { return h('th', { className: i >= start ? 'num' : null, text: x }); }))]),
      h('tbody', {}, rows.map(function (r) {
        return h('tr', { className: r.className || null }, r.cells.map(function (x, i) {
          return h('td', { className: i >= start ? 'num' : null }, [x instanceof Node ? x : String(x)]);
        }));
      }))
    ]);
  }

  function summaryRows(sum) {
    var rows = [];
    sum.types.forEach(function (t) {
      var r = sum.rows[t];
      rows.push({ cells: [t, r.created, r.closed, r.openAtEnd] });
      if (t === cfg.alert_type) {
        rows.push({ className: 'sub', cells: ['うち開発で恒久対策', sum.alert.development, '', ''] });
        rows.push({ className: 'sub', cells: ['うち再発', sum.alert.recurrence, '', ''] });
      }
      if (t === cfg.inquiry_type) {
        rows.push({ className: 'sub', cells: ['うち開発イシューあり', sum.inquiryLinked, '', ''] });
      }
    });
    rows.push({ className: 'total', cells: ['合計', sum.total.created, sum.total.closed, sum.total.openAtEnd] });
    return rows;
  }

  function summaryTable(sum) {
    return table(['種別', '起票', 'クローズ', '期末未完了'], summaryRows(sum));
  }

  function priorityRows(items, period, sum) {
    var pt = A.priorityByType(items, cfg, period);
    var prios = cfg.priority_labels.concat([A.NONE_PRIORITY]);
    return {
      headers: ['種別'].concat(prios),
      rows: sum.types.filter(function (t) { return pt[t]; }).map(function (t) {
        return { cells: [t].concat(prios.map(function (p) { return pt[t][p] || 0; })) };
      })
    };
  }

  function priorityTable(items, period, sum) {
    var pr = priorityRows(items, period, sum);
    return table(pr.headers, pr.rows);
  }

  function countTable(label, counts) {
    var keys = Object.keys(counts).sort(function (a, b) { return counts[b] - counts[a]; });
    if (!keys.length) return h('p', { className: 'ops-muted', text: '該当なし' });
    return table([label, '件数'], keys.map(function (k) { return { cells: [k, counts[k]] }; }));
  }

  var LIST_LIMIT = 200;

  function issueTable(list) {
    if (!list.length) return h('p', { className: 'ops-muted', text: '該当なし' });
    var rows = list.slice(0, LIST_LIMIT).map(function (it) {
      var i = it.issue;
      var link = h('a', { href: i.web_url, target: '_blank', rel: 'noopener', text: i.title });
      return { cells: [it.c.repo + '#' + i.iid, link, it.c.type, it.c.priority, it.c.status, fmtDate(i.created_at), fmtDate(i.closed_at)] };
    });
    var t = table(['番号', 'タイトル', '種別', '優先度', '状態', '起票日', 'クローズ日'], rows, 99);
    if (list.length > LIST_LIMIT) {
      return h('div', {}, [t, h('p', { className: 'ops-muted', text: '先頭の' + LIST_LIMIT + '件を表示しています（全' + list.length + '件は「一覧をCSVで出力」で確認できます）。' })]);
    }
    return t;
  }

  // ---- グラフ（SVG）

  var W = 860;
  var H = 260;
  var PAD = { left: 44, right: 16, top: 16, bottom: 40 };

  function niceMax(v) {
    if (v <= 5) return 5;
    var p = Math.pow(10, Math.floor(Math.log10(v)));
    var steps = [1, 2, 2.5, 5, 10];
    for (var i = 0; i < steps.length; i += 1) {
      if (steps[i] * p >= v) return steps[i] * p;
    }
    return 10 * p;
  }

  function axes(g, months, max) {
    var plotH = H - PAD.top - PAD.bottom;
    for (var k = 0; k <= 4; k += 1) {
      var y = PAD.top + plotH - (plotH * k) / 4;
      g.appendChild(svg('line', { x1: PAD.left, x2: W - PAD.right, y1: y, y2: y, class: 'ops-grid' }));
      g.appendChild(svg('text', { x: PAD.left - 6, y: y + 4, 'text-anchor': 'end', class: 'ops-axis', text: String(Math.round((max * k) / 4)) }));
    }
    var bw = (W - PAD.left - PAD.right) / months.length;
    var every = Math.ceil(months.length / 12);
    months.forEach(function (m, i) {
      if (i % every !== 0) return;
      var label = m.slice(5, 7) === '01' || i === 0 ? m.slice(0, 4) + '/' + parseInt(m.slice(5, 7), 10) : String(parseInt(m.slice(5, 7), 10)) + '月';
      g.appendChild(svg('text', { x: PAD.left + bw * i + bw / 2, y: H - PAD.bottom + 18, 'text-anchor': 'middle', class: 'ops-axis', text: label }));
    });
    return bw;
  }

  function legend(entries) {
    return h('div', { className: 'ops-legend' }, entries.map(function (e) {
      return h('span', {}, [h('i', { style: 'background:' + e.color }), e.name]);
    }));
  }

  function stackedBarChart(mon) {
    var totals = mon.months.map(function (_, i) {
      return mon.createdByType.reduce(function (s, sr) { return s + sr.values[i]; }, 0);
    });
    var max = niceMax(Math.max.apply(null, [0].concat(totals)));
    var root = svg('svg', { viewBox: '0 0 ' + W + ' ' + H, class: 'ops-chart', role: 'img' });
    var bw = axes(root, mon.months, max);
    var plotH = H - PAD.top - PAD.bottom;
    mon.months.forEach(function (m, i) {
      var y = PAD.top + plotH;
      mon.createdByType.forEach(function (sr, si) {
        var v = sr.values[i];
        if (!v) return;
        var hgt = (plotH * v) / max;
        y -= hgt;
        root.appendChild(svg('rect', {
          x: PAD.left + bw * i + bw * 0.15, y: y, width: bw * 0.7, height: hgt, fill: PALETTE[si % PALETTE.length]
        }, [svg('title', { text: monthLabel(m) + ' ' + sr.name + ': ' + v + '件' })]));
      });
      if (totals[i]) {
        root.appendChild(svg('text', { x: PAD.left + bw * i + bw / 2, y: y - 4, 'text-anchor': 'middle', class: 'ops-axis', text: String(totals[i]) }));
      }
    });
    return h('div', {}, [root, legend(mon.createdByType.map(function (sr, si) { return { name: sr.name, color: PALETTE[si % PALETTE.length] }; }))]);
  }

  function lineChart(mon) {
    var series = [
      { name: 'クローズ件数', color: '#108548', values: mon.closed },
      { name: '月末の未完了件数', color: '#dd2b0e', values: mon.openAtEnd }
    ];
    var max = niceMax(Math.max.apply(null, [0].concat(mon.closed, mon.openAtEnd)));
    var root = svg('svg', { viewBox: '0 0 ' + W + ' ' + H, class: 'ops-chart', role: 'img' });
    var bw = axes(root, mon.months, max);
    var plotH = H - PAD.top - PAD.bottom;
    series.forEach(function (sr) {
      var pts = sr.values.map(function (v, i) {
        return [PAD.left + bw * i + bw / 2, PAD.top + plotH - (plotH * v) / max];
      });
      root.appendChild(svg('polyline', { points: pts.map(function (p) { return p.join(','); }).join(' '), fill: 'none', stroke: sr.color, 'stroke-width': 2 }));
      pts.forEach(function (p, i) {
        root.appendChild(svg('circle', { cx: p[0], cy: p[1], r: 3.5, fill: sr.color },
          [svg('title', { text: monthLabel(mon.months[i]) + ' ' + sr.name + ': ' + sr.values[i] + '件' })]));
      });
    });
    return h('div', {}, [root, legend(series)]);
  }

  // ---- CSV

  function download(name, text) {
    var blob = new Blob([text], { type: 'text/csv;charset=utf-8' });
    var a = h('a', { href: URL.createObjectURL(blob), download: name });
    document.body.appendChild(a);
    a.click();
    setTimeout(function () {
      URL.revokeObjectURL(a.href);
      a.remove();
    }, 1000);
  }

  function csvFileName(kind, period) {
    return kind + '_' + cfg.group_path.replace(/\//g, '_') + '_' + period.from + '_' + period.to + '.csv';
  }

  function exportSummary() {
    var f = state.filter;
    var period = periodOf(f);
    var items = A.prepare(state.issues, cfg, f);
    var sum = A.summary(items, cfg, period, state.linkedInquiryIds);
    var mon = A.monthly(items, cfg, A.monthsBetween(period.from, period.to));
    var rows = [[cfg.group_name + ' 集計 ' + monthLabel(period.from) + '〜' + monthLabel(period.to)], []];
    rows.push(['種別ごとの件数']);
    rows.push(['種別', '起票', 'クローズ', '期末未完了']);
    summaryRows(sum).forEach(function (r) { rows.push(r.cells); });
    rows.push([], ['月別']);
    rows.push(['月'].concat(mon.types.map(function (t) { return '起票:' + t; }), ['クローズ', '月末の未完了']));
    mon.months.forEach(function (m, i) {
      rows.push([m].concat(mon.createdByType.map(function (sr) { return sr.values[i]; }), [mon.closed[i], mon.openAtEnd[i]]));
    });
    var pr = priorityRows(items, period, sum);
    rows.push([], ['優先度の内訳（期間中に起票）'], pr.headers);
    pr.rows.forEach(function (r) { rows.push(r.cells); });
    var repo = A.breakdown(items, period, 'repo');
    rows.push([], ['リポジトリ別（期間中に起票）'], ['リポジトリ', '件数']);
    Object.keys(repo).sort().forEach(function (k) { rows.push([k, repo[k]]); });
    rows.push([], ['個別起票しなかったアラート', A.countLogNotes(state.logNotes, period, cfg.timezone)]);
    download(csvFileName('集計', period), A.toCsv(rows));
  }

  function exportList() {
    var f = state.filter;
    var period = periodOf(f);
    var list = A.listInPeriod(A.prepare(state.issues, cfg, f), period);
    var rows = [['リポジトリ', '番号', 'タイトル', '種別', '優先度', '状態', '起票日', 'クローズ日', '開閉', 'ラベル', 'URL']];
    list.forEach(function (it) {
      var i = it.issue;
      rows.push([it.c.repo, i.iid, i.title, it.c.type, it.c.priority, it.c.status, fmtDate(i.created_at), fmtDate(i.closed_at),
        i.state === 'closed' ? 'クローズ' : 'オープン', (i.labels || []).join(' / '), i.web_url]);
    });
    download(csvFileName('イシュー一覧', period), A.toCsv(rows));
  }

  load();
})();
