/*
 * 集計画面の集計ロジック（画面に依存しない純粋な関数）
 * ブラウザでは window.OpsDashboardAggregate、Node.js では require() で使う。
 *
 * イシューは GitLab の REST API（/groups/:id/issues）の形を受け取る。
 * 使う項目: labels, created_at, closed_at, state, references.full, project_id, iid, title, web_url
 *
 * 数え方（scripts/report.py と同じ）
 *   起票      : 期間中に作られた
 *   クローズ  : 期間中にクローズされた
 *   期末未完了: 期間の最後の月末の時点で開いていた（作成月 <= 月 かつ（未クローズ または クローズ月 > 月））
 *   種別・優先度・状態は「今のラベル」で分類する
 *   月は設定のタイムゾーン（既定 Asia/Tokyo）で区切る
 */
(function (root, factory) {
  if (typeof module === 'object' && module.exports) {
    module.exports = factory();
  } else {
    root.OpsDashboardAggregate = factory();
  }
})(typeof self !== 'undefined' ? self : this, function () {
  'use strict';

  var NONE_TYPE = '（種別なし）';
  var MULTI_TYPE = '（種別が複数）';
  var NONE_PRIORITY = '（優先度なし）';
  var NONE_STATUS = '（状態なし）';

  var formatterCache = {};

  // ISO 8601 の日時 → 'YYYY-MM'（タイムゾーンで区切る）
  function monthKey(iso, timeZone) {
    if (!iso) return null;
    var tz = timeZone || 'Asia/Tokyo';
    var fmt = formatterCache[tz];
    if (!fmt) {
      fmt = new Intl.DateTimeFormat('en-CA', { timeZone: tz, year: 'numeric', month: '2-digit' });
      formatterCache[tz] = fmt;
    }
    var parts = fmt.formatToParts(new Date(iso));
    var y = '';
    var m = '';
    for (var i = 0; i < parts.length; i += 1) {
      if (parts[i].type === 'year') y = parts[i].value;
      if (parts[i].type === 'month') m = parts[i].value;
    }
    return y + '-' + m;
  }

  // 'YYYY-MM' から 'YYYY-MM' までの月の一覧（両端を含む）
  function monthsBetween(from, to) {
    var out = [];
    var y = parseInt(from.slice(0, 4), 10);
    var m = parseInt(from.slice(5, 7), 10);
    var endY = parseInt(to.slice(0, 4), 10);
    var endM = parseInt(to.slice(5, 7), 10);
    while (y < endY || (y === endY && m <= endM)) {
      out.push(y + '-' + (m < 10 ? '0' : '') + m);
      m += 1;
      if (m > 12) {
        m = 1;
        y += 1;
      }
      if (out.length > 240) break;
    }
    return out;
  }

  // 'YYYY-MM' に n か月足す
  function addMonths(key, n) {
    var y = parseInt(key.slice(0, 4), 10);
    var m = parseInt(key.slice(5, 7), 10) - 1 + n;
    y += Math.floor(m / 12);
    m = ((m % 12) + 12) % 12;
    return y + '-' + (m + 1 < 10 ? '0' : '') + (m + 1);
  }

  function repoOf(issue) {
    var full = (issue.references && issue.references.full) || '';
    var hash = full.indexOf('#');
    if (hash < 0) return String(issue.project_id);
    var path = full.slice(0, hash);
    return path.slice(path.lastIndexOf('/') + 1);
  }

  // イシュー 1 件をラベルから分類する
  function classify(issue, cfg) {
    var labels = issue.labels || [];
    var types = labels.filter(function (l) { return l.indexOf(cfg.type_prefix) === 0; });
    var prios = labels.filter(function (l) { return l.indexOf(cfg.priority_prefix) === 0; });
    var statuses = labels.filter(function (l) { return cfg.status_labels.indexOf(l) >= 0; });
    var dev = labels.some(function (l) { return cfg.development_status_labels.indexOf(l) >= 0; });
    var tz = cfg.timezone;
    return {
      type: types.length === 1 ? types[0] : types.length === 0 ? NONE_TYPE : MULTI_TYPE,
      priority: prios.length >= 1 ? prios[0] : NONE_PRIORITY,
      status: statuses.length >= 1 ? statuses[0] : NONE_STATUS,
      isDevelopment: dev,
      isRecurrence: labels.indexOf(cfg.recurrence_label) >= 0,
      repo: repoOf(issue),
      createdMonth: monthKey(issue.created_at, tz),
      closedMonth: issue.closed_at ? monthKey(issue.closed_at, tz) : null
    };
  }

  function excluded(issue, cfg) {
    var prefixes = cfg.exclude_title_prefixes || [];
    for (var i = 0; i < prefixes.length; i += 1) {
      if ((issue.title || '').indexOf(prefixes[i]) === 0) return true;
    }
    return false;
  }

  // 絞り込み。f の各項目は配列（空なら全件）
  // f = { repos: [], types: [], priorities: [], statuses: [] }
  function prepare(issues, cfg, f) {
    var filter = f || {};
    var out = [];
    for (var i = 0; i < issues.length; i += 1) {
      var issue = issues[i];
      if (excluded(issue, cfg)) continue;
      var c = classify(issue, cfg);
      if (filter.repos && filter.repos.length && filter.repos.indexOf(c.repo) < 0) continue;
      if (filter.types && filter.types.length && filter.types.indexOf(c.type) < 0) continue;
      if (filter.priorities && filter.priorities.length && filter.priorities.indexOf(c.priority) < 0) continue;
      if (filter.statuses && filter.statuses.length && filter.statuses.indexOf(c.status) < 0) continue;
      out.push({ issue: issue, c: c });
    }
    return out;
  }

  function inPeriod(month, period) {
    return month !== null && month >= period.from && month <= period.to;
  }

  function openAtEndOf(c, month) {
    return c.createdMonth <= month && (c.closedMonth === null || c.closedMonth > month);
  }

  function orderTypes(found, cfg) {
    var ordered = (cfg.type_labels || []).filter(function (t) { return found.indexOf(t) >= 0; });
    return ordered.concat(found.filter(function (t) { return ordered.indexOf(t) < 0; }).sort());
  }

  // 種別ごとの件数
  // linkedInquiryIds: 開発イシューとリンクしている問い合わせの issue.id の一覧（任意）
  function summary(items, cfg, period, linkedInquiryIds) {
    var rows = {};
    var alert = { development: 0, recurrence: 0 };
    var inquiryLinked = 0;
    var linked = linkedInquiryIds || [];
    items.forEach(function (it) {
      var c = it.c;
      var row = rows[c.type] || (rows[c.type] = { created: 0, closed: 0, openAtEnd: 0 });
      var created = inPeriod(c.createdMonth, period);
      if (created) row.created += 1;
      if (inPeriod(c.closedMonth, period)) row.closed += 1;
      if (openAtEndOf(c, period.to)) row.openAtEnd += 1;
      if (created && c.type === cfg.alert_type) {
        if (c.isDevelopment) alert.development += 1;
        if (c.isRecurrence) alert.recurrence += 1;
      }
      if (created && c.type === cfg.inquiry_type && linked.indexOf(it.issue.id) >= 0) inquiryLinked += 1;
    });
    var types = orderTypes(Object.keys(rows), cfg);
    var total = { created: 0, closed: 0, openAtEnd: 0 };
    types.forEach(function (t) {
      total.created += rows[t].created;
      total.closed += rows[t].closed;
      total.openAtEnd += rows[t].openAtEnd;
    });
    return { types: types, rows: rows, alert: alert, inquiryLinked: inquiryLinked, total: total };
  }

  // 月別の推移: 起票（種別ごと）、クローズ、月末の未完了
  function monthly(items, cfg, months) {
    var typesFound = [];
    var created = {};
    var closed = {};
    var open = {};
    months.forEach(function (m) {
      created[m] = {};
      closed[m] = 0;
      open[m] = 0;
    });
    items.forEach(function (it) {
      var c = it.c;
      if (created[c.createdMonth]) {
        created[c.createdMonth][c.type] = (created[c.createdMonth][c.type] || 0) + 1;
        if (typesFound.indexOf(c.type) < 0) typesFound.push(c.type);
      }
      if (c.closedMonth && closed[c.closedMonth] !== undefined) closed[c.closedMonth] += 1;
      months.forEach(function (m) {
        if (openAtEndOf(c, m)) open[m] += 1;
      });
    });
    var types = orderTypes(typesFound, cfg);
    return {
      months: months,
      types: types,
      createdByType: types.map(function (t) {
        return { name: t, values: months.map(function (m) { return created[m][t] || 0; }) };
      }),
      closed: months.map(function (m) { return closed[m]; }),
      openAtEnd: months.map(function (m) { return open[m]; })
    };
  }

  // 期間中に起票したものの内訳（key: 'priority' | 'repo' | 'status'）
  function breakdown(items, period, key) {
    var counts = {};
    items.forEach(function (it) {
      if (!inPeriod(it.c.createdMonth, period)) return;
      var k = it.c[key];
      counts[k] = (counts[k] || 0) + 1;
    });
    return counts;
  }

  // 優先度 × 種別の表
  function priorityByType(items, cfg, period) {
    var table = {};
    items.forEach(function (it) {
      if (!inPeriod(it.c.createdMonth, period)) return;
      var row = table[it.c.type] || (table[it.c.type] = {});
      row[it.c.priority] = (row[it.c.priority] || 0) + 1;
    });
    return table;
  }

  // 期間中に起票したイシューの一覧（新しい順）
  function listInPeriod(items, period) {
    return items
      .filter(function (it) { return inPeriod(it.c.createdMonth, period); })
      .sort(function (a, b) { return (b.issue.created_at || '').localeCompare(a.issue.created_at || ''); });
  }

  // 週次アラートログのコメント数（system でないもの）を期間で数える
  function countLogNotes(notes, period, timeZone) {
    var n = 0;
    (notes || []).forEach(function (note) {
      if (note.system) return;
      if (inPeriod(monthKey(note.created_at, timeZone), period)) n += 1;
    });
    return n;
  }

  // CSV の 1 セル。文字列が = + - @ などで始まると Excel が数式として実行するため、先頭に ' を付けて文字列として扱わせる
  // （イシューのタイトルは誰でも書けるため。数値はそのまま）
  function csvCell(v) {
    var s = v === null || v === undefined ? '' : String(v);
    if (typeof v === 'string' && /^[=+\-@\t\r]/.test(s)) s = "'" + s;
    if (/[",\r\n]/.test(s)) s = '"' + s.replace(/"/g, '""') + '"';
    return s;
  }

  // CSV（Excel で文字化けしないよう BOM 付き）
  function toCsv(rows) {
    var body = rows.map(function (r) { return r.map(csvCell).join(','); }).join('\r\n');
    return '\ufeff' + body + '\r\n';
  }

  return {
    NONE_TYPE: NONE_TYPE,
    MULTI_TYPE: MULTI_TYPE,
    NONE_PRIORITY: NONE_PRIORITY,
    NONE_STATUS: NONE_STATUS,
    monthKey: monthKey,
    monthsBetween: monthsBetween,
    addMonths: addMonths,
    classify: classify,
    prepare: prepare,
    summary: summary,
    monthly: monthly,
    breakdown: breakdown,
    priorityByType: priorityByType,
    listInPeriod: listInPeriod,
    countLogNotes: countLogNotes,
    toCsv: toCsv
  };
});
