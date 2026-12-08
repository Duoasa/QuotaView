"use strict";
const { EventEmitter } = require("node:events");
const fs = require("node:fs/promises");
const path = require("node:path");
const os = require("node:os");

function localDayKey(date) {
  const y = date.getFullYear();
  const m = String(date.getMonth() + 1).padStart(2, "0");
  const d = String(date.getDate()).padStart(2, "0");
  return `${y}-${m}-${d}`;
}

class GrokService extends EventEmitter {
  constructor(options = {}) {
    super();
    this.enabled = options.enabled !== false;
    this.tasks = [];
    this.usage = null;
    this.quota = null;
    this.state = {
      connected: false,
      message: "",
      lastEventAt: null,
    };
    this.timer = null;
    this.scanning = false;
  }

  async start() {
    if (!this.enabled) return;
    await this.scanLocal();
    clearInterval(this.timer);
    this.timer = setInterval(() => {
      this.scanLocal().catch(() => {});
    }, 10000);
  }

  async stop() {
    clearInterval(this.timer);
    this.timer = null;
  }

  async refresh() {
    if (!this.enabled) return;
    await this.scanLocal();
  }

  async scanLocal() {
    if (this.scanning || !this.enabled) return;
    this.scanning = true;
    try {
      const home = os.homedir();
      const candidates = [
        path.join(home, ".grok"),
        path.join(home, ".xai"),
        path.join(process.env.APPDATA || "", "grok"),
        path.join(process.env.LOCALAPPDATA || "", "grok"),
      ].filter(Boolean);

      let foundDir = null;
      const dayTotals = new Map();
      let latestTs = 0;

      for (const dir of candidates) {
        try {
          const st = await fs.stat(dir);
          if (!st.isDirectory()) continue;
          foundDir = dir;
          const entries = await fs.readdir(dir, { withFileTypes: true });
          for (const entry of entries) {
            if (!entry.isFile() || !/\.jsonl?$/i.test(entry.name)) continue;
            const full = path.join(dir, entry.name);
            const fst = await fs.stat(full).catch(() => null);
            if (!fst || fst.size > 8 * 1024 * 1024) continue;
            const raw = await fs.readFile(full, "utf8").catch(() => "");
            for (const line of raw.split("\n")) {
              if (!line || line[0] !== "{") continue;
              try {
                const row = JSON.parse(line);
                const tok = Number(
                  row.total_tokens ??
                    row.usage?.total_tokens ??
                    (Number(row.input_tokens || 0) + Number(row.output_tokens || 0)),
                );
                if (!Number.isFinite(tok) || tok <= 0) continue;
                const ts = Date.parse(row.timestamp || row.created_at || "") || fst.mtimeMs;
                const key = localDayKey(new Date(ts));
                const cur = dayTotals.get(key) || { date: key, total: 0, cost: 0 };
                cur.total += Math.trunc(tok);
                cur.cost += (tok * 3.0) / 1_000_000;
                dayTotals.set(key, cur);
                if (ts > latestTs) latestTs = ts;
              } catch {}
            }
          }
        } catch {}
      }

      const days = [...dayTotals.values()].sort((a, b) => a.date.localeCompare(b.date));
      const lifetimeTokens = days.reduce((s, d) => s + d.total, 0);
      this.usage = days.length
        ? {
            provider: "grok",
            days,
            summary: { lifetimeTokens },
            updatedAt: latestTs || Date.now(),
          }
        : null;
      this.state = {
        connected: !!foundDir,
        message: foundDir
          ? `已连接本地 Grok 目录 (${path.basename(foundDir)})`
          : "等待本地 Grok CLI / ~/.grok 记录",
        lastEventAt: latestTs || (foundDir ? Date.now() : null),
      };
      this.emit("change");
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

module.exports = { GrokService };
