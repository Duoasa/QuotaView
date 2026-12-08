"use strict";
const { EventEmitter } = require("node:events");
const fs = require("node:fs/promises");
const path = require("node:path");
const os = require("node:os");
const { execFile } = require("node:child_process");

const CLIENTS = ["antigravity", "antigravity-cli", "antigravity-ide"];
const UUID_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function localDayKey(date) {
  const y = date.getFullYear();
  const m = String(date.getMonth() + 1).padStart(2, "0");
  const d = String(date.getDate()).padStart(2, "0");
  return `${y}-${m}-${d}`;
}

function safeInt(v) {
  const n = Number(v);
  return Number.isFinite(n) && n >= 0 && n <= 1_000_000_000 ? Math.trunc(n) : null;
}

function parseTokens(row) {
  const input = safeInt(row.input_tokens);
  const output = safeInt(row.output_tokens);
  const cached = row.cache_read_tokens == null ? 0 : safeInt(row.cache_read_tokens);
  if (input === null || output === null || cached === null) return null;
  return { input, output, cached, total: input + cached + output };
}

function estimateCostUSD(model, tok) {
  const m = String(model || "").toLowerCase();
  let inRate = 1.25;
  let cacheRate = 0.3125;
  let outRate = 10.0;
  if (m.includes("flash-lite") || m.includes("flash_lite")) {
    inRate = 0.075;
    cacheRate = 0.01875;
    outRate = 0.3;
  } else if (m.includes("flash")) {
    inRate = 0.15;
    cacheRate = 0.0375;
    outRate = 0.6;
  } else if (m.includes("claude") || m.includes("sonnet") || m.includes("opus")) {
    inRate = 3.0;
    cacheRate = 0.3;
    outRate = 15.0;
  }
  const nonCachedIn = Math.max(0, tok.input);
  return (
    (nonCachedIn * inRate + tok.cached * cacheRate + tok.output * outRate) /
    1_000_000
  );
}

function formatModelLabel(raw) {
  if (!raw || typeof raw !== "string") return "Gemini";
  const cleaned = raw
    .replace(/-(low|medium|high|thinking|preview|latest)$/i, "")
    .replace(/[-_]+/g, " ")
    .trim();
  return cleaned
    .split(/\s+/)
    .map((w) => (w ? w[0].toUpperCase() + w.slice(1) : ""))
    .join(" ") || "Gemini";
}

function cleanSnippet(text, max = 90) {
  if (typeof text !== "string") return "";
  // Extract only the real user request if wrapped in XML blocks; strip metadata blocks completely
  const reqMatch = /<USER_REQUEST>([\s\S]*?)<\/USER_REQUEST>/i.exec(text);
  let body = reqMatch ? reqMatch[1] : text;
  body = body
    .replace(/<ADDITIONAL_METADATA>[\s\S]*?<\/ADDITIONAL_METADATA>/gi, " ")
    .replace(/<USER_SETTINGS_CHANGE>[\s\S]*?<\/USER_SETTINGS_CHANGE>/gi, " ")
    .replace(/<SYSTEM_MESSAGE>[\s\S]*?<\/SYSTEM_MESSAGE>/gi, " ")
    .replace(/The current local time is:[\s\S]*$/i, " ")
    .replace(/<[^>]+>/g, " ")
    .replace(/\s+/g, " ")
    .trim();
  return body.slice(0, max);
}

