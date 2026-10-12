/* CH08 压测平台前端：hash 路由四页；直连本域 /api（Prometheus 经后端反代）。 */
"use strict";
const $ = (id) => document.getElementById(id);
const PROM = "/api/prom";
const GRAFANA_BASE = "http://192.168.1.200:3000";
const GRAFANA_MAIN_DASH = "s9h71frwIk"; // im-connect 服务指标
const charts = {};

/* ---------- 基础 ---------- */
async function api(path, opts) {
  const r = await fetch(path, opts);
  const body = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(body.error || `HTTP ${r.status}`);
  return body;
}
async function promQ(query, time) {
  const u = `${PROM}/query?query=${encodeURIComponent(query)}` + (time ? `&time=${time}` : "");
  const d = await api(u);
  return d.data.result;
}
async function promRange(query, minutes, stepS) {
  const end = Math.floor(Date.now() / 1000);
  const u = `${PROM}/query_range?query=${encodeURIComponent(query)}` +
    `&start=${end - minutes * 60}&end=${end}&step=${stepS || 15}`;
  const d = await api(u);
  return d.data.result;
}
function fmtN(n, digits = 0) {
  return n == null || isNaN(n) ? "–" : Number(n).toLocaleString("zh-CN", { maximumFractionDigits: digits });
}
function rateOf(bizRows, statusPrefix) {
  const r = (bizRows || []).find(r => (r.metric.status || "").startsWith(statusPrefix));
  return r ? fmtN(parseFloat(r.value[1]), 2) : "0";
}
function lineChart(ch, series, name, color, series2, name2, color2) {
  if (!ch) return;
  const mk = (rows, nm, col) => ({
    name: nm, type: "line", showSymbol: false, smooth: true,
    itemStyle: { color: col }, lineStyle: { width: 1.5, color: col },
    data: rows.flatMap(r => r.values.map(v => [v[0] * 1000, parseFloat(v[1])])).sort((a, b) => a[0] - b[0]),
    areaStyle: { opacity: 0.08 },
  });
  const list = [mk(series, name, color)];
  if (series2) list.push(mk(series2, name2, color2));
  ch.setOption({
    backgroundColor: "transparent",
    tooltip: { trigger: "axis" },
    legend: series2 ? { top: 0, textStyle: { color: "#8b949e" } } : undefined,
    grid: { left: 50, right: 16, top: 30, bottom: 24 },
    xAxis: { type: "time" },
    yAxis: { type: "value" },
    series: list,
  }, true);
}

/* ---------- 阶段进度（ramp→warmup→steady→drain→cleanup） ---------- */
function phasesOf(p) {
  const warm = p.warmupSec ?? 0, steady = p.steadySec ?? 0, drain = p.drainSec ?? 0, clean = p.cleanupSec ?? 0;
  return [
    { k: "爬坡", sec: p.rampSecEst || 0 },
    { k: "暖机", sec: warm },
    { k: "稳态", sec: steady },
    { k: "收尾", sec: drain },
    { k: "清理", sec: clean },
  ].filter(x => x.sec > 0);
}
function phaseState(phases, startEpochSec, nowSec) {
  let elapsed = Math.max(0, nowSec - startEpochSec);
  for (const ph of phases) {
    if (elapsed < ph.sec) return { phase: ph, phaseElapsed: elapsed, total: phases.reduce((a, b) => a + b.sec, 0), done: false };
    elapsed -= ph.sec;
  }
  return { phase: null, total: phases.reduce((a, b) => a + b.sec, 0), done: true, elapsed };
}
function renderPhaseBar(phases, startEpochSec) {
  const now = Math.floor(Date.now() / 1000);
  const st = phaseState(phases, startEpochSec, now);
  const total = st.total || 1;
  const segs = phases.map(ph => {
    const w = (ph.sec / total * 100).toFixed(2);
    return `<div class="seg" style="width:${w}%" title="${ph.k} ${ph.sec}s"></div>`;
  }).join("");
  let cur = "已完成";
  let fill = 100;
  if (!st.done) {
    cur = st.phase.k;
    let before = 0;
    for (const ph of phases) {
      if (ph === st.phase) break;
      before += ph.sec;
    }
    fill = ((before + st.phaseElapsed) / total * 100).toFixed(1);
  }
  return { cur, fill, segs, elapsed: st.done ? st.elapsed : (now - startEpochSec) };
}

