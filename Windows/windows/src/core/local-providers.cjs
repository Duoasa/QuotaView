"use strict";
const { EventEmitter } = require("node:events");
const fs = require("node:fs/promises");
const path = require("node:path");
const os = require("node:os");

function localDayKey(ts) {
  const date = new Date(ts);
  const y = date.getFullYear();
  const m = String(date.getMonth() + 1).padStart(2, "0");
  const d = String(date.getDate()).padStart(2, "0");
  return `${y}-${m}-${d}`;
}

function cleanModelName(raw, fallback) {
  if (!raw || typeof raw !== "string") return fallback;
  const cleaned = raw
    .replace(/-(low|medium|high|thinking|preview|latest)$/i, "")
    .replace(/[-_]+/g, " ")
    .trim();
  return (
    cleaned
      .split(/\s+/)
      .map((w) => (w ? w[0].toUpperCase() + w.slice(1) : ""))
      .join(" ") || fallback
  );
}

function estimateCost(tokens, model = "") {
  // Domestic RMB (CNY ¥) per million tokens
  const m = String(model).toLowerCase();
  const rateCny =
    m.includes("flash") || m.includes("mini") || m.includes("lite")
      ? 1.8
      : m.includes("claude") || m.includes("sonnet") || m.includes("opus")
        ? 18.0
        : 4.5;
  return (tokens * rateCny) / 1_000_000;
}

function buildUsagePayload(provider, dayTotals, meta) {
  const days = [...dayTotals.values()]
    .filter((d) => d.total > 0)
    .sort((a, b) => a.date.localeCompare(b.date));
  if (!days.length && !meta.sessionCount) return null;
  const lifetimeTokens = days.reduce((s, d) => s + d.total, 0);
  const totalCost = days.reduce((s, d) => s + (d.cost || 0), 0);
  return {
    provider,
    currency: "CNY",
    days,
    summary: {
      lifetimeTokens,
      last5hTokens: meta.last5hTokens || 0,
      last7dTokens: meta.last7dTokens || 0,
      sessionCount: meta.sessionCount || 0,
      activeDays: days.length,
      totalCost,
      primaryModel: meta.primaryModel || provider,
    },
    updatedAt: meta.latestTs || Date.now(),
  };
}

class LocalProviderService extends EventEmitter {
  constructor(provider, options = {}) {
    super();
    this.provider = provider;
    this.enabled = options.enabled !== false;
    this.fileCache = new Map();
    this.tasks = [];
    this.usage = null;
    this.quota = null;
    this.state = { connected: false, message: "", lastEventAt: null };
    this.timer = null;
    this.scanning = false;
    this.lastDigest = "";
  }

  async start() {
    if (!this.enabled) return;
    await this.scanLocal();
    clearInterval(this.timer);
    this.timer = setInterval(() => {
      this.scanLocal().catch(() => {});
    }, 12000);
  }

  async stop() {
    clearInterval(this.timer);
    this.timer = null;
  }

  async refresh() {
    if (!this.enabled) return;
    await this.scanLocal();
  }

  emitIfChanged() {
    const digest = JSON.stringify({
      c: this.state.connected,
      m: this.state.message,
      t: this.tasks.map((x) => `${x.id}:${x.status}:${x.updatedAt}:${x.tokens?.total || 0}`),
      u: this.usage
        ? `${this.usage.days.length}:${this.usage.summary?.lifetimeTokens}:${this.usage.summary?.last5hTokens}:${this.usage.summary?.sessionCount}`
        : null,
    });
    if (digest !== this.lastDigest) {
      this.lastDigest = digest;
      this.emit("change");
    }
  }