function parseAgyUsageJson(raw) {
  try {
    const report = JSON.parse(raw);
    if (report?.status !== "SUCCESS" || report?.command?.name !== "usage") return null;
    const summary = report.command.data;
    if (!Array.isArray(summary?.groups)) return null;
    const windows = [];
    for (const group of summary.groups) {
      if (!group?.name || !Array.isArray(group.buckets)) continue;
      const family =
        group.name === "Gemini Models"
          ? "Gemini"
          : group.name === "Claude and GPT models"
            ? "Claude/GPT"
            : group.name;
      for (const bucket of group.buckets) {
        if (bucket?.disabled === true) continue;
        const frac = Number(bucket?.remaining_fraction);
        if (!Number.isFinite(frac) || frac < 0 || frac > 1) continue;
        const period = String(bucket?.window || "");
        if (!period) continue;
        const resetMs = bucket.reset_time ? Date.parse(bucket.reset_time) : NaN;
        const remaining = Math.round(frac * 100);
        windows.push({
          name: `${family} ${period === "5h" ? "5-hour" : period}`,
          usedPercent: Math.max(0, Math.min(100, 100 - remaining)),
          remainingPercent: remaining,
          windowMinutes: period === "5h" ? 300 : period === "weekly" ? 10080 : undefined,
          resetAt: Number.isFinite(resetMs) && resetMs > 0 ? resetMs : undefined,
        });
      }
    }
    if (!windows.length) return null;
    return {
      provider: "antigravity",
      account: summary.plan ? { plan: String(summary.plan) } : undefined,
      windows,
      updatedAt: Date.now(),
    };
  } catch {
    return null;
  }
}

function probeAgyQuota(env) {
  return new Promise((resolve) => {
    const candidates =
      process.platform === "win32"
        ? ["agy.exe", "agy.cmd", "agy"]
        : ["agy"];
    let idx = 0;
    const next = () => {
      if (idx >= candidates.length) return resolve(null);
      const bin = candidates[idx++];
      try {
        execFile(
          bin,
          ["-p", "/usage", "--output-format", "json"],
          {
            timeout: 15000,
            maxBuffer: 1024 * 1024,
            windowsHide: true,
            env: { ...env, AGY_CLI_DISABLE_AUTO_UPDATE: "true" },
          },
          (err, stdout) => {
            if (!err && stdout) {
              const parsed = parseAgyUsageJson(String(stdout));
              if (parsed) return resolve(parsed);
            }
            next();
          },
        );
      } catch {
        next();
      }
    };
    next();
  });
}

class AntigravityService extends EventEmitter {
  constructor(options = {}) {
    super();
    this.enabled = options.enabled !== false;
    this.env = options.env || process.env;
    this.geminiRoot = path.join(os.homedir(), ".gemini");
    this.fileCache = new Map();
    this.tasks = [];
    this.usage = null;
    this.quota = null;
    this.state = {
      connected: false,
      message: "",
      lastEventAt: null,
    };
    this.timer = null;
    this.quotaTimer = null;
    this.scanning = false;
    this.lastDigest = "";
  }

  async start() {
    if (!this.enabled) return;
    await this.scanLocal();
    this.refreshQuota().catch(() => {});
    clearInterval(this.timer);
    this.timer = setInterval(() => {
      this.scanLocal().catch(() => {});
    }, 8000);
    clearInterval(this.quotaTimer);
    this.quotaTimer = setInterval(() => {
      this.refreshQuota().catch(() => {});
    }, 300000);
  }

  async stop() {
    clearInterval(this.timer);
    clearInterval(this.quotaTimer);
    this.timer = null;
    this.quotaTimer = null;
  }

  async refresh() {
    if (!this.enabled) return;
    await Promise.allSettled([this.scanLocal(), this.refreshQuota()]);
  }

  async refreshQuota() {
    if (!this.enabled) return;
    const q = await probeAgyQuota(this.env);
    if (q) {
      this.quota = q;
      this.emit("change");
    }
  }