/* ---------- 路由 ---------- */
const pages = ["dashboard", "run", "history", "batches"];
let curTimer = null;
function route() {
  const page = (location.hash.replace("#", "") || "dashboard").split("?")[0];
  if (!pages.includes(page)) return routeTo("dashboard");
  for (const p of pages) $(`page-${p}`).classList.toggle("on", p === page);
  document.querySelectorAll("nav a").forEach(a => a.classList.toggle("on", a.dataset.page === page));
  if (curTimer) { clearInterval(curTimer); curTimer = null; }
  const tick = { dashboard: tickDashboard, run: tickRun, history: tickHistory, batches: tickBatches }[page];
  tick();
  curTimer = setInterval(tick, page === "run" ? 2000 : 10000);
}
function routeTo(p) { location.hash = "#" + p; }
window.addEventListener("hashchange", route);
window.addEventListener("resize", () => Object.values(charts).forEach(c => c && c.resize()));

/* ---------- 驾驶舱 ---------- */
let nettyChart = null, mqChart = null, cpuChart = null, memChart = null;
function mkChart(id) {
  if (charts[id]) return charts[id];
  const el = $(id); if (!el) return null;
  charts[id] = echarts.init(el, "dark", { renderer: "canvas" });
  return charts[id];
}
function lineChart(ch, series, name, color, series2, name2, color2) {
  if (!ch) return;
  const mk = (rows, nm, col) => ({
    name: nm, type: "line", showSymbol: false, smooth: true,
    itemStyle: { color: col }, lineStyle: { width: 1.5, color: col },
    data: rows.flatMap(r => r.values.map(v => [v[0] * 1000, parseFloat(v[1])])).sort((a, b) => a[0] - b[0]),
    areaStyle: { opacity: 0.08 },
  });
  const list = [mk(series, name, color)];
  if (series2) list.push(mk(series2, name2, color2));
  ch.setOption({
    backgroundColor: "transparent",
    tooltip: { trigger: "axis" },
    legend: series2 ? { top: 0, textStyle: { color: "#8b949e" } } : undefined,
    grid: { left: 50, right: 16, top: 30, bottom: 24 },
    xAxis: { type: "time" },
    yAxis: { type: "value" },
    series: list,
  }, true);
}
function rateOf(bizRows, statusPrefix) {
  const r = (bizRows || []).find(r => (r.metric.status || "").startsWith(statusPrefix));
  return r ? fmtN(parseFloat(r.value[1]), 2) : "0";
}

