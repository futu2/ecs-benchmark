#!/usr/bin/env node
// Render the benchmark table as SVG charts. No dependencies: the point is that
// `node scripts/plot.js` works on a fresh clone with nothing installed, and the
// output is text, so a chart changing shows up in a diff.
//
//   node scripts/plot.js              # reads results/table.txt, writes results/charts/
//
// Text output rather than a plotting library because GitHub renders SVG inline,
// scales it without blurring, and keeps the repository free of binaries that no
// one can review.

"use strict";

const fs = require("fs");
const path = require("path");

const ROOT = path.resolve(__dirname, "..");
const TABLE = path.join(ROOT, "results", "table.txt");
const OUTDIR = path.join(ROOT, "results", "charts");

// ---------------------------------------------------------------- data

const ORDER = [
  "olmecs",
  "hecs 0.11",
  "bevy_ecs 0.20",
  "shipyard 0.11",
  "legion 0.4",
  "flecs 0.1",
  "EnTT 4.0",
  "specs 0.20",
  "apecs 0.10.1",
  "fennecs 0.7.3",
  "rust baseline",
];

const COMPETITORS = ORDER;

const SHORT = {
  "olmecs": "olmecs",
  "hecs 0.11": "hecs",
  "bevy_ecs 0.20": "bevy_ecs",
  "shipyard 0.11": "shipyard",
  "legion 0.4": "legion",
  "flecs 0.1": "flecs",
  "EnTT 4.0": "EnTT",
  "specs 0.20": "specs",
  "apecs 0.10.1": "apecs",
  "fennecs 0.7.3": "fennecs",
  "rust baseline": "baseline",
};

// Every implementation is drawn; the baseline is grey because it is not an ECS.
const COLOR = {
  "olmecs": "#1f77b4",
  "hecs 0.11": "#e6550d",
  "bevy_ecs 0.20": "#31a354",
  "shipyard 0.11": "#756bb1",
  "legion 0.4": "#d62728",
  "flecs 0.1": "#8c564b",
  "EnTT 4.0": "#006d77",
  "specs 0.20": "#bcbd22",
  "apecs 0.10.1": "#17becf",
  "fennecs 0.7.3": "#e377c2",
  "rust baseline": "#9e9e9e",
};

function loadTable(file) {
  const grid = {};
  let rows = 0;
  let skipped = 0;
  for (const line of fs.readFileSync(file, "utf8").split("\n")) {
    if (!line || line.startsWith("framework|")) continue;
    rows++;
    const [fw, sc, , , npv] = line.split("|");
    if (npv === "n/a" || (npv || "").startsWith("n/a:")) {
      skipped++;
      continue;
    }
    const v = Number(npv);
    if (!Number.isFinite(v) || v <= 0) {
      // A row whose timing is not a positive number is a bug in the table, not
      // something to drop silently: that is how a chart gets a gap nobody sees.
      console.error("plot.js: " + file + ": " + fw + "/" + sc + " has ns_per_visited=" + JSON.stringify(npv));
      process.exit(1);
    }
    (grid[fw] = grid[fw] || {})[sc] = v;
  }
  if (!rows) {
    console.error("plot.js: " + file + " has no data rows -- run scripts/run.sh first");
    process.exit(1);
  }
  console.error("plot.js: " + rows + " rows, " + skipped + " n/a, " + (rows - skipped) + " plotted");
  return grid;
}

// ---------------------------------------------------------------- svg kit

const FONT =
  "ui-sans-serif, -apple-system, 'Segoe UI', Roboto, Helvetica, Arial, sans-serif";

const esc = (s) =>
  String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");

