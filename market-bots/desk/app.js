const SERIES_COLORS = {
  BORR: "#e09a5a",
  URI: "#1fa88f",
  IP: "#7eb6ff",
};

const state = {
  monitor: null,
  scout: null,
  hoverIndex: null,
};

const tooltip = document.getElementById("tooltip");
const statusEl = document.getElementById("status");

function fmtStamp(iso) {
  if (!iso) return "";
  try {
    return new Intl.DateTimeFormat("en-US", {
      timeZone: "America/Los_Angeles",
      month: "short",
      day: "numeric",
      hour: "numeric",
      minute: "2-digit",
      timeZoneName: "short",
    }).format(new Date(iso));
  } catch {
    return iso;
  }
}

function showTooltip(x, y, html) {
  tooltip.hidden = false;
  tooltip.innerHTML = html;
  const pad = 14;
  const rect = tooltip.getBoundingClientRect();
  let left = x + pad;
  let top = y + pad;
  if (left + rect.width > window.innerWidth - 8) left = x - rect.width - pad;
  if (top + rect.height > window.innerHeight - 8) top = y - rect.height - pad;
  tooltip.style.left = `${Math.max(8, left)}px`;
  tooltip.style.top = `${Math.max(8, top)}px`;
}

function hideTooltip() {
  tooltip.hidden = true;
}

async function loadJson(path) {
  const res = await fetch(`${path}?t=${Date.now()}`);
  if (!res.ok) throw new Error(`${path} ${res.status}`);
  return res.json();
}

function renderQuotes(quotes) {
  const root = document.getElementById("monitor-quotes");
  root.innerHTML = (quotes || [])
    .map((q) => {
      const cls = q.changePct >= 0 ? "up" : "down";
      const sign = q.changePct >= 0 ? "+" : "";
      return `<article class="quote">
        <div class="sym">${q.symbol}${q.own ? '<span class="own">owned</span>' : ""}</div>
        <div class="meta">${q.name}</div>
        <div class="px ${cls}">${Number(q.last).toFixed(2)} · ${sign}${Number(q.changePct).toFixed(1)}%</div>
        <div class="meta">${q.volumeNote || ""}</div>
      </article>`;
    })
    .join("");
}

function chartLayout(canvas, pad = { t: 18, r: 16, b: 28, l: 44 }) {
  const dpr = window.devicePixelRatio || 1;
  const cssW = canvas.clientWidth || canvas.width;
  const cssH = Math.max(180, Math.round(cssW * (canvas.height / canvas.width)));
  canvas.width = Math.round(cssW * dpr);
  canvas.height = Math.round(cssH * dpr);
  const ctx = canvas.getContext("2d");
  ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
  return {
    ctx,
    w: cssW,
    h: cssH,
    pad,
    plotW: cssW - pad.l - pad.r,
    plotH: cssH - pad.t - pad.b,
  };
}