async function tickDashboard() {
  $("clock").textContent = new Date().toLocaleString("zh-CN", { hour12: false });
  try {
    const [up, online, stress, backlog, nginx] = await Promise.all([
      promQ(`up{job=~"nginx|node-101|node-130|node-131|node-132|node-200|rocketmq|im-gateway|im-connect|im-business|mysql|redis|mongodb|cadvisor-131|cadvisor-132|cadvisor-200"}`),
      promQ("sum(netty_connections_active)"),
      promQ(`up{job="stress-test-client"}`),
      promQ("sum(rocketmq_group_diff)"),
      promQ("nginx_connections_active{job=\"nginx\"}"),
    ]);
    $("healthStrip").innerHTML = up.map(r => {
      const ok = r.value[1] === "1";
      return `<span class="h ${ok ? "up" : "down"}" title="${r.metric.instance || ""}">${r.metric.job}</span>`;
    }).join("");
    const onl = online[0] ? parseFloat(online[0].value[1]) : 0;
    $("bigOnline").textContent = fmtN(onl);
    $("bigOnline").style.color = onl > 0 ? "var(--green)" : "var(--fg)";
    $("bigStress").textContent = (stress[0] && stress[0].value[1] === "1") ? "运行中" : "空闲";
    $("bigStress").style.color = (stress[0] && stress[0].value[1] === "1") ? "var(--green)" : "var(--dim)";
    $("bigBacklog").textContent = fmtN(backlog[0] ? parseFloat(backlog[0].value[1]) : 0);
    $("bigNginx").textContent = fmtN(nginx[0] ? parseFloat(nginx[0].value[1]) : 0);
  } catch (e) { console.warn(e); }

  // 当前轮次卡（跨页信息聚合：执行中的 run + 阶段进度）
  try {
    const runs = await api("/api/runs");
    const running = runs.find(r => r.state === "running" || r.state === "claimed");
    if (running) {
      $("currentRunCard").style.display = "";
      $("crRunId").textContent = running.runId;
      const prof = (await api("/api/profiles")).find(p => running.runId.includes(p.scenarioId))
        || null;
      if (prof && running.startUtc) {
        const startSec = Math.floor(new Date(running.startUtc).getTime() / 1000);
        const st = renderPhaseBar(phasesOf(prof), startSec);
        $("crPhase").innerHTML = `场景 <b>${prof.scenarioId}</b> · ${prof.connections} 连接 · 当前阶段 <b>${st.cur}</b>`;
        $("crPbar").outerHTML = `<div class="pbar"><div class="pbar-fill" style="width:${st.fill}%"></div>${st.segs.replace(/class="seg"/g, 'class="seg segline"')}</div>`;
        $("crElapsed").textContent = `已运行 ${fmtN(st.elapsed)}s / 计划 ${fmtN(st.total)}s`;
      } else {
        $("crPhase").textContent = "阶段信息解析中…";
      }
    } else {
      $("currentRunCard").style.display = "none";
    }
  } catch (e) { console.warn(e); }

  try {
    const [acc, req, biz, stor] = await Promise.all([
      promQ(`sum(rate(nginx_connections_accepted{job="nginx"}[1m]))`),
      promQ(`sum(rate(nginx_http_requests_total{job="nginx"}[1m]))`),
      promQ(`sum by(job,status)(rate(http_server_requests_seconds_count{job=~"im-gateway|im-business"}[5m]))`),
      promQ(`mysql_global_status_threads_connected`),
    ]);
    $("cardNginx").innerHTML = `<b>建连</b><span>${fmtN(acc[0]?.value[1], 2)}/s</span><b>请求</b><span>${fmtN(req[0]?.value[1], 2)}/s</span>`;
    let bizHtml = "";
    for (const r of biz) bizHtml += `<b>${r.metric.job} ${r.metric.status}</b><span>${fmtN(parseFloat(r.value[1]), 2)}/s</span>`;
    $("cardGateway").innerHTML = bizHtml || "…";
    $("cardBiz").innerHTML = `<b>MySQL 连接</b><span>${fmtN(stor[0]?.value[1])}</span><b>gateway 5xx</b><span>${fmtN(rateOf(biz, "5xx"))}/s</span>`;
  } catch (e) { console.warn(e); }

  try {
    const [onlineT, mqP, mqC, cpu, mem] = await Promise.all([
      promRange("netty_connections_active", 30, 30),
      promRange(`sum by(topic)(rate(rocketmq_producer_offset{topic!~".*REPLY.*"}[2m]))`, 30, 60),
      promRange(`sum by(topic)(rate(rocketmq_consumer_offset[2m]))`, 30, 60),
      promRange(`1 - avg by(instance)(rate(node_cpu_seconds_total{mode="idle"}[2m]))`, 30, 60),
      promRange(`node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes`, 30, 60),
    ]);
    lineChart(mkChart("chartOnline"), onlineT, "在线连接", "#58a6ff");
    lineChart(mkChart("chartMQ"), mqP, "生产", "#3fb950", mqC, "消费", "#d29922");
    lineChart(mkChart("chartCPU"), cpu, "CPU", "#f85149", mem, "可用内存", "#58a6ff");
    lineChart(mkChart("chartMem"), mem, "可用内存", "#58a6ff");
  } catch (e) { console.warn(e); }
}