  async parseTranscriptFile(filePath, stat) {
    const cached = this.fileCache.get(filePath);
    if (cached && cached.mtimeMs === stat.mtimeMs && cached.size === stat.size) {
      return cached;
    }
    const samples = new Map();
    let title = "";
    let latestFocus = "";
    let latestModel = "";
    let latestStatus = "completed";
    let latestTool = "";
    let startedAt = null;
    let updatedAt = stat.mtimeMs;
    try {
      const content = await fs.readFile(filePath, "utf8");
      const lines = content.split("\n");
      for (const rawLine of lines) {
        if (!rawLine || rawLine[0] !== "{") continue;
        let row;
        try {
          row = JSON.parse(rawLine);
        } catch {
          continue;
        }
        const ts = row.created_at ? Date.parse(row.created_at) : NaN;
        if (Number.isFinite(ts)) {
          if (startedAt === null || ts < startedAt) startedAt = ts;
          if (ts > updatedAt) updatedAt = ts;
        }
        if (
          !title &&
          row.type === "USER_INPUT" &&
          row.source === "USER_EXPLICIT" &&
          typeof row.content === "string"
        ) {
          title = cleanSnippet(row.content, 90);
        }
        if (row.type === "PLANNER_RESPONSE") {
          if (typeof row.model === "string" && row.model) latestModel = row.model;
          const idx = Number.isInteger(row.step_index) ? row.step_index : samples.size;
          const tok = parseTokens(row);
          if (tok && Number.isFinite(ts)) {
            samples.set(idx, {
              day: localDayKey(new Date(ts)),
              ...tok,
              cost: estimateCostUSD(row.model || latestModel, tok),
              ts,
            });
          }
          if (Array.isArray(row.tool_calls) && row.tool_calls.length > 0) {
            for (const call of row.tool_calls) {
              if (call?.name === "update_focus" && call?.args?.focus) {
                latestFocus = cleanSnippet(call.args.focus, 120);
              } else if (call?.name) {
                latestTool = String(call.name);
              }
            }
          }
          const isRecent = Date.now() - stat.mtimeMs < 25000;
          if (isRecent) {
            latestStatus =
              row.status === "DONE" && !(Array.isArray(row.tool_calls) && row.tool_calls.length)
                ? "completed"
                : latestTool
                  ? "working"
                  : "thinking";
          } else {
            latestStatus = "completed";
          }
        }
      }
    } catch {
      return null;
    }
    const entry = {
      mtimeMs: stat.mtimeMs,
      size: stat.size,
      samples,
      title,
      latestFocus,
      latestModel,
      latestStatus,
      latestTool,
      startedAt,
      updatedAt,
    };
    this.fileCache.set(filePath, entry);
    return entry;
  }