function drawPriceChart(hoverIndex = null) {
  const canvas = document.getElementById("price-chart");
  const series = state.monitor?.priceSeries || [];
  if (!series.length) return;

  const { ctx, w, h, pad, plotW, plotH } = chartLayout(canvas);
  ctx.clearRect(0, 0, w, h);

  const n = Math.max(...series.map((s) => s.points.length));
  const labels = series[0]?.points.map((p) => p.t) || [];
  // Plot % change from each series' open so mixed-priced names stay visible.
  const pctSeries = series.map((s) => {
    const base = s.points[0]?.close || 1;
    return {
      symbol: s.symbol,
      points: s.points.map((p) => ({
        t: p.t,
        close: p.close,
        pct: ((p.close - base) / base) * 100,
      })),
    };
  });
  const allY = pctSeries.flatMap((s) => s.points.map((p) => p.pct));
  const minY = Math.min(...allY);
  const maxY = Math.max(...allY);
  const span = maxY - minY || 1;

  const xAt = (i) => pad.l + (n <= 1 ? plotW / 2 : (i / (n - 1)) * plotW);
  const yAt = (v) => pad.t + (1 - (v - minY) / span) * plotH;

  ctx.strokeStyle = "rgba(232,240,234,0.12)";
  ctx.lineWidth = 1;
  for (let g = 0; g < 4; g++) {
    const y = pad.t + (g / 3) * plotH;
    ctx.beginPath();
    ctx.moveTo(pad.l, y);
    ctx.lineTo(pad.l + plotW, y);
    ctx.stroke();
  }

  ctx.fillStyle = "rgba(232,240,234,0.55)";
  ctx.font = "11px IBM Plex Sans, sans-serif";
  ctx.textAlign = "right";
  const fmtPct = (v) => `${v >= 0 ? "+" : ""}${v.toFixed(1)}%`;
  ctx.fillText(fmtPct(maxY), pad.l - 8, pad.t + 4);
  ctx.fillText(fmtPct(minY), pad.l - 8, pad.t + plotH);

  for (const s of pctSeries) {
    const color = SERIES_COLORS[s.symbol] || "#fff";
    ctx.strokeStyle = color;
    ctx.lineWidth = 2.2;
    ctx.beginPath();
    s.points.forEach((p, i) => {
      const x = xAt(i);
      const y = yAt(p.pct);
      if (i === 0) ctx.moveTo(x, y);
      else ctx.lineTo(x, y);
    });
    ctx.stroke();

    s.points.forEach((p, i) => {
      const x = xAt(i);
      const y = yAt(p.pct);
      const active = hoverIndex === i;
      ctx.fillStyle = color;
      ctx.beginPath();
      ctx.arc(x, y, active ? 4.5 : 2.4, 0, Math.PI * 2);
      ctx.fill();
      if (active) {
        ctx.strokeStyle = "rgba(255,255,255,0.9)";
        ctx.lineWidth = 1.5;
        ctx.stroke();
      }
    });
  }

  if (hoverIndex != null && hoverIndex >= 0 && hoverIndex < n) {
    const x = xAt(hoverIndex);
    ctx.strokeStyle = "rgba(232,240,234,0.55)";
    ctx.setLineDash([4, 4]);
    ctx.beginPath();
    ctx.moveTo(x, pad.t);
    ctx.lineTo(x, pad.t + plotH);
    ctx.stroke();
    ctx.setLineDash([]);

    ctx.fillStyle = "rgba(232,240,234,0.75)";
    ctx.textAlign = "center";
    ctx.fillText(labels[hoverIndex] || "", x, h - 8);
  } else {
    ctx.fillStyle = "rgba(232,240,234,0.45)";
    ctx.textAlign = "center";
    labels.forEach((label, i) => {
      if (i % Math.ceil(n / 5) !== 0 && i !== n - 1) return;
      ctx.fillText(label, xAt(i), h - 8);
    });
  }

  document.getElementById("monitor-legend").innerHTML = series
    .map((s) => {
      const color = SERIES_COLORS[s.symbol] || "#fff";
      return `<span class="legend-item"><span class="swatch" style="background:${color}"></span>${s.symbol}</span>`;
    })
    .join("");

  canvas._chartMeta = { n, xAt, pad, plotW };
}

function bindPriceChartHover() {
  const canvas = document.getElementById("price-chart");
  const pickIndex = (evt) => {
    const meta = canvas._chartMeta;
    if (!meta || meta.n < 1) return null;
    const rect = canvas.getBoundingClientRect();
    const x = evt.clientX - rect.left;
    if (x < meta.pad.l || x > meta.pad.l + meta.plotW) return null;
    const t = (x - meta.pad.l) / meta.plotW;
    return Math.round(t * (meta.n - 1));
  };

  const onMove = (evt) => {
    const idx = pickIndex(evt);
    state.hoverIndex = idx;
    drawPriceChart(idx);
    if (idx == null) {
      hideTooltip();
      return;
    }
    const series = state.monitor?.priceSeries || [];
    const t = series[0]?.points[idx]?.t || "";
    const rows = series
      .map((s) => {
        const pt = s.points[idx];
        if (!pt) return "";
        const base = s.points[0]?.close || 1;
        const pct = ((pt.close - base) / base) * 100;
        const pctLabel = `${pct >= 0 ? "+" : ""}${pct.toFixed(2)}%`;
        return `<div><span style="color:${SERIES_COLORS[s.symbol] || "#fff"}">${s.symbol}</span> · ${Number(pt.close).toFixed(2)} <span style="opacity:.7">(${pctLabel})</span></div>`;
      })
      .join("");
    showTooltip(evt.clientX, evt.clientY, `<strong>${t}</strong>${rows}`);
  };

  canvas.addEventListener("pointermove", onMove);
  canvas.addEventListener("pointerdown", onMove);
  canvas.addEventListener("pointerleave", () => {
    state.hoverIndex = null;
    drawPriceChart(null);
    hideTooltip();
  });
}