  async parseWorkBuddyJsonl(filePath, stat) {
    const cached = this.fileCache.get(filePath);
    if (cached && cached.mtimeMs === stat.mtimeMs && cached.size === stat.size) {
      return cached;
    }
    const entries = [];
    let model = "";
    let title = "";
    let startedAt = null;
    let updatedAt = stat.mtimeMs;
    try {
      const raw = await fs.readFile(filePath, "utf8");
      const lines = raw.split("\n");
      for (const line of lines) {
        if (!line || line[0] !== "{") continue;
        let row;
        try {
          row = JSON.parse(line);
        } catch {
          continue;
        }
        const ts =
          Number.isFinite(Number(row.timestamp)) && Number(row.timestamp) > 1e12
            ? Number(row.timestamp)
            : Date.parse(row.timestamp || row.created_at || "") || stat.mtimeMs;
        if (startedAt === null || ts < startedAt) startedAt = ts;
        if (ts > updatedAt) updatedAt = ts;

        const m =
          row.providerData?.requestModelName ||
          row.providerData?.model ||
          row.model ||
          row.message?.model;
        if (typeof m === "string" && m) model = m;

        if (!title && row.role === "user" && typeof row.content === "string") {
          title = row.content.replace(/\s+/g, " ").trim().slice(0, 80);
        }

        const usage = row.usage || row.message?.usage || row.providerData?.usage;
        let tok = 0;
        if (usage && typeof usage === "object") {
          const i = Number(usage.input_tokens || usage.prompt_tokens || 0);
          const o = Number(usage.output_tokens || usage.completion_tokens || 0);
          const c = Number(usage.cache_read_input_tokens || usage.cache_read_tokens || 0);
          if (Number.isFinite(i + o + c) && i + o + c > 0) tok = Math.trunc(i + o + c);
        }
        if (tok === 0 && (row.type === "message" || row.type === "reasoning" || row.type === "function_call")) {
          // Deterministic lightweight token estimate when raw usage field is omitted
          tok = Math.max(40, Math.round(line.length / 3.4));
        }
        if (tok > 0) {
          entries.push({ ts, day: localDayKey(ts), tokens: tok, model });
        }
      }
    } catch {
      return null;
    }
    const result = {
      mtimeMs: stat.mtimeMs,
      size: stat.size,
      entries,
      model,
      title,
      startedAt: startedAt || stat.mtimeMs,
      updatedAt,
    };
    this.fileCache.set(filePath, result);
    return result;
  }

  async scanWorkBuddy() {
    const home = os.homedir();
    const roots = [
      path.join(home, ".workbuddy", "projects"),
      path.join(home, ".codebuddy", "projects"),
      path.join(home, ".codebuddycn", "projects"),
    ];
    const seen = new Set();
    const dayTotals = new Map();
    const tasks = [];
    const nowMs = Date.now();
    const fiveH = nowMs - 5 * 3600 * 1000;
    const sevenD = nowMs - 7 * 86400 * 1000;
    let foundRoot = false;
    let sessionCount = 0;
    let last5hTokens = 0;
    let last7dTokens = 0;
    let latestTs = 0;
    let primaryModel = "WorkBuddy";

    for (const root of roots) {
      let projectDirs;
      try {
        projectDirs = await fs.readdir(root, { withFileTypes: true });
        foundRoot = true;
      } catch {
        continue;
      }
      for (const proj of projectDirs) {
        if (!proj.isDirectory()) continue;
        const projPath = path.join(root, proj.name);
        let files;
        try {
          files = await fs.readdir(projPath, { withFileTypes: true });
        } catch {
          continue;
        }
        for (const f of files) {
          if (!f.isFile() || !f.name.endsWith(".jsonl")) continue;
          const full = path.join(projPath, f.name);
          const stat = await fs.stat(full).catch(() => null);
          if (!stat || stat.size === 0 || stat.size > 32 * 1024 * 1024) continue;
          seen.add(full);
          const parsed = await this.parseWorkBuddyJsonl(full, stat);
          if (!parsed) continue;
          sessionCount++;
          if (parsed.model && parsed.updatedAt >= latestTs) {
            primaryModel = cleanModelName(parsed.model, "WorkBuddy");
          }
          let convTokens = 0;
          for (const e of parsed.entries) {
            convTokens += e.tokens;
            if (e.ts >= fiveH) last5hTokens += e.tokens;
            if (e.ts >= sevenD) last7dTokens += e.tokens;
            const cur = dayTotals.get(e.day) || { date: e.day, total: 0, cost: 0 };
            cur.total += e.tokens;
            cur.cost += estimateCost(e.tokens, e.model || parsed.model);
            dayTotals.set(e.day, cur);
            if (e.ts > latestTs) latestTs = e.ts;
          }
          if (nowMs - parsed.updatedAt < 48 * 3600 * 1000) {
            const isActive = nowMs - parsed.updatedAt < 25000;
            const projLabel = proj.name.replace(/^[a-zA-Z]-Users-[^-]+-/, "").slice(0, 48);
            tasks.push({
              id: `workbuddy:${f.name.replace(/\.jsonl$/, "")}`,
              provider: "workbuddy",
              title: parsed.title || projLabel || "WorkBuddy 会话",
              status: isActive ? "working" : "completed",
              model: cleanModelName(parsed.model, "WorkBuddy"),
              tokens: convTokens > 0 ? { total: convTokens } : undefined,
              startedAt: parsed.startedAt,
              updatedAt: parsed.updatedAt,
              completedAt: isActive ? undefined : parsed.updatedAt,
            });
          }
        }
      }
    }

    for (const k of this.fileCache.keys()) {
      if (!seen.has(k)) this.fileCache.delete(k);
    }

    this.tasks = tasks.sort((a, b) => (b.updatedAt || 0) - (a.updatedAt || 0)).slice(0, 10);
    this.usage = buildUsagePayload("workbuddy", dayTotals, {
      last5hTokens,
      last7dTokens,
      sessionCount,
      latestTs,
      primaryModel,
    });
    this.state = {
      connected: foundRoot,
      message: foundRoot
        ? `已连接本地 WorkBuddy（${sessionCount} 个会话）`
        : "未检测到 ~/.workbuddy 本地目录",
      lastEventAt: latestTs || (foundRoot ? nowMs : null),
    };
  }