  async scanLocal() {
    if (this.scanning || !this.enabled) return;
    this.scanning = true;
    try {
      const seenFiles = new Set();
      const dayTotals = new Map();
      const tasks = [];
      let foundRoot = false;
      let latestTs = 0;
      let sessionCount = 0;
      let last5hTokens = 0;
      let last7dTokens = 0;
      let primaryModel = "";
      const nowMs = Date.now();
      const fiveHoursAgo = nowMs - 5 * 60 * 60 * 1000;
      const sevenDaysAgo = nowMs - 7 * 24 * 60 * 60 * 1000;

      for (const client of CLIENTS) {
        const brainDir = path.join(this.geminiRoot, client, "brain");
        let entries;
        try {
          entries = await fs.readdir(brainDir, { withFileTypes: true });
          foundRoot = true;
        } catch {
          continue;
        }
        for (const dirent of entries) {
          if (!dirent.isDirectory() || !UUID_RE.test(dirent.name)) continue;
          const sessionId = dirent.name.toLowerCase();
          const logsDir = path.join(brainDir, dirent.name, ".system_generated", "logs");
          const files = [];
          const chunksDir = path.join(logsDir, "chunks", "transcript_full");
          try {
            const chunkNames = (await fs.readdir(chunksDir))
              .filter((f) => f.endsWith(".jsonl"))
              .sort();
            for (const name of chunkNames) files.push(path.join(chunksDir, name));
          } catch {}
          files.push(path.join(logsDir, "transcript_full.jsonl"));
          files.push(path.join(logsDir, "transcript.jsonl"));

          const convSteps = new Map();
          let convTitle = "";
          let convFocus = "";
          let convModel = "";
          let convStatus = "completed";
          let convTool = "";
          let convStart = null;
          let convUpdate = 0;
          let parsedMain = false;

          for (const file of files) {
            if (file.endsWith("transcript.jsonl") && parsedMain) continue;
            let stat;
            try {
              stat = await fs.stat(file);
              if (!stat.isFile()) continue;
            } catch {
              continue;
            }
            seenFiles.add(file);
            if (file.endsWith("transcript_full.jsonl")) parsedMain = true;
            const parsed = await this.parseTranscriptFile(file, stat);
            if (!parsed) continue;
            for (const [step, sample] of parsed.samples.entries()) {
              convSteps.set(step, sample);
            }
            if (parsed.title && !convTitle) convTitle = parsed.title;
            if (parsed.latestFocus) convFocus = parsed.latestFocus;
            if (parsed.latestModel) convModel = parsed.latestModel;
            convStatus = parsed.latestStatus;
            if (parsed.latestTool) convTool = parsed.latestTool;
            if (parsed.startedAt && (convStart === null || parsed.startedAt < convStart)) {
              convStart = parsed.startedAt;
            }
            if (parsed.updatedAt > convUpdate) convUpdate = parsed.updatedAt;
          }

          if (convUpdate > 0) sessionCount++;
          if (convModel && convUpdate >= latestTs) primaryModel = convModel;
          let convTokens = 0;
          for (const sample of convSteps.values()) {
            convTokens += sample.total;
            if (sample.ts >= fiveHoursAgo) last5hTokens += sample.total;
            if (sample.ts >= sevenDaysAgo) last7dTokens += sample.total;
            const cur = dayTotals.get(sample.day) || {
              date: sample.day,
              total: 0,
              input: 0,
              output: 0,
              cached: 0,
              cost: 0,
            };
            cur.total += sample.total;
            cur.input += sample.input;
            cur.output += sample.output;
            cur.cached += sample.cached;
            cur.cost += sample.cost || 0;
            dayTotals.set(sample.day, cur);
            if (sample.ts > latestTs) latestTs = sample.ts;
          }

          if (convUpdate > 0 && Date.now() - convUpdate < 24 * 60 * 60 * 1000) {
            tasks.push({
              id: `antigravity:${sessionId}`,
              provider: "antigravity",
              title: convTitle || convFocus || `Antigravity 会话 ${sessionId.slice(0, 6)}`,
              status: convStatus,
              model: formatModelLabel(convModel),
              tool: convFocus || convTool || undefined,
              tokens: convTokens > 0 ? { total: convTokens } : undefined,
              startedAt: convStart || convUpdate,
              updatedAt: convUpdate,
              completedAt: convStatus === "completed" ? convUpdate : undefined,
            });
          }
        }
      }

      for (const key of this.fileCache.keys()) {
        if (!seenFiles.has(key)) this.fileCache.delete(key);
      }

      const days = [...dayTotals.values()].sort((a, b) => a.date.localeCompare(b.date));
      const lifetimeTokens = days.reduce((sum, d) => sum + d.total, 0);
      const totalCost = days.reduce((sum, d) => sum + (d.cost || 0), 0);
      this.tasks = tasks.sort((a, b) => (b.updatedAt || 0) - (a.updatedAt || 0)).slice(0, 12);
      this.usage = days.length
        ? {
            provider: "antigravity",
            days,
            summary: {
              lifetimeTokens,
              last5hTokens,
              last7dTokens,
              sessionCount,
              activeDays: days.length,
              totalCost,
              primaryModel: formatModelLabel(primaryModel),
            },
            updatedAt: latestTs || Date.now(),
          }
        : null;
      this.state = {
        connected: foundRoot,
        message: foundRoot
          ? days.length
            ? `已连接本地 Antigravity 日志（${days.length} 天记录）`
            : "已连接本地 Antigravity 目录"
          : "未检测到 ~/.gemini/antigravity 本地目录",
        lastEventAt: latestTs || (foundRoot ? Date.now() : null),
      };
      const digest = JSON.stringify({
        c: this.state.connected,
        t: this.tasks.map((x) => `${x.id}:${x.status}:${x.updatedAt}:${x.tokens?.total || 0}`),
        u: this.usage
          ? `${this.usage.days.length}:${this.usage.summary?.lifetimeTokens}:${this.usage.summary?.last5hTokens}:${this.usage.summary?.sessionCount}`
          : null,
      });
      if (digest !== this.lastDigest) {
        this.lastDigest = digest;
        this.emit("change");
      }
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

module.exports = { AntigravityService, parseAgyUsageJson };