function drawActivityChart(hoverIdx = null) {
  const canvas = document.getElementById("activity-chart");
  const series = state.scout?.activitySeries || [];
  if (!series.length) return;

  const { ctx, w, h, pad, plotW, plotH } = chartLayout(canvas, {
    t: 16,
    r: 12,
    b: 34,
    l: 36,
  });
  ctx.clearRect(0, 0, w, h);

  const max = Math.max(100, ...series.map((d) => d.score));
  const barW = plotW / series.length;
  const gap = Math.min(14, barW * 0.28);

  series.forEach((d, i) => {
    const bh = (d.score / max) * plotH;
    const x = pad.l + i * barW + gap / 2;
    const y = pad.t + plotH - bh;
    const active = hoverIdx === i;
    ctx.fillStyle = active ? "#e09a5a" : "#1fa88f";
    ctx.fillRect(x, y, barW - gap, bh);
    ctx.fillStyle = "rgba(232,240,234,0.8)";
    ctx.font = "11px IBM Plex Sans, sans-serif";
    ctx.textAlign = "center";
    ctx.fillText(d.label, x + (barW - gap) / 2, h - 10);
    if (active) {
      ctx.fillStyle = "#fff";
      ctx.fillText(String(d.score), x + (barW - gap) / 2, y - 6);
    }
  });

  canvas._activityMeta = { series, pad, plotW, barW };
}

function bindActivityHover() {
  const canvas = document.getElementById("activity-chart");
  const onMove = (evt) => {
    const meta = canvas._activityMeta;
    if (!meta) return;
    const rect = canvas.getBoundingClientRect();
    const x = evt.clientX - rect.left;
    const i = Math.floor((x - meta.pad.l) / meta.barW);
    if (i < 0 || i >= meta.series.length) {
      drawActivityChart(null);
      hideTooltip();
      return;
    }
    drawActivityChart(i);
    const d = meta.series[i];
    showTooltip(
      evt.clientX,
      evt.clientY,
      `<strong>${d.label}</strong><div>Unusual activity score · ${d.score}</div>`
    );
  };
  canvas.addEventListener("pointermove", onMove);
  canvas.addEventListener("pointerleave", () => {
    drawActivityChart(null);
    hideTooltip();
  });
}

function renderList(id, items, mapper) {
  document.getElementById(id).innerHTML = (items || []).map(mapper).join("");
}

async function refresh() {
  statusEl.textContent = "Refreshing…";
  try {
    const [monitor, scout, news, risk, briefing] = await Promise.all([
      loadJson("./data/monitor.json"),
      loadJson("./data/scout.json"),
      loadJson("./data/news.json"),
      loadJson("./data/risk.json"),
      loadJson("./data/briefing.json"),
    ]);

    state.monitor = monitor;
    state.scout = scout;

    document.getElementById("monitor-stamp").textContent = fmtStamp(monitor.updatedAt);
    document.getElementById("monitor-headline").textContent = monitor.headline || "";
    renderQuotes(monitor.quotes);
    drawPriceChart(state.hoverIndex);

    document.getElementById("scout-stamp").textContent = fmtStamp(scout.updatedAt);
    document.getElementById("scout-headline").textContent = scout.headline || "";
    drawActivityChart();
    renderList(
      "scout-findings",
      scout.findings,
      (f) => `<li>
        <div class="finding-title"><span class="tag ${f.severity || ""}">${f.severity || "note"}</span>${f.title}</div>
        <div class="muted">${f.why}</div>
      </li>`
    );

    document.getElementById("news-stamp").textContent = fmtStamp(news.updatedAt);
    document.getElementById("news-headline").textContent = news.headline || "";
    renderList(
      "news-list",
      news.items,
      (n) => `<li>
        <div class="news-title"><span class="tag ${n.urgency || ""}">${n.urgency || "news"}</span>${n.title}</div>
        <div class="muted">${n.sector} · ${n.industry}</div>
      </li>`
    );

    document.getElementById("risk-stamp").textContent = fmtStamp(risk.updatedAt);
    document.getElementById("risk-headline").textContent = risk.headline || "";
    renderList(
      "risk-challenges",
      risk.challenges,
      (c) => `<li>
        <div class="challenge-title"><span class="tag ${c.severity || ""}">${c.source}</span>${c.proposal}</div>
        <div class="muted">${(c.risks || []).join(" · ")}</div>
      </li>`
    );

    document.getElementById("briefing-stamp").textContent = fmtStamp(briefing.updatedAt);
    document.getElementById("briefing-headline").textContent = briefing.headline || "";
    document.getElementById("briefing-summary").textContent = briefing.summary || "";
    renderList(
      "briefing-bullets",
      briefing.bullets,
      (b) => `<li>${b}</li>`
    );

    statusEl.textContent = `Updated ${fmtStamp(new Date().toISOString())}`;
  } catch (err) {
    statusEl.textContent = `Failed to load panels: ${err.message}`;
  }
}

bindPriceChartHover();
bindActivityHover();
document.getElementById("refresh").addEventListener("click", refresh);
window.addEventListener("resize", () => {
  drawPriceChart(state.hoverIndex);
  drawActivityChart();
});
refresh();