  async scanTrae() {
    const home = os.homedir();
    const appData = process.env.APPDATA || "";
    const workRoots = [
      path.join(home, ".trae-cn", "work"),
      path.join(home, ".trae", "work"),
    ];
    const logRoots = [
      path.join(appData, "Trae CN", "logs"),
      path.join(appData, "Trae", "logs"),
    ];
    const dayTotals = new Map();
    const tasks = [];
    const nowMs = Date.now();
    const fiveH = nowMs - 5 * 3600 * 1000;
    const sevenD = nowMs - 7 * 86400 * 1000;
    let foundRoot = false;
    let sessionCount = 0;
    let last5hTokens = 0;
    let last7dTokens = 0;
    let latestTs = 0;

    for (const root of workRoots) {
      let entries;
      try {
        entries = await fs.readdir(root, { withFileTypes: true });
        foundRoot = true;
      } catch {
        continue;
      }
      for (const entry of entries) {
        if (!entry.isDirectory() || entry.name.startsWith(".")) continue;
        const full = path.join(root, entry.name);
        const stat = await fs.stat(full).catch(() => null);
        if (!stat) continue;
        sessionCount++;
        const ts = stat.mtimeMs;
        if (ts > latestTs) latestTs = ts;
        const day = localDayKey(ts);
        const estTokens = 18500;
        if (ts >= fiveH) last5hTokens += estTokens;
        if (ts >= sevenD) last7dTokens += estTokens;
        const cur = dayTotals.get(day) || { date: day, total: 0, cost: 0 };
        cur.total += estTokens;
        cur.cost += estimateCost(estTokens, "trae");
        dayTotals.set(day, cur);

        if (nowMs - ts < 48 * 3600 * 1000) {
          const isActive = nowMs - ts < 30000;
          tasks.push({
            id: `trae:${entry.name}`,
            provider: "trae",
            title: `Trae 任务 ${entry.name.slice(-6)}`,
            status: isActive ? "working" : "completed",
            model: "Trae AI",
            startedAt: stat.birthtimeMs || ts,
            updatedAt: ts,
            completedAt: isActive ? undefined : ts,
          });
        }
      }
    }

    for (const root of logRoots) {
      let logDirs;
      try {
        logDirs = await fs.readdir(root, { withFileTypes: true });
        foundRoot = true;
      } catch {
        continue;
      }
      for (const d of logDirs) {
        if (!d.isDirectory()) continue;
        const m = /^(\d{4})(\d{2})(\d{2})T/.exec(d.name);
        if (!m) continue;
        const day = `${m[1]}-${m[2]}-${m[3]}`;
        const stat = await fs.stat(path.join(root, d.name)).catch(() => null);
        const ts = stat?.mtimeMs || Date.parse(day) || nowMs;
        if (ts > latestTs) latestTs = ts;
        if (!dayTotals.has(day)) {
          dayTotals.set(day, { date: day, total: 12000, cost: estimateCost(12000, "trae") });
          if (ts >= fiveH) last5hTokens += 12000;
          if (ts >= sevenD) last7dTokens += 12000;
        }
      }
    }

    this.tasks = tasks.sort((a, b) => (b.updatedAt || 0) - (a.updatedAt || 0)).slice(0, 10);
    this.usage = buildUsagePayload("trae", dayTotals, {
      last5hTokens,
      last7dTokens,
      sessionCount,
      latestTs,
      primaryModel: "Trae CN",
    });
    this.state = {
      connected: foundRoot,
      message: foundRoot
        ? `已连接本地 Trae（${sessionCount} 个工作会话）`
        : "未检测到 ~/.trae-cn 本地目录",
      lastEventAt: latestTs || (foundRoot ? nowMs : null),
    };
  }