/* ---------- 压测执行 ---------- */
let selectedProfile = null;
let profilesCache = [];
function genRunId(p) {
  const d = new Date();
  const ymd = d.getFullYear() + String(d.getMonth() + 1).padStart(2, "0") + String(d.getDate()).padStart(2, "0");
  const hms = String(d.getHours()).padStart(2, "0") + String(d.getMinutes()).padStart(2, "0") + String(d.getSeconds()).padStart(2, "0");
  const sc = (p && p.scenarioId) || "run";
  const cal = p && p.calibrationRun ? "cal" : "formal";
  return `${sc}-${cal}-${ymd}-${hms}`;
}
function renderPhaseBarAt(phases, startEpochSec) {
  const now = Math.floor(Date.now() / 1000);
  const st = phaseState(phases, startEpochSec, now);
  const total = st.total || 1;
  const segs = phases.map(ph => `<div class="seg" style="width:${(ph.sec / total * 100).toFixed(2)}%" title="${ph.k} ${ph.sec}s"></div>`).join("");
  let cur = "已完成", fill = 100;
  if (!st.done) {
    cur = st.phase.k;
    let before = 0;
    for (const ph of phases) { if (ph === st.phase) break; before += ph.sec; }
    fill = ((before + st.phaseElapsed) / total * 100).toFixed(1);
  }
  return { cur, fill, segs, elapsed: st.done ? st.elapsed : now - startEpochSec };
}
async function tickRun() {
  if (!profilesCache.length) {
    profilesCache = await api("/api/profiles");
    $("profileList").innerHTML = profilesCache.map(p => `
      <div class="profile" data-f="${p.file}">
        <div class="f">${p.file} <span class="ready ${p.accountFileReady ? "ok" : "miss"}" title="${p.accountsFile || ""}">●</span></div>
        <div class="meta">${p.scenarioId || "?"} · ${p.connections} 连接 · ${p.messageRatePerSec}/s · 上限 ${p.maxRunSec}s · ${p.calibrationRun ? "校准" : "正式"}</div>
        <div class="meta muted">阶段：爬坡~${p.rampSecEst}s + 暖机${p.warmupSec}s + 稳态${p.steadySec}s + 收尾${p.drainSec}s + 清理${p.cleanupSec}s</div>
      </div>`).join("");
    document.querySelectorAll(".profile").forEach(el =>
      el.addEventListener("click", () => {
        document.querySelectorAll(".profile").forEach(x => x.classList.remove("sel"));
        el.classList.add("sel");
        selectedProfile = el.dataset.f;
        $("runIdInput").value = genRunId(profilesCache.find(p => p.file === selectedProfile));
      }));
    if (profilesCache.length) {
      selectedProfile = profilesCache[0].file;
      const first = document.querySelector(".profile");
      if (first) first.classList.add("sel");
      $("runIdInput").value = genRunId(profilesCache[0]);
    }
  }
  const runs = await api("/api/runs");
  const running = runs.find(r => r.state === "running" || r.state === "claimed");
  if (running) {
    $("runMsg").textContent = `运行中：${running.runId}（PID ${running.pid}）`;
    $("btnStart").disabled = true; $("btnStop").disabled = false;
    const prof = profilesCache.find(p => running.runId.includes(p.scenarioId));
    if (prof && running.startUtc && phasesOf(prof).length) {
      const startSec = Math.floor(new Date(running.startUtc).getTime() / 1000);
      const st = renderPhaseBarAt(phasesOf(prof), startSec);
      $("phaseWrap").style.display = "";
      $("phName").textContent = `阶段：${st.cur}`;
      $("phTime").textContent = `已运行 ${fmtN(st.elapsed)}s / 计划 ${fmtN(st.total)}s`;
      $("phFill").style.width = st.fill + "%";
      $("phSeg").innerHTML = st.segs;
    }
    $("runLog").textContent = await (await fetch(`/api/runs/log?runId=${running.runId}`)).text();
  } else {
    $("runMsg").textContent = $("runMsg").textContent || "空闲";
    $("btnStart").disabled = false; $("btnStop").disabled = true;
    if (running === undefined && !runs.some(r => r.state === "running")) {
      $("phaseWrap").style.display = "none";
    }
  }
}
$("btnGenId").addEventListener("click", () => {
  const p = profilesCache.find(x => x.file === selectedProfile);
  $("runIdInput").value = genRunId(p);
});
$("btnPreflight").addEventListener("click", async () => {
  if (!selectedProfile) { $("runMsg").textContent = "请先选 profile"; return; }
  const btn = $("btnPreflight"); btn.disabled = true;
  $("pfOut").style.display = ""; $("pfOut").textContent = "预检中…";
  try {
    const r = await api("/api/runs/preflight", { method: "POST", body: JSON.stringify({ profile: selectedProfile }) });
    $("pfOut").textContent = r.output || "(无输出)";
    $("pfOut").style.borderColor = r.ok ? "var(--green)" : "var(--red)";
  } catch (e) { $("pfOut").textContent = "预检失败：" + e.message; }
  btn.disabled = false;
});
$("btnStart").addEventListener("click", async () => {
  const runId = $("runIdInput").value.trim();
  if (!selectedProfile || !runId) { $("runMsg").textContent = "请选 profile 并填 runId"; return; }
  try {
    await api("/api/runs/start", { method: "POST", body: JSON.stringify({ profile: selectedProfile, runId }) });
    $("runMsg").textContent = `已起跑：${runId}`;
    profilesCache = []; // 重新渲染
  } catch (e) { $("runMsg").textContent = "失败：" + e.message; }
});
$("btnStop").addEventListener("click", async () => {
  const runs = await api("/api/runs");
  const running = runs.find(r => r.state === "running" || r.state === "claimed");
  if (!running) return;
  if (!confirm(`确认停止 ${running.runId}？`)) return;
  try {
    const r = await api("/api/runs/stop", { method: "POST", body: JSON.stringify({ runId: running.runId }) });
    $("runMsg").textContent = "已发送停止：" + (r.output || "").slice(-120);
  } catch (e) { $("runMsg").textContent = "停止失败：" + e.message; }
});