function svg(width, height, body) {
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="${height}" viewBox="0 0 ${width} ${height}" font-family="${FONT}">
<rect width="100%" height="100%" fill="#ffffff"/>
${body}
</svg>
`;
}

const f1 = (n) => (n >= 10 ? n.toFixed(0) : n >= 1 ? n.toFixed(1) : n.toFixed(2));

function text(x, y, s, opts = {}) {
  const {
    size = 12,
    fill = "#333",
    anchor = "start",
    weight = "normal",
    italic = false,
    opacity = 1,
  } = opts;
  return `<text x="${x.toFixed(1)}" y="${y.toFixed(1)}" font-size="${size}" fill="${fill}" text-anchor="${anchor}" font-weight="${weight}"${italic ? ' font-style="italic"' : ""}${opacity !== 1 ? ` opacity="${opacity}"` : ""}>${esc(s)}</text>`;
}

function line(x1, y1, x2, y2, stroke = "#e8e8e8", width = 1, dash = null) {
  return `<line x1="${x1.toFixed(1)}" y1="${y1.toFixed(1)}" x2="${x2.toFixed(1)}" y2="${y2.toFixed(1)}" stroke="${stroke}" stroke-width="${width}"${dash ? ` stroke-dasharray="${dash}"` : ""}/>`;
}

function rect(x, y, w, h, fill, opts = {}) {
  const { stroke = "none", width = 0, rx = 0, opacity = 1 } = opts;
  return `<rect x="${x.toFixed(1)}" y="${y.toFixed(1)}" width="${Math.max(0, w).toFixed(1)}" height="${Math.max(0, h).toFixed(1)}" fill="${fill}"${stroke !== "none" ? ` stroke="${stroke}" stroke-width="${width}"` : ""}${rx ? ` rx="${rx}"` : ""}${opacity !== 1 ? ` opacity="${opacity}"` : ""}/>`;
}

function circle(cx, cy, r, fill, opts = {}) {
  const { stroke = "none", width = 0 } = opts;
  return `<circle cx="${cx.toFixed(1)}" cy="${cy.toFixed(1)}" r="${r}" fill="${fill}"${stroke !== "none" ? ` stroke="${stroke}" stroke-width="${width}"` : ""}/>`;
}

function polyline(pts, stroke, width = 2, opts = {}) {
  const { dash = null, opacity = 1 } = opts;
  const d = pts.map((p) => `${p[0].toFixed(1)},${p[1].toFixed(1)}`).join(" ");
  return `<polyline points="${d}" fill="none" stroke="${stroke}" stroke-width="${width}" stroke-linejoin="round" stroke-linecap="round"${dash ? ` stroke-dasharray="${dash}"` : ""}${opacity !== 1 ? ` opacity="${opacity}"` : ""}/>`;
}

// Log-scale helpers.
//
// The value is clamped to the axis range. Without the clamp a slower machine or
// a compiler change pushes a point past lo/hi and the line is drawn outside the
// plot area, which looks like a rendering bug rather than a measurement.
const LOG10 = Math.log(10);
const clampLog = (v, lo, hi) => Math.min(Math.max(v, lo), hi);
const logPos = (v, lo, hi, px, span) =>
  px + ((Math.log10(clampLog(v, lo, hi)) - Math.log10(lo)) / (Math.log10(hi) - Math.log10(lo))) * span;

function decadeTicks(lo, hi) {
  const out = [];
  const d0 = Math.floor(Math.log10(lo));
  const d1 = Math.ceil(Math.log10(hi));
  for (let d = d0; d <= d1; d++) {
    for (const m of [1, 2, 5]) {
      const v = m * Math.pow(10, d);
      if (v >= lo && v <= hi) out.push(v);
    }
  }
  return out;
}

// ---------------------------------------------------------------- legend

// Grid legend. `cols` is the number of *columns*; items fill row by row.
function legend(items, x, y, opts = {}) {
  const { cols = 1, size = 12, gapY = 18, gapX = 130 } = opts;
  let out = "";
  items.forEach((it, i) => {
    const col = i % cols;
    const row = Math.floor(i / cols);
    const cx = x + col * gapX;
    const cy = y + row * gapY;
    out += rect(cx, cy - 8, 10, 10, it.color, { rx: 2 });
    out += text(cx + 15, cy + 1, it.label, { size, fill: "#444" });
  });
  return out;
}

// Refuse to draw a chart that promises a framework it has no row for: a version
// bump in ORDER that is not applied to the table used to make that framework
// disappear from every chart, silently.
function requireRows(label, grid, frameworks) {
  const missing = frameworks.filter((fw) => !grid[fw] || !Object.keys(grid[fw]).length);
  if (missing.length) {
    console.error("plot.js: " + label + " has no plotted rows for: " + missing.join(", "));
    console.error("plot.js: check that ORDER matches results/table.txt (framework labels carry versions).");
    process.exit(1);
  }
}

// ---------------------------------------------------------------- chart 1
// Entity-count scaling. The headline finding: a step at 4 M, then flat.

function chartScale(grid, W = 900, H = 540) {
  const scs = ["1000", "10000", "100000", "1000000", "4000000", "16000000", "32000000", "64000000"];
  const xs = scs.map((_, i) => i);
  const all = [];
  for (const fw of ORDER) for (const n of scs) {
    const v = grid[fw] && grid[fw]["scale-" + n];
    if (v) all.push(v);
  }
  requireRows("scale.svg", grid, COMPETITORS);
  const lo = 0.08;
  const hi = 12;

  const m = { l: 62, r: 30, t: 96, b: 62 };
  const pw = W - m.l - m.r;
  const ph = H - m.t - m.b;
  const px = (i) => m.l + (i / (xs.length - 1)) * pw;
  const py = (v) => m.t + ph - ((Math.log10(clampLog(v, lo, hi)) - Math.log10(lo)) / (Math.log10(hi) - Math.log10(lo))) * ph;

  let b = "";
  b += text(20, 26, "Per-entity cost vs entity count", { size: 15, weight: "600" });
  b += text(20, 43, "ns per entity visited \u00b7 lower is better \u00b7 log scale", {
    size: 11, fill: "#888",
  });

  for (const t of decadeTicks(lo, hi)) {
    const y = py(t);
    b += line(m.l, y, m.l + pw, y, "#efefef", 1);
    b += text(m.l - 8, y + 4, f1(t), { size: 11, fill: "#777", anchor: "end" });
  }

  const labels = ["1 K", "10 K", "100 K", "1 M", "4 M", "16 M", "32 M", "64 M"];
  xs.forEach((i) => {
    b += line(px(i), m.t, px(i), m.t + ph, "#f6f6f6", 1);
    b += text(px(i), m.t + ph + 18, labels[i], { size: 11, fill: "#666", anchor: "middle" });
  });
  b += text(m.l + pw / 2, H - 16, "entities in the world", { size: 11, fill: "#888", anchor: "middle" });

  // The 4 M cache cliff, marked once rather than left for the reader to infer.
  const i4 = xs.indexOf("4000000");
  b += line(px(i4), m.t, px(i4), m.t + ph, "#c9c9c9", 1, "3 3");
  b += text(m.l + 8, m.t + 14, "4 M: working set leaves L3 (dashed line)", { size: 10, fill: "#999", italic: true });

  for (const fw of COMPETITORS) {
    const pts = [];
    xs.forEach((i, k) => {
      const v = grid[fw] && grid[fw]["scale-" + scs[k]];
      if (v) pts.push([px(i), py(v)]);
    });
    if (!pts.length) continue;
    const isDyna = fw === "olmecs";
    b += polyline(pts, COLOR[fw], isDyna ? 2.8 : 1.7, { opacity: isDyna ? 1 : 0.85 });
    for (const p of pts) b += circle(p[0], p[1], isDyna ? 3.6 : 2.4, COLOR[fw]);
  }

  b += legend(
    COMPETITORS.map((fw) => ({ label: SHORT[fw], color: COLOR[fw] })),
    m.l, m.t - 30, { cols: 9, gapX: 92, gapY: 17, size: 11 }
  );
  b += text(m.l, m.t - 10, "grey = bare Vec loop, not an ECS", { size: 10, fill: "#999" });

  return svg(W, H, b);
}

// ---------------------------------------------------------------- chart 2
// How many times slower than olmecs, per scenario. This is the "does the
// ordering hold" chart: a bar below 1 means a framework beat olmecs there.

function chartRatios(grid, W = 880, H = 620) {
  const scenarios = [
    "sparse-1", "sparse-10", "sparse-50", "sparse-90", "sparse-100",
    "shapes-f32x2", "shapes-f32x4", "shapes-f32x8",
    "three-components", "multi-query", "structural",
    "spawn", "bulk-spawn", "random-write", "fragmentation",
    "random-access", "lifecycle", "many-archetypes",
  ];
  const others = ORDER.filter((f) => f !== "olmecs");
  requireRows("ratios.svg", grid, ORDER);

  const m = { l: 150, r: 40, t: 74, b: 46 };
  const pw = W - m.l - m.r;
  const rowH = 15;
  const groupGap = 12;
  const ph = scenarios.length * (others.length * rowH + groupGap);
  const height = m.t + ph + m.b;

  const lo = 0.1;
  const hi = 400;
  const x = (v) => logPos(v, lo, hi, m.l, pw);

  let b = "";
  b += text(20, 26, "Each framework against olmecs, scenario by scenario", { size: 15, weight: "600" });
  b += text(20, 44, "how many times slower than olmecs \u00b7 1.0 = tie \u00b7 left of the line is faster", {
    size: 11, fill: "#888",
  });

  for (const t of [0.1, 0.2, 0.5, 1, 2, 5, 10, 50, 100, 400]) {
    b += line(x(t), m.t - 6, x(t), m.t + ph + 6, t === 1 ? "#999" : "#f0f0f0", t === 1 ? 1.6 : 1, t === 1 ? null : "2 3");
    b += text(x(t), m.t + ph + 22, t === 1 ? "1.0" : String(t), { size: 10, fill: "#777", anchor: "middle" });
  }
  b += text(m.l + pw / 2, height - 8, "times slower than olmecs (log scale)", {
    size: 11, fill: "#888", anchor: "middle",
  });

  scenarios.forEach((sc, si) => {
    const gy = m.t + si * (others.length * rowH + groupGap);
    const dyna = grid["olmecs"] && grid["olmecs"][sc];
    if (si % 2 === 0) {
      b += rect(m.l - 138, gy - 3, pw + 176, others.length * rowH + groupGap - 2, "#fafafa");
    }
    b += text(m.l - 10, gy + others.length * rowH / 2 + 2, sc, {
      size: 11, fill: "#444", anchor: "end", weight: "600",
    });
    if (!dyna) return;
    others.forEach((fw, fi) => {
      const v = grid[fw] && grid[fw][sc];
      if (!v) return;
      const r = v / dyna;
      const ry = gy + fi * rowH;
      const x1 = x(Math.min(Math.max(r, lo), hi));
      const w = Math.abs(x1 - x(1));
      const fill = COLOR[fw];
      b += rect(Math.min(x1, x(1)), ry, w, rowH - 5, fill, {
        opacity: fw === "rust baseline" ? 0.45 : 0.8, rx: 1.5,
      });
      if (r >= 3) {
        b += text(x1 + 4, ry + rowH - 8, r >= 100 ? r.toFixed(0) + "\u00d7" : r.toFixed(1) + "\u00d7", {
          size: 9, fill: "#777",
        });
      }
    });
  });

  b += legend(
    others.map((fw) => ({ label: SHORT[fw], color: COLOR[fw] })),
    20, height - 34, { cols: 9, gapX: 92, gapY: 16, size: 11 }
  );

  return svg(W, height, b);
}

// ---------------------------------------------------------------- chart 3
// Hit rate: the query-setup-cost signature.

function chartHitRate(grid, W = 760, H = 500) {
  requireRows("hit-rate.svg", grid, COMPETITORS);
  const pcts = [1, 10, 50, 90, 100];
  const scs = pcts.map((p) => "sparse-" + p);
  const m = { l: 62, r: 34, t: 104, b: 58 };
  const pw = W - m.l - m.r;
  const ph = H - m.t - m.b;
  const lo = 0.1, hi = 200;
  const px = (i) => m.l + (i / (pcts.length - 1)) * pw;
  const py = (v) => m.t + ph - ((Math.log10(clampLog(v, lo, hi)) - Math.log10(lo)) / (Math.log10(hi) - Math.log10(lo))) * ph;

  let b = "";
  b += text(20, 26, "Cost of the same query at different hit rates", { size: 15, weight: "600" });
  b += text(20, 44, "identical pos+vel query, only the fraction of entities carrying Vel changes", {
    size: 11, fill: "#888",
  });

  for (const t of decadeTicks(lo, hi)) {
    const y = py(t);
    b += line(m.l, y, m.l + pw, y, "#efefef");
    b += text(m.l - 8, y + 4, f1(t), { size: 11, fill: "#777", anchor: "end" });
  }
  pcts.forEach((p, i) => {
    b += text(px(i), m.t + ph + 18, p + "%", { size: 11, fill: "#666", anchor: "middle" });
  });
  b += text(m.l + pw / 2, H - 16, "fraction of entities that carry Vel", {
    size: 11, fill: "#888", anchor: "middle",
  });

  for (const fw of COMPETITORS) {
    const pts = [];
    scs.forEach((sc, i) => {
      const v = grid[fw] && grid[fw][sc];
      if (v) pts.push([px(i), py(v)]);
    });
    if (pts.length < 2) continue;
    const isDyna = fw === "olmecs";
    b += polyline(pts, COLOR[fw], isDyna ? 2.8 : 1.6, { opacity: isDyna ? 1 : 0.8 });
    for (const p of pts) b += circle(p[0], p[1], isDyna ? 3.4 : 2.2, COLOR[fw]);
  }

  b += legend(COMPETITORS.map((fw) => ({ label: SHORT[fw], color: COLOR[fw] })), m.l, m.t - 26, { cols: 5, gapX: 150, gapY: 17, size: 11 });

  b += text(m.l, m.t + ph + 40,
    "flat = no per-query setup cost. flecs and specs fall 35\u00d7 and 28\u00d7 from 100% to 1%:", {
      size: 10, fill: "#999",
    });
  b += text(m.l, m.t + ph + 53,
    "almost all of their cost at low hit rates is query construction, not iteration.", {
      size: 10, fill: "#999",
    });

  return svg(W, H, b);
}

// ---------------------------------------------------------------- chart 4
// Component width. The f32x8 colu`mn is where the SIMD story reverses.

function chartShapes(grid, W = 880, H = 450) {
  requireRows("shapes.svg", grid, COMPETITORS);
  const shapes = ["shapes-f32x2", "shapes-f32x4", "shapes-f32x8"];
  const m = { l: 66, r: 40, t: 66, b: 62 };
  const pw = W - m.l - m.r;
  const ph = H - m.t - m.b;
  const lo = 0.08, hi = 30;
  const py = (v) => m.t + ph - ((Math.log10(clampLog(v, lo, hi)) - Math.log10(lo)) / (Math.log10(hi) - Math.log10(lo))) * ph;

  const fws = COMPETITORS;
  const groupW = pw / shapes.length;
  const barW = Math.min(22, (groupW - 26) / fws.length);

  let b = "";
  b += text(20, 26, "Component width: 8, 16 and 32 bytes", { size: 15, weight: "600" });
  b += text(20, 44, "ns per visited entity \u00b7 log scale \u00b7 same entity count, same work", {
    size: 11, fill: "#888",
  });

  for (const t of decadeTicks(lo, hi)) {
    const y = py(t);
    b += line(m.l, y, m.l + pw, y, "#efefef");
    b += text(m.l - 8, y + 4, f1(t), { size: 11, fill: "#777", anchor: "end" });
  }

  shapes.forEach((sc, gi) => {
    const gx = m.l + gi * groupW;
    const startX = gx + (groupW - barW * fws.length) / 2;
    b += text(gx + groupW / 2, m.t + ph + 20, sc.replace("shapes-", ""), {
      size: 12, fill: "#555", anchor: "middle", weight: "600",
    });
    fws.forEach((fw, fi) => {
      const v = grid[fw] && grid[fw][sc];
      if (!v) return;
      const x = startX + fi * barW;
      const y = py(v);
      b += rect(x + 1, y, barW - 2, m.t + ph - y, COLOR[fw], { opacity: fw === "rust baseline" ? 0.45 : 0.85, rx: 1.5 });
    });
  });
  b += text(m.l + pw / 2, H - 14, "component shape (number of f32 lanes)", {
    size: 11, fill: "#888", anchor: "middle",
  });

  b += legend(fws.map((fw) => ({ label: SHORT[fw], color: COLOR[fw] })), 20, H - 26, {
    cols: 9, gapX: 92, gapY: 15, size: 10,
  });
  return svg(W, H, b);
}

function chartOverview(grid, W = 700, H = 380) {
  // The geometric mean is over iteration scenarios only: `spawn` and
  // `bulk-spawn` are build-only (their ns/visited is construction cost), so
  // averaging them with query costs would mix two different operations.
  const scenarios = [
    "sparse-1", "sparse-10", "sparse-50", "sparse-90", "sparse-100",
    "shapes-f32x2", "shapes-f32x4", "shapes-f32x8",
    "three-components", "multi-query", "structural",
    "random-write", "fragmentation", "random-access", "lifecycle", "many-archetypes",
  ];
  const rows = COMPETITORS.map((fw) => {
    const vs = scenarios.map((s) => grid[fw] && grid[fw][s]).filter((v) => v);
    // No plotted scenarios means the geometric mean of nothing: NaN, which
    // used to go straight into a rect width.
    if (!vs.length) {
      console.error("plot.js: no iteration rows for " + fw + "; cannot draw the overview");
      process.exit(1);
    }
    const gm = Math.exp(vs.reduce((a, v) => a + Math.log(v), 0) / vs.length);
    return { fw, gm };
  }).sort((a, b) => a.gm - b.gm);

  const m = { l: 110, r: 70, t: 62, b: 44 };
  const pw = W - m.l - m.r;
  const rowH = 30;
  const ph = rows.length * rowH;
  const H2 = m.t + ph + m.b;
  const max = Math.max(...rows.map((r) => r.gm)) * 1.05;

  let b = "";
  b += text(20, 26, "Geometric mean across the 16 iteration scenarios", { size: 15, weight: "600" });
  b += text(20, 44, "ns per visited entity \u00b7 lower is better \u00b7 spawn/bulk-spawn excluded (build-only)", {
    size: 11, fill: "#888",
  });

  rows.forEach((r, i) => {
    const y = m.t + i * rowH;
    const w = (r.gm / max) * pw;
    b += rect(m.l, y + 5, w, rowH - 13, COLOR[r.fw], {
      opacity: r.fw === "rust baseline" ? 0.45 : 0.85, rx: 2,
    });
    b += text(m.l - 10, y + rowH / 2 + 2, SHORT[r.fw], {
      size: 12, fill: "#444", anchor: "end", weight: r.fw === "olmecs" ? "700" : "normal",
    });
    b += text(m.l + w + 6, y + rowH / 2 + 2, r.gm.toFixed(2), {
      size: 11, fill: "#666",
    });
  });
  b += line(m.l, m.t + ph + 2, m.l + pw, m.t + ph + 2, "#ddd");
  b += text(20, H2 - 14,
    "The baseline is a bare Vec loop, not an ECS \u2014 it marks the floor, it is not a competitor.", {
      size: 10, fill: "#999",
    });

  return svg(W, H2, b);
}

// ---------------------------------------------------------------- chart 5
// Peak resident memory of the built world, log-log. A straight line with slope
// 1 means a constant number of bytes per entity; a line that flattens at small
// sizes is runtime overhead, not the world.

function chartMemory(grid, W = 900, H = 540) {
  requireRows("memory.svg", grid, COMPETITORS);
  const sizes = [1000, 10000, 100000, 1000000, 4000000, 16000000, 32000000, 64000000];
  const idx = sizes.map((n, i) => i).filter((i) => COMPETITORS.some((fw) => grid[fw] && grid[fw][sizes[i]]));
  if (idx.length < 2) {
    console.error("plot.js: memory.svg needs at least two sizes with data");
    process.exit(1);
  }
  const m = { l: 66, r: 30, t: 96, b: 62 };
  const pw = W - m.l - m.r;
  const ph = H - m.t - m.b;
  // MiB on y, entities on x, both log.
  const xlo = Math.log10(sizes[idx[0]]), xhi = Math.log10(sizes[idx[idx.length - 1]]);
  const allMb = [];
  for (const fw of COMPETITORS) for (const n of sizes) if (grid[fw] && grid[fw][n]) allMb.push(grid[fw][n] / 1024);
  const ylo = Math.floor(Math.log10(Math.min(...allMb))) - 0.2;
  const yhi = Math.ceil(Math.log10(Math.max(...allMb))) + 0.2;
  const fill = idx.map((_, k) => k);
  const px = (i) => m.l + ((Math.log10(sizes[i]) - xlo) / (xhi - xlo)) * pw;
  const py = (mb) => m.t + ph - ((Math.log10(clampLog(mb, Math.pow(10, ylo), Math.pow(10, yhi))) - ylo) / (yhi - ylo)) * ph;

  let b = "";
  b += text(20, 26, "Peak resident memory of the built world", { size: 15, weight: "600" });
  b += text(20, 43, "MiB at the process peak (VmHWM) · log scales · one process per size", {
    size: 11, fill: "#888",
  });

  for (const t of decadeTicks(Math.pow(10, ylo), Math.pow(10, yhi))) {
    const y = py(t);
    b += line(m.l, y, m.l + pw, y, "#efefef", 1);
    b += text(m.l - 8, y + 4, f1(t) + " MiB", { size: 11, fill: "#777", anchor: "end" });
  }
  for (const i of idx) {
    b += line(px(i), m.t, px(i), m.t + ph, "#f6f6f6", 1);
    const lbl = ["1 K", "10 K", "100 K", "1 M", "4 M", "16 M", "32 M", "64 M"][i];
    b += text(px(i), m.t + ph + 18, lbl, { size: 11, fill: "#666", anchor: "middle" });
  }
  b += text(m.l + pw / 2, H - 16, "entities in the world", { size: 11, fill: "#888", anchor: "middle" });

  // A slope-1 guide: constant bytes per entity from the 1 M point onwards.
  const guide = [1000000, 64000000].filter((n) => sizes.includes(n));
  if (guide.length === 2) {
    const ref = grid["hecs 0.11"] && grid["hecs 0.11"][1000000];
    if (ref) {
      const p1 = [px(sizes.indexOf(1000000)), py(ref / 1024)];
      const p2 = [px(sizes.indexOf(64000000)), py((ref / 1024) * 64)];
      b += polyline([p1, p2], "#bbb", 1.2, { dash: "4 4", opacity: 0.9 });
      b += text(p2[0] + 6, p2[1] + 4, "slope 1: constant B/entity", { size: 9, fill: "#aaa", italic: true });
    }
  }

  for (const fw of COMPETITORS) {
    const pts = [];
    for (const i of idx) {
      const kb = grid[fw] && grid[fw][sizes[i]];
      if (kb) pts.push([px(i), py(kb / 1024)]);
    }
    if (pts.length < 2) continue;
    const isDyna = fw === "olmecs";
    b += polyline(pts, COLOR[fw], isDyna ? 2.8 : 1.7, { opacity: isDyna ? 1 : 0.85 });
    for (const p of pts) b += circle(p[0], p[1], isDyna ? 3.6 : 2.4, COLOR[fw]);
  }

  b += legend(
    COMPETITORS.map((fw) => ({ label: SHORT[fw], color: COLOR[fw] })),
    m.l, m.t - 34, { cols: 9, gapX: 92, gapY: 17, size: 11 }
  );
  b += text(m.l, m.t - 12,
    "includes the language runtime: a managed runtime's floor is tens of MiB before any entity exists",
    { size: 10, fill: "#999", italic: true });

  return svg(W, H, b);
}

// ---------------------------------------------------------------- main

// ---------------------------------------------------------------- chart 6
// Parallel speedup over each framework's own serial pass, 8 workers.

function loadMemory(file) {
  const grid = {};
  let rows = 0;
  for (const line of fs.readFileSync(file, "utf8").split("\n")) {
    if (!line || line.startsWith("framework|")) continue;
    rows++;
    const [fw, sc, kb] = line.split("|");
    const n = Number((sc || "").replace("scale-", ""));
    if (!Number.isFinite(n) || n <= 0) continue;
    // A row the harness could not measure is drawn as nothing, not as zero:
    // a zero would read as "used no memory", which is the opposite of a crash.
    if (!/^[0-9]+$/.test(kb || "")) continue;
    (grid[fw] = grid[fw] || {})[n] = Number(kb);
  }
  if (!rows) {
    console.error("plot.js: " + file + " has no data rows");
    process.exit(1);
  }
  return grid;
}

function loadParallel(file) {
  const grid = {};
  let rows = 0;
  for (const line of fs.readFileSync(file, "utf8").split("\n")) {
    if (!line || line.startsWith("framework|")) continue;
    rows++;
    const [fw, , n, , , sp] = line.split("|");
    if (!/^[0-9]+$/.test(n)) continue;
    const v = Number(sp);
    if (!Number.isFinite(v)) continue; // an n/a row: no speedup to draw
    (grid[fw] = grid[fw] || {})[Number(n)] = v;
  }
  if (!rows) {
    console.error("plot.js: " + file + " has no data rows");
    process.exit(1);
  }
  return grid;
}

function chartParallel(grid, W = 760, H = 420) {
  const SIZES = [100000, 1000000, 4000000];
  const COL = ["#9ecae1", "#1f77b4", "#e6550d"];
  const rows = Object.keys(grid)
    .sort((a, b) => (grid[b][1000000] || 0) - (grid[a][1000000] || 0));
  const m = { l: 120, r: 140, t: 92, b: 46 };
  const pw = W - m.l - m.r;
  const rowH = 48;
  const H2 = m.t + rows.length * rowH + m.b;
  const max = 8;
  const x = (v) => m.l + (v / max) * pw;

  let b = "";
  b += text(20, 26, "Parallel speedup over the same framework's serial pass", {
    size: 15, weight: "600",
  });
  b += text(20, 44, "8 workers \u00b7 process pinned to 8 cores \u00b7 1.0 = no speedup \u00b7 intra-process", {
    size: 11, fill: "#888",
  });
  for (let t = 0; t <= max; t += 2) {
    b += line(x(t), m.t - 6, x(t), m.t + rows.length * rowH + 2, "#f0f0f0", 1, "2 3");
    b += text(x(t), m.t + rows.length * rowH + 20, String(t), {
      size: 10, fill: "#777", anchor: "middle",
    });
  }
  b += line(x(1), m.t - 6, x(1), m.t + rows.length * rowH + 2, "#999", 1.6);
  b += text(m.l + pw / 2, H2 - 10, "speedup over the framework's serial pass (x)", {
    size: 11, fill: "#888", anchor: "middle",
  });

  rows.forEach((fw, i) => {
    const y = m.t + i * rowH;
    b += text(m.l - 10, y + 20, SHORT[fw] || fw, {
      size: 12, fill: "#444", anchor: "end",
      weight: fw === "olmecs" ? "700" : "normal",
    });
    SIZES.forEach((n, k) => {
      const v = Math.min(grid[fw][n] || 0, max);
      b += rect(m.l, y + 5 + k * 12, x(v) - m.l, 10, COL[k], { opacity: 0.9, rx: 2 });
      b += text(x(v) + 5, y + 13 + k * 12, v.toFixed(2) + "x", { size: 9, fill: "#666" });
    });
  });
  SIZES.forEach((n, k) => {
    const lx = W - m.r + 20;
    b += rect(lx, m.t - 32 + k * 16, 10, 10, COL[k], { rx: 2 });
    b += text(lx + 16, m.t - 23 + k * 16, n === 100000 ? "100 K" : n === 1000000 ? "1 M" : "4 M", {
      size: 10, fill: "#666",
    });
  });
  return svg(W, H2, b);
}

function main() {
  const PARALLEL = path.join(ROOT, "results", "parallel.txt");
  const MEMORY = path.join(ROOT, "results", "memory.txt");
  if (!fs.existsSync(TABLE)) {
    console.error(`missing ${TABLE} -- run scripts/run.sh first`);
    process.exit(1);
  }
  fs.mkdirSync(OUTDIR, { recursive: true });
  const grid = loadTable(TABLE);

  // Render every chart first, then write: a failure part-way through used to
  // leave some charts from the new table and some from the old one.
  const charts = {
    "scale.svg": chartScale(grid),
    "ratios.svg": chartRatios(grid),
    "hit-rate.svg": chartHitRate(grid),
    "shapes.svg": chartShapes(grid),

    "overview.svg": chartOverview(grid),
  };
  if (fs.existsSync(MEMORY)) {
    charts["memory.svg"] = chartMemory(loadMemory(MEMORY));
  }
  if (fs.existsSync(PARALLEL)) {
    charts["parallel.svg"] = chartParallel(loadParallel(PARALLEL));
  }
  for (const [name, body] of Object.entries(charts)) {
    if (/NaN|undefined|Infinity/.test(body)) {
      console.error(`plot.js: ${name} would contain NaN/undefined/Infinity; nothing written`);
      process.exit(1);
    }
  }
  for (const [name, body] of Object.entries(charts)) {
    fs.writeFileSync(path.join(OUTDIR, name), body);
    console.log(`  results/charts/${name}  ${(body.length / 1024).toFixed(1)} KB`);
  }
}

main();