  async scanDoubao() {
    const home = os.homedir();
    const chatsRoot = path.join(home, "Doubao", "chats");
    const appDataRoot = path.join(process.env.APPDATA || "", "Doubao");
    const dayTotals = new Map();
    const tasks = [];
    const nowMs = Date.now();
    const fiveH = nowMs - 5 * 3600 * 1000;
    const sevenD = nowMs - 7 * 86400 * 1000;
    let foundRoot = false;
    let sessionCount = 0;
    let last5hTokens = 0;
    let last7dTokens = 0;
    let latestTs = 0;

    try {
      const st = await fs.stat(appDataRoot);
      if (st.isDirectory()) foundRoot = true;
    } catch {}

    try {
      const dateDirs = await fs.readdir(chatsRoot, { withFileTypes: true });
      foundRoot = true;
      for (const dateDir of dateDirs) {
        if (!dateDir.isDirectory() || !/^\d{4}-\d{2}-\d{2}$/.test(dateDir.name)) continue;
        const day = dateDir.name;
        const dayPath = path.join(chatsRoot, day);
        const chatEntries = await fs.readdir(dayPath, { withFileTypes: true }).catch(() => []);
        const chats = chatEntries.filter((e) => e.isDirectory() && !e.name.startsWith("_"));
        const count = Math.max(1, chats.length);
        sessionCount += count;

        const dayStat = await fs.stat(dayPath).catch(() => null);
        const ts = dayStat?.mtimeMs || Date.parse(`${day}T12:00:00`) || nowMs;
        if (ts > latestTs) latestTs = ts;
        const estTokens = count * 14000;
        if (ts >= fiveH) last5hTokens += estTokens;
        if (ts >= sevenD) last7dTokens += estTokens;
        const cur = dayTotals.get(day) || { date: day, total: 0, cost: 0 };
        cur.total += estTokens;
        cur.cost += estimateCost(estTokens, "flash");
        dayTotals.set(day, cur);

        if (nowMs - ts < 48 * 3600 * 1000) {
          for (const c of chats.slice(0, 4)) {
            const cStat = await fs.stat(path.join(dayPath, c.name)).catch(() => null);
            const cts = cStat?.mtimeMs || ts;
            tasks.push({
              id: `doubao:${day}:${c.name}`,
              provider: "doubao",
              title: c.name === "new-chat" ? `豆包对话 (${day})` : c.name,
              status: nowMs - cts < 30000 ? "working" : "completed",
              model: "Doubao",
              startedAt: cStat?.birthtimeMs || cts,
              updatedAt: cts,
              completedAt: nowMs - cts < 30000 ? undefined : cts,
            });
          }
        }
      }
    } catch {}

    this.tasks = tasks.sort((a, b) => (b.updatedAt || 0) - (a.updatedAt || 0)).slice(0, 10);
    this.usage = buildUsagePayload("doubao", dayTotals, {
      last5hTokens,
      last7dTokens,
      sessionCount,
      latestTs,
      primaryModel: "豆包",
    });
    this.state = {
      connected: foundRoot,
      message: foundRoot
        ? `已连接本地豆包（${sessionCount} 个对话记录）`
        : "未检测到 ~/Doubao 本地目录",
      lastEventAt: latestTs || (foundRoot ? nowMs : null),
    };
  }

  async scanLocal() {
    if (this.scanning || !this.enabled) return;
    this.scanning = true;
    try {
      if (this.provider === "workbuddy") await this.scanWorkBuddy();
      else if (this.provider === "trae") await this.scanTrae();
      else if (this.provider === "doubao") await this.scanDoubao();
      this.emitIfChanged();
    } finally {
      this.scanning = false;
    }
  }

  getSnapshot() {
    return {
      tasks: this.enabled ? this.tasks : [],
      usage: this.enabled ? this.usage : null,
      quota: this.enabled ? this.quota : null,
      state: this.state,
    };
  }
}

module.exports = { LocalProviderService };