/* ---------- 历史档案 ---------- */
let detailFor = null, winChart = null;
async function tickHistory() {
  const runs = await api("/api/runs");
  // 汇总条
  const total = runs.length;
  const pass = runs.filter(r => r.outcome === "PASS").length;
  const fail = runs.filter(r => r.outcome === "FAIL").length;
  const running = runs.filter(r => r.state === "running" || r.state === "claimed").length;
  $("histStats").innerHTML =
    `<span>总轮次 <b>${total}</b></span><span>PASS <b class="ok">${pass}</b></span>` +
    `<span>FAIL <b class="bad">${fail}</b></span><span>运行中 <b>${running}</b></span>` +
    `<span class="muted">其余 ${total - pass - fail - running}（ABORTED 等）</span>`;
  const tb = $("historyTbl").querySelector("tbody");
  tb.innerHTML = runs.map(r => {
    const badge = r.outcome === "PASS" ? "pass" : r.outcome === "FAIL" ? "fail"
      : (r.state === "running" ? "run" : "other");
    const stTxt = r.state === "running" ? "运行中" : r.outcome || r.state;
    const dP99 = r.deliveryP99Ms == null ? "–" : r.deliveryP99Ms;
    return `<tr data-run="${r.runId}" class="hrow">
      <td>${r.runId}</td>
      <td><span class="badge ${badge}">${stTxt}</span></td>
      <td>${r.outcome || "–"}</td>
      <td>${r.connections ? fmtN(r.connections) + " 连接" : "–"}</td>
      <td>${r.loginOk ? fmtN(r.loginOk) + " / " + fmtN(r.handshakeOk) : "–"}</td>
      <td>${r.steadyMin ? fmtN(r.steadyMin) : "–"}</td>
      <td>${r.abnDisc || 0}</td>
      <td>${r.confirmRate ? (r.confirmRate * 100).toFixed(2) + "%" : "–"}</td>
      <td>${r.missing || 0}</td>
      <td>${dP99}</td>
      <td>${r.exitCode == null ? "–" : r.exitCode}</td>
    </tr>`;
  }).join("") || `<tr><td colspan="11" class="muted">暂无档案</td></tr>`;
  tb.querySelectorAll(".hrow").forEach(tr =>
    tr.addEventListener("click", () => openDetail(tr.dataset.run)));
}
async function openDetail(runId) {
  const d = await api(`/api/runs/${runId}`);
  detailFor = runId;
  $("detailCard").style.display = "";
  $("detRunId").textContent = runId;
  if (d.grafanaFromMs && d.grafanaToMs) {
    $("detGrafana").href = `${GRAFANA_BASE}/d/${GRAFANA_MAIN_DASH}?from=${d.grafanaFromMs}&to=${d.grafanaToMs}&orgId=1`;
    $("detGrafana").style.display = "";
  } else { $("detGrafana").style.display = "none"; }
  const s = d.summary ? JSON.parse(d.summary) : null;
  const kv = [];
  if (s) {
    const c = s.connection || {}, r = s.reliability || {};
    const pt = s.phaseTimes || {};
    const f = (t) => pt[t] ? new Date(pt[t]).toLocaleString("zh-CN", { hour12: false }) : "–";
    kv.push(["场景", s.scenarioId || "–"], ["结果", `${s.outcome || "–"}（${s.stopReason || "–"}）`],
      ["目标/稳态最低在线", `${c.TargetOnline ?? "–"} / ${c.SteadyMinOnline ?? "–"}`],
      ["登录/握手 OK", `${c.LoginOK ?? "–"} / ${c.HandshakeOK ?? "–"}`],
      ["异常断开/清理关闭", `${c.AbnormalDisconnects ?? "–"} / ${(s.cleanupResult || {}).ConnectionsClosed ?? "–"}`],
      ["稳态确认率", r.SteadyConfirmRate ?? "–"], ["缺失/重复事件", `${r.MissingCount ?? "–"} / ${r.SteadyDuplicateEvents ?? "–"}`],
      ["送达 P50/P95/P99", `${r.DeliveryP50Ms ?? "–"}/${r.DeliveryP95Ms ?? "–"}/${r.DeliveryP99Ms ?? "–"} ms`],
      ["ACK P99", (r.AckP99Ms ?? "–") + " ms"], ["乱序", (r.ReorderEvents ?? "–")],
      ["爬坡开始", f("ramp_start")], ["稳态", `${f("steady_start")} → ${f("steady_end")}`],
      ["校准标记", String(s.calibrationRun)]);
  } else {
    kv.push(["summary", "未生成（运行中或已丢失）"]);
  }
  $("detKv").innerHTML = kv.map(([k, v]) => `<b>${k}</b><span>${v}</span>`).join("");
  $("detViol").textContent = (d.summary ? (JSON.parse(d.summary).violations || []).join("、") : "") || "无";
  // windows 曲线
  if (!winChart) winChart = echarts.init($("chartWin"), "dark");
  if (Array.isArray(d.windows) && d.windows.length) {
    const sched = d.windows.map(w => [w.startMs, w.scheduled]);
    const started = d.windows.map(w => [w.startMs, w.started]);
    winChart.setOption({
      backgroundColor: "transparent", tooltip: { trigger: "axis" },
      legend: { top: 0, textStyle: { color: "#8b949e" } },
      grid: { left: 50, right: 16, top: 30, bottom: 24 },
      xAxis: { type: "time" }, yAxis: { type: "value" },
      series: [
        { name: "计划", type: "bar", data: sched, itemStyle: { color: "#1f6feb" } },
        { name: "实际启动", type: "bar", data: started, itemStyle: { color: "#3fb950" } },
      ],
    }, true);
  } else {
    winChart.setOption({ backgroundColor: "transparent", title: { text: "无窗口数据（c1 无业务消息）", textStyle: { color: "#8b949e", fontSize: 12 } } }, true);
  }
  $("detailCard").scrollIntoView({ behavior: "smooth", block: "nearest" });
}

/* ---------- 批次账号 ---------- */
async function tickBatches() {
  const list = await api("/api/batches");
  const tb = $("batchTbl").querySelector("tbody");
  tb.innerHTML = list.map(b => `<tr>
      <td>${b.root}</td><td>${b.batchId || "–"}</td><td>${b.users ? fmtN(b.users) : "–"}</td>
      <td>${b.generatedAt || "–"}</td>
      <td>${b.summaryOk ? '<span class="badge pass">就绪</span>' : '<span class="badge fail">' + (b.dirError || "未知") + "</span>"}</td>
    </tr>`).join("");
  const st = await api("/api/dataprep/status");
  if (st.active) $("dpMsg").textContent = `造数运行中：${st.task}`;
}
$("btnDataprep").addEventListener("click", async () => {
  const body = {
    count: parseInt($("dpCount").value, 10),
    prefix: $("dpPrefix").value.trim(),
    phonePrefix: $("dpPhone").value.trim(),
    batchId: $("dpBatchId").value.trim(),
    batchDir: $("dpDir").value.trim(),
  };
  try {
    const r = await api("/api/dataprep/start", { method: "POST", body: JSON.stringify(body) });
    $("dpMsg").textContent = `已发起造数：${r.inputPath}（PID ${r.pid}）`;
    pollDpLog();
  } catch (e) { $("dpMsg").textContent = "失败：" + e.message; }
});
function pollDpLog() {
  fetch("/api/dataprep/log").then(r => r.text()).then(t => $("dpLog").textContent = t).catch(() => {});
}
setInterval(() => {
  if ($("page-batches").classList.contains("on") && !$("dpLog").textContent.startsWith("（无）")) pollDpLog();
}, 5000);

route();
