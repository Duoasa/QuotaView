"use strict";
// Hook helpers are headless and must bypass Electron readiness and single-instance.
const codexHookIndex = process.argv.indexOf("--quotaview-codex-hook");
const hookIndex = process.argv.indexOf("--quotaview-hook");
if (codexHookIndex >= 0) {
  Promise.resolve(
    require("./core/codex-hook.cjs").main(
      process.argv.slice(codexHookIndex + 1),
    ),
  ).then(
    () => process.exit(0),
    () => process.exit(0),
  );
} else if (hookIndex >= 0) {
  Promise.resolve(
    require("./core/hook.cjs").main(process.argv.slice(hookIndex + 1)),
  ).then(
    () => process.exit(0),
    () => process.exit(0),
  );
} else if (process.argv.includes("--cleanup-integrations")) {
  const { app } = require("electron");
  const path = require("node:path");
  app.setName("QuotaView Windows");
  if (!app.requestSingleInstanceLock()) app.exit(1);
  else
    app
      .whenReady()
      .then(async () => {
        const { SettingsStore } = require("./core/settings.cjs");
        const store = new SettingsStore(app.getPath("userData")),
          settings = store.load();
        const result = await require("./core/cleanup.cjs").cleanupIntegrations({
          dataDir: app.getPath("userData"),
          settings,
          packaged: app.isPackaged,
          executable: app.isPackaged
            ? require("./core/helper-runtime.cjs").materializeHelper(
                process.resourcesPath,
                app.getPath("userData"),
              )
            : process.execPath,
          hookPath: path.join(__dirname, "core/hook.cjs"),
        });
        if (result.ok) {
          store.update({
            providers: { codex: false, claude: false, dsh: false, kimi: false },
            codexActivityHooks: false,
            startAtLogin: false,
          });
          app.setLoginItemSettings({ openAtLogin: false });
        }
        app.exit(result.ok ? 0 : 1);
      })
      .catch(() => app.exit(1));
} else {
  runApplication();
}
function runApplication() {
  const {
    app,
    BrowserWindow,
    ipcMain,
    Tray,
    Menu,
    nativeImage,
    screen,
    shell,
    dialog,
    Notification,
    nativeTheme,
    session,
    net,
    windowsUpdater,
  } = require("electron");
  const fs = require("node:fs"),
    path = require("node:path"),
    os = require("node:os"),
    crypto = require("node:crypto");
  const { QuotaProxy, proxyEnvironment } = require("./core/proxy.cjs");
  const quotaProxy = new QuotaProxy((url) =>
    session.defaultSession.resolveProxy(url),
  );
  const { SettingsStore, cleanSettings } = require("./core/settings.cjs");
  const { DismissedTasks } = require("./core/task-history.cjs");
  const { selectRelease } = require("./core/updates.cjs");
  const { roundedRegion } = require("./core/window-material.cjs");
  const { fileURLToPath } = require("node:url");
  const {
    ForegroundMonitor,
    safeExternal,
    placeIsland,
  } = require("./core/platform.cjs");
  const { CodexService } = require("./core/codex.cjs");
  const { AntigravityService } = require("./core/antigravity.cjs");
  const { GrokService } = require("./core/grok.cjs");
  const { LocalProviderService } = require("./core/local-providers.cjs");
  const { IntegrationService } = require("./core/integrations.cjs");
  const { displayState, needsAttention, attentionKey } = require("../shared/task-state.js");
  const SMOKE = process.argv.includes("--smoke-test");
  const APPROVAL_TEST = process.argv.includes("--approval-test");
  const APPROVAL_DEMO = APPROVAL_TEST || process.argv.includes("--approval-demo");
  const approvalReport = process.argv.find(a => a.startsWith("--approval-report="))?.slice(18);
  let approvalRoot;
  if (APPROVAL_DEMO) {
    const base = process.argv.find(a => a.startsWith("--approval-demo-dir="))?.slice(20) || path.join(os.tmpdir(), "quotaview-approval-demo");
    fs.mkdirSync(base, { recursive: true });
    approvalRoot = fs.mkdtempSync(path.join(base, "run-"));
    app.setPath("userData", path.join(approvalRoot, "data"));
  }
  const smokeReport = process.argv
    .find((a) => a.startsWith("--smoke-report="))
    ?.slice(15);
  if (SMOKE)
    app.setPath(
      "userData",
      fs.mkdtempSync(path.join(os.tmpdir(), "quotaview-smoke-")),
    );
  app.setName("QuotaView Windows");
  if (!app.requestSingleInstanceLock()) {
    app.quit();
    return;
  }
  let store,
    dismissed,
    settings,
    codex,
    antigravity,
    workbuddy,
    trae,
    doubao,
    grok,
    integrations,
    tray,
    island,
    capsule,
    preferences,
    refreshTimer,
    collapseTimer,
    hideTimer,
    pointerTimer,
    updateTimer,
    catTimer,
    activeDisplayId;
  const windowLoads = new Map();
  const rendererErrors = [];
  const CAT_STAGE_EXTRA = 0;
  let expanded = false,
    pinned = false,
    hovered = false,
    catOffsetX = 0,
    catOffsetY = 0,
    catDir = 1,
    catPaused = false,
    catTurnUntil = 0,
    catWalking = false,
    expansionReason = null,
    quitting = false,
    lastSnapshot = null,
    update = { available: false, checking: false };
  const completionLedger = new (require("./core/task-lifecycle.cjs").CompletionLedger)();
  let oldTaskStates = new Map(),
    oldAttentionKeys = new Map(),
    notifyQuota = new Map(),
    publishTimer = null,
    backendRevision = 0;
  const foreground = new ForegroundMonitor();
  const ROOT = path.join(__dirname, "..");
  const HTML = path.join(ROOT, "dist", "renderer", "index.html");
  const RELEASE_API =
    "https://api.github.com/repos/Duoasa/QuotaView/releases?per_page=30";
  const RELEASE_PAGE = "https://github.com/Duoasa/QuotaView/releases";
  windowsUpdater?.on("state", (value) => { update = value; publish(); });
  function locale() {
    return settings?.language === "zh" ||
      (settings?.language === "system" && app.getLocale().startsWith("zh"))
      ? "zh"
      : "en";
  }
  function word(en, zh) {
    return locale() === "zh" ? zh : en;
  }
  function display() {
    const all = screen.getAllDisplays();
    const primary = screen.getPrimaryDisplay();
    if (settings.display === "primary") return primary;
    if (settings.display === "secondary")
      return all.find((x) => x.id !== primary.id) || primary;
    if (settings.display === "active" && activeDisplayId)
      return all.find((x) => x.id === activeDisplayId) || primary;
    if (settings.display === "cursor" || settings.display === "active")
      return screen.getDisplayNearestPoint(screen.getCursorScreenPoint());
    return all.find((x) => String(x.id) === settings.display) || primary;
  }
  function secureWindow(win) {
    win.webContents.on("render-process-gone", (_event, details) =>
      rendererErrors.push("Renderer exited: " + details.reason),
    );
    win.webContents.on("console-message", (_event, details, _line, _source) => {
      if (details?.level === "error")
        rendererErrors.push(String(details.message).slice(0, 500));
    });
    win.webContents.setWindowOpenHandler(() => ({ action: "deny" }));
    // Renderer documents never navigate. All external links use the narrow IPC route.
    win.webContents.on("will-navigate", (event) => event.preventDefault());
    win.webContents.on("will-attach-webview", (event) =>
      event.preventDefault(),
    );
    win.on("closed", () => {
      if (win === preferences) preferences = null;
    });
  }
  function createWindow(view, width, height) {
    const win = new BrowserWindow({
      width,
      height,
      show: false,
      frame: false,
      transparent: view !== "settings",
      resizable: view === "settings",
      minWidth: view === "settings" ? 720 : undefined,
      minHeight: view === "settings" ? 520 : undefined,
      skipTaskbar: view !== "settings",
      alwaysOnTop: view !== "settings" && settings.alwaysOnTop,
      backgroundColor: view === "settings" ? "#17191f" : "#00000000",
      hasShadow: view === "settings",
      title: "喵坞",
      icon: path.join(ROOT, "dist", "assets", "icon.png"),
      webPreferences: {
        preload: path.join(__dirname, "preload.cjs"),
        contextIsolation: true,
        nodeIntegration: false,
        sandbox: true,
        webSecurity: true,
        allowRunningInsecureContent: false,
        devTools: !app.isPackaged,
      },
    });
    secureWindow(win);
    windowLoads.set(
      view,
      win.loadFile(HTML, { query: { view, effectsSmoke: SMOKE ? "1" : "0" } }),
    );
    win.once("ready-to-show", () => {
      if (!SMOKE) win.showInactive();
    });
    return win;
  }
  function material() {
    if (nativeTheme.themeSource !== settings.theme)
      nativeTheme.themeSource = settings.theme;
    for (const win of [island, capsule, preferences])
      if (win && !win.isDestroyed()) {
        if (win !== preferences)
          win.setAlwaysOnTop(settings.alwaysOnTop, "floating");
        const value = win === preferences ? "mica" : "none";
        if (
          process.platform === "win32" &&
          typeof win.setBackgroundMaterial === "function"
        ) {
          try {
            win.setBackgroundMaterial(value);
            win.qvMaterial = value;
          } catch {
            win.qvMaterial = "none";
          }
        }
        win.setBackgroundColor("#00000000");
      }
  }
  let boundsTarget = null;
  function syncNativePet(boundsOverride) {
    if (typeof app.syncCatPet !== "function" || SMOKE || APPROVAL_DEMO) return;
    const b = boundsOverride || boundsTarget || island?.getBounds?.();
    if (!b) return;
    const hasAlert = !!(lastSnapshot?.tasks || []).some(needsAttention);
    try {
      app.syncCatPet({
        bounds: b,
        dir: catDir,
        walking: catWalking,
        paused: catPaused || !settings?.catPatrol,
        alert: hasAlert,
        visible: !quitting && !!island && !island.isDestroyed(),
      });
    } catch {}
  }
  function reposition(height, forceNoAnimate = false) {
    if (!island || island.isDestroyed()) return;
    const d = display();
    const width = expanded ? settings.islandWidth : 270;
    const targetHeight = expanded
      ? Math.min(height || boundsTarget?.height || 570, d.workArea.height - (settings.showCapsule ? 112 : 16))
      : 52;
    const target = placeIsland(d, width, targetHeight, catOffsetX, catOffsetY);
    if (JSON.stringify(target) === JSON.stringify(boundsTarget)) {
      syncNativePet(target);
      return;
    }
    const from = island.getBounds();
    const animate =
      !forceNoAnimate &&
      !!island.qvRegion &&
      from.y === target.y &&
      Math.abs(from.x + from.width / 2 - target.x - target.width / 2) <= 2;
    boundsTarget = target;
    // One IPC per endpoint. Native animation keeps the WebView viewport fixed.
    island.setBounds(target, animate);
    syncNativePet(target);
    if (capsule && !capsule.isDestroyed()) {
      const b = placeIsland(d, 360, 76, catOffsetX, 0);
      capsule.setBounds({ ...b, y: target.y + target.height - 22 }, animate);
    }
  }
  function updateCatPatrolState() {
    const shouldWalk =
      !SMOKE &&
      !APPROVAL_DEMO &&
      !!settings?.catPatrol &&
      !catPaused &&
      !expanded &&
      !hovered &&
      Date.now() >= catTurnUntil;
    if (shouldWalk !== catWalking) {
      catWalking = shouldWalk;
      syncNativePet();
      publish();
    }
    return shouldWalk;
  }
  function startCatPatrolTimer() {
    clearInterval(catTimer);
    if (SMOKE || APPROVAL_DEMO) return;
    catTimer = setInterval(() => {
      if (!island || island.isDestroyed() || !settings) return;
      const now = Date.now();
      if (!settings.catPatrol || catPaused || expanded || hovered) {
        if (catWalking) {
          catWalking = false;
          syncNativePet();
          publish();
        }
        return;
      }
      if (now < catTurnUntil) {
        if (catWalking) {
          catWalking = false;
          syncNativePet();
          publish();
        }
        return;
      }
      if (!catWalking) {
        catWalking = true;
        syncNativePet();
        publish();
      }
      const d = display();
      const b = d.bounds || d.workArea;
      const w = Math.min(270, b.width);
      const maxOffset = Math.max(0, Math.floor((b.width - w) / 2) - 96);
      if (maxOffset <= 12) return;
      catOffsetX += catDir * 1;
      if (catOffsetX >= maxOffset) {
        catOffsetX = maxOffset;
        catDir = -1;
        catTurnUntil = now + 900;
        catWalking = false;
        reposition(undefined, true);
        publish();
        return;
      }
      if (catOffsetX <= -maxOffset) {
        catOffsetX = -maxOffset;
        catDir = 1;
        catTurnUntil = now + 900;
        catWalking = false;
        reposition(undefined, true);
        publish();
        return;
      }
      reposition(undefined, true);
    }, 33);
  }
  function setExpanded(value, reason) {
    clearTimeout(hideTimer);
    expanded = !!value;
    if (!expanded) pinned = false;
    expansionReason = reason || null;
    // Measure content before positioning; do not jump through a placeholder.
    publish();
  }
  function snapshot() {
    const a = codex?.getSnapshot?.() || {};
    const ag = antigravity?.getSnapshot?.() || {};
    const wb = workbuddy?.getSnapshot?.() || {};
    const tr = trae?.getSnapshot?.() || {};
    const db = doubao?.getSnapshot?.() || {};
    const gk = grok?.getSnapshot?.() || {};
    const b = integrations?.getSnapshot?.() || {};
    const allTasks = [
      ...(ag.tasks || []),
      ...(wb.tasks || []),
      ...(tr.tasks || []),
      ...(db.tasks || []),
      ...(a.tasks || []),
      ...(gk.tasks || []),
      ...(b.tasks || []),
    ].filter((t) => settings.providers[t.provider] !== false);
    const backgroundTasks = allTasks.filter((t) => t.sessionKind === "memory");
    const tasks = allTasks
      .filter((t) => t.sessionKind !== "memory" && !dismissed?.has(t))
      .sort((x, y) => (y.updatedAt || 0) - (x.updatedAt || 0))
      .slice(0, 512);
    const quota = b.quota || {};
    const usage = b.usage || {};
    return {
      tasks,
      backgroundTasks,
      quotas: {
        antigravity: ag.quota || null,
        workbuddy: wb.quota || null,
        trae: tr.quota || null,
        doubao: db.quota || null,
        codex: a.quota || null,
        claude: quota.provider === "claude" ? quota : quota.claude || null,
        grok: gk.quota || null,
      },
      usage: {
        antigravity: ag.usage || null,
        workbuddy: wb.usage || null,
        trae: tr.usage || null,
        doubao: db.usage || null,
        codex: a.usage || null,
        claude: usage.provider === "claude" ? usage : usage.claude || null,
        grok: gk.usage || null,
      },
      providers: {
        antigravity: {
          enabled: settings.providers.antigravity,
          ...(ag.state || {}),
        },
        workbuddy: {
          enabled: settings.providers.workbuddy,
          ...(wb.state || {}),
        },
        trae: {
          enabled: settings.providers.trae,
          ...(tr.state || {}),
        },
        doubao: {
          enabled: settings.providers.doubao,
          ...(db.state || {}),
        },
        codex: { enabled: settings.providers.codex, ...(a.state || {}) },
        claude: {
          enabled: settings.providers.claude,
          ...(b.states?.claude || {}),
        },
        grok: {
          enabled: settings.providers.grok,
          ...(gk.state || {}),
        },
        dsh: { enabled: settings.providers.dsh, ...(b.states?.dsh || {}) },
        kimi: { enabled: settings.providers.kimi, ...(b.states?.kimi || {}) },
      },
      settings,
      displays: screen.getAllDisplays().map((d) => ({
        id: String(d.id),
        name: d.label || `Display ${d.id}`,
        primary: d.id === screen.getPrimaryDisplay().id,
        width: d.bounds.width,
        height: d.bounds.height,
        scaleFactor: d.scaleFactor,
      })),
      version: app.getVersion(),
      locale: locale(),
      update,
      ui: { expanded, expansionReason, pinned, hovered,
        cat: {
          dir: catDir,
          walking: catWalking,
          paused: catPaused,
          patrol: !!settings?.catPatrol,
        },
        maxHeight: Math.max(64, display().workArea.height - (settings.showCapsule ? 112 : 16)),
      },
      platform: {
        os: process.platform,
        glassNative: false,
        activeWindowTracking: foreground.available,
        nativeBackdrop: island?.qvMaterial === "acrylic",
        capsuleBackdrop: capsule?.qvMaterial === "acrylic",
        settingsBackdrop: preferences?.qvMaterial === "mica",
      },
      warning: store.error,
    };
  }
  function publish() {
    if (publishTimer) return;
    publishTimer = setTimeout(() => {
      publishTimer = null;
      if (!settings) return;
      lastSnapshot = snapshot();
      for (const w of [island, capsule, preferences])
        if (w && !w.isDestroyed())
          w.webContents.send("qv:change", lastSnapshot);
    }, 60);
  }
  function notificationsAndExpansion() {
    const s = snapshot();
    for (const t of s.tasks) {
      const state = displayState(t), attention = attentionKey(t);
      const newAttention = attention && oldAttentionKeys.get(t.id) !== attention;
      const previous = oldTaskStates.get(t.id);
      const justCompleted = completionLedger.observe(t);
      const terminal = ["completed", "failed", "interrupted"].includes(
        t.status,
      );
      if ((previous !== state || newAttention) && !terminal && state !== "unknown")
        island?.showInactive();
      if (
        justCompleted &&
        t.verified !== false &&
        settings.notifications &&
        settings.completionNotifications &&
        Notification.isSupported()
      ) {
        new Notification({
          title: word(
            `${t.provider}: ${t.status}`,
            `${t.provider}：${t.status === "completed" ? "已完成" : t.status === "failed" ? "失败" : "已中断"}`,
          ),
          body: settings.privacy
            ? word("A task has finished.", "一项任务已结束。")
            : String(t.title || word("Agent task", "Agent 任务")).slice(0, 200),
          silent: false,
        }).show();
      }
      if ((previous !== state || newAttention) && settings.autoExpand) {
        if (
          needsAttention(t) ||
          (justCompleted &&
            settings.autoExpandOnComplete) ||
          (!previous && !terminal)
        ) {
          setExpanded(true, needsAttention(t) ? "waiting" : state);
          if (collapseTimer) clearTimeout(collapseTimer);
          const delay = terminal
            ? settings.compactDelaySeconds
            : settings.collapseDelaySeconds;
          if (!needsAttention(t) && delay > 0)
            collapseTimer = setTimeout(() => {
              if (
                !pinned &&
                !hovered &&
                !snapshot().tasks.some(
                  needsAttention,
                )
              )
                setExpanded(false);
            }, delay * 1000);
        }
      }
      oldTaskStates.set(t.id, state);
      oldAttentionKeys.set(t.id, attention);
    }
    if (oldTaskStates.size > 1024) {
      const ids = new Set(s.tasks.map((t) => t.id));
      oldTaskStates = new Map([...oldTaskStates].filter(([k]) => ids.has(k)));
      oldAttentionKeys = new Map([...oldAttentionKeys].filter(([k]) => ids.has(k)));
    }
    for (const [provider, q] of Object.entries(s.quotas)) {
      if (!settings.notifications || !settings.lowQuotaNotifications || !q)
        continue;
      for (const w of q.windows || []) {
        const key = `${provider}:${w.name}:${w.resetAt}`;
        if (
          Number.isFinite(w.usedPercent) &&
          w.usedPercent >= 80 &&
          !notifyQuota.has(key) &&
          Notification.isSupported()
        ) {
          notifyQuota.set(key, Date.now());
          new Notification({
            title: word("Quota running low", "额度即将用尽"),
            body: `${provider} · ${w.name}: ${Math.max(0, 100 - w.usedPercent).toFixed(0)}% ${word("remaining", "剩余")}`,
          }).show();
        }
      }
    }
    if (notifyQuota.size > 100)
      notifyQuota = new Map([...notifyQuota].slice(-50));
    publish();
  }
  function bindService(s) {
    s?.on?.("change", notificationsAndExpansion);
    s?.on?.("error", () => publish());
  }
  let serviceOperation = Promise.resolve();
  function createServices(codexOnly = false) {
    serviceOperation = serviceOperation
      .catch(() => {})
      .then(() => createServicesNow(codexOnly));
    return serviceOperation;
  }
  async function createServicesNow(codexOnly = false) {
    const rev = ++backendRevision;
    await codex?.stop?.();
    if (!codexOnly) await antigravity?.stop?.();
    if (!codexOnly) await workbuddy?.stop?.();
    if (!codexOnly) await trae?.stop?.();
    if (!codexOnly) await doubao?.stop?.();
    if (!codexOnly) await grok?.stop?.();
    if (!codexOnly) await integrations?.stop?.();
    if (rev !== backendRevision) return;
    const proxyURL = await quotaProxy.start(
      settings.providers.codex ? settings.proxy : { mode: "direct" },
    );
    if (rev !== backendRevision) return;
    codex = new CodexService({
      env: proxyEnvironment(process.env, proxyURL),
      dataDir: app.getPath("userData"),
      hookExecutable: app.isPackaged
        ? require("./core/helper-runtime.cjs").materializeHelper(
            process.resourcesPath,
            app.getPath("userData"),
          )
        : process.execPath,
      packaged: app.isPackaged,
      electronMainPath: app.isPackaged
        ? undefined
        : path.join(__dirname, "main.cjs"),
      activityHooks: settings.codexActivityHooks,
      hookScope: settings.codexHookScope,
      home: settings.codexHome || undefined,
      executable: settings.codexPath || undefined,
      pollInterval: 1500,
      externalQuotaRefresh: true,
      version: app.getVersion(),
      enabled: settings.providers.codex,
    });
    if (!codexOnly)
      antigravity = new AntigravityService({
        env: proxyEnvironment(process.env, proxyURL),
        enabled: settings.providers.antigravity !== false,
      });
    if (!codexOnly)
      workbuddy = new LocalProviderService("workbuddy", {
        enabled: settings.providers.workbuddy !== false,
      });
    if (!codexOnly)
      trae = new LocalProviderService("trae", {
        enabled: settings.providers.trae !== false,
      });
    if (!codexOnly)
      doubao = new LocalProviderService("doubao", {
        enabled: settings.providers.doubao !== false,
      });
    if (!codexOnly)
      grok = new GrokService({
        enabled: settings.providers.grok !== false,
      });
    if (!codexOnly)
      integrations = new IntegrationService({
        dataDir: app.getPath("userData"),
        settings,
        executable: app.isPackaged
          ? require("./core/helper-runtime.cjs").materializeHelper(
              process.resourcesPath,
              app.getPath("userData"),
            )
          : process.execPath,
        hookPath: path.join(__dirname, "core", "hook.cjs"),
        packaged: app.isPackaged,
        electronMainPath: app.isPackaged
          ? undefined
          : path.join(__dirname, "main.cjs"),
        claudeHome: settings.claudeHome || undefined,
      });
    bindService(codex);
    if (!codexOnly) bindService(antigravity);
    if (!codexOnly) bindService(workbuddy);
    if (!codexOnly) bindService(trae);
    if (!codexOnly) bindService(doubao);
    if (!codexOnly) bindService(grok);
    if (!codexOnly) bindService(integrations);
    if (settings.providers.codex) await codex.start();
    if (!codexOnly && settings.providers.antigravity !== false) await antigravity.start();
    if (!codexOnly && settings.providers.workbuddy !== false) await workbuddy.start();
    if (!codexOnly && settings.providers.trae !== false) await trae.start();
    if (!codexOnly && settings.providers.doubao !== false) await doubao.start();
    if (!codexOnly && settings.providers.grok !== false) await grok.start();
    if (!codexOnly) await integrations.start();
    publish();
  }
  async function refresh() {
    const results = await Promise.allSettled([
      settings.providers.codex ? codex?.refresh?.() : null,
      settings.providers.antigravity !== false ? antigravity?.refresh?.() : null,
      settings.providers.workbuddy !== false ? workbuddy?.refresh?.() : null,
      settings.providers.trae !== false ? trae?.refresh?.() : null,
      settings.providers.doubao !== false ? doubao?.refresh?.() : null,
      settings.providers.grok !== false ? grok?.refresh?.() : null,
      integrations?.refresh?.(),
    ]);
    publish();
    return {
      ok: results.every((r) => r.status === "fulfilled"),
      errors: results
        .filter((r) => r.status === "rejected")
        .map((r) => String(r.reason?.message || r.reason).slice(0, 300)),
    };
  }
  function configureTimers() {
    clearInterval(refreshTimer);
    refreshTimer = setInterval(
      () => refresh().catch(() => {}),
      settings.refreshSeconds * 1000,
    );
    clearInterval(pointerTimer);
    if (settings.display === "cursor" && !SMOKE) {
      let previousDisplay = display().id;
      pointerTimer = setInterval(() => {
        const nextDisplay = display().id;
        if (nextDisplay !== previousDisplay) {
          previousDisplay = nextDisplay;
          reposition();
        }
      }, 1500);
    }
    clearInterval(updateTimer);
    if (settings.autoCheckUpdates) {
      updateTimer = setInterval(
        () => checkUpdates().catch(() => {}),
        24 * 60 * 60 * 1000,
      );
    }
    if (settings.display === "active" && !SMOKE) foreground.start();
    else foreground.stop();
  }
  let settingsOperation = Promise.resolve();
  function applySettings(patch) {
    settingsOperation = settingsOperation
      .catch(() => {})
      .then(() => applySettingsNow(patch));
    return settingsOperation;
  }
  async function applySettingsNow(patch) {
    const before = settings;
    const candidate = cleanSettings({
      ...settings,
      ...patch,
      proxy: { ...settings.proxy, ...patch?.proxy },
    });
    if (candidate.proxy.mode === "manual" && !candidate.proxy.url)
      throw Error(
        "A valid HTTP(S) or SOCKS proxy URL without credentials is required.",
      );
    settings = store.update(patch);
    if (before.startAtLogin !== settings.startAtLogin)
      app.setLoginItemSettings({
        openAtLogin: settings.startAtLogin,
        path: process.env.PORTABLE_EXECUTABLE_FILE || process.execPath,
        args: app.isPackaged ? [] : [path.join(__dirname, "main.cjs")],
      });
    if (integrations) integrations.settings = settings;
    if (settings.proxy.mode === "manual" && !settings.proxy.url)
      throw Error("A proxy URL is required for manual proxy mode.");
    await session.defaultSession.setProxy(
      settings.proxy.mode === "manual"
        ? { mode: "fixed_servers", proxyRules: settings.proxy.url }
        : { mode: settings.proxy.mode === "direct" ? "direct" : "system" },
    );
    material();
    if (capsule) {
      if (settings.showCapsule && !SMOKE) capsule.showInactive();
      else capsule.hide();
    }
    configureTimers();
    reposition();
    if (
      ["codexHome", "codexPath"].some((k) => before[k] !== settings[k]) ||
      JSON.stringify(before.proxy) !== JSON.stringify(settings.proxy)
    )
      await createServices(true);
    if (before.claudeHome !== settings.claudeHome)
      await integrations?.refresh?.();
    publish();
    return settings;
  }
  function openSettings() {
    if (preferences && !preferences.isDestroyed()) {
      preferences.show();
      preferences.focus();
      return;
    }
    preferences = createWindow("settings", 920, 690);
    material();
    preferences.on("close", (event) => {
      if (!quitting) {
        event.preventDefault();
        preferences.hide();
      }
    });
    preferences.once("ready-to-show", () => {
      if (!SMOKE) preferences.show();
    });
  }
  function buildTray() {
    let icon = nativeImage.createFromPath(
      path.join(ROOT, "dist", "assets", "tray.png"),
    );
    if (icon.isEmpty())
      icon = nativeImage.createFromPath(
        path.join(ROOT, "dist", "assets", "icon.png"),
      );
    tray = new Tray(icon.resize({ width: 20, height: 20 }));
    tray.setToolTip("喵坞");
    tray.setContextMenu(
      Menu.buildFromTemplate([
        {
          label: word("Show 喵坞", "显示喵坞"),
          click: () => {
            island.showInactive();
            setExpanded(true, "tray");
          },
        },
        { label: word("Refresh usage", "刷新用量"), click: () => refresh() },
        { label: word("Settings", "设置"), click: openSettings },
        { type: "separator" },
        {
          label: word("Check for updates", "检查更新"),
          click: () => checkUpdates().then(openSettings),
        },
        { label: word("Quit", "退出"), click: () => app.quit() },
      ]),
    );
    tray.on("click", () => {
      island.showInactive();
      setExpanded(!expanded, "tray");
    });
  }
  function trusted(event) {
    const w = BrowserWindow.fromWebContents(event.sender);
    if (
      !w ||
      ![island, capsule, preferences].includes(w) ||
      event.senderFrame !== event.sender.mainFrame
    )
      throw Error("Untrusted IPC sender");
    const u = new URL(event.senderFrame.url);
    if (u.protocol !== "file:") throw Error("Untrusted IPC origin");
    const originPath = path.resolve(fileURLToPath(u));
    const expectedPath = path.resolve(HTML);
    if (
      process.platform === "win32"
        ? originPath.toLowerCase() !== expectedPath.toLowerCase()
        : originPath !== expectedPath
    )
      throw Error("Untrusted IPC document");
  }
  function handle(name, fn) {
    ipcMain.handle("qv:" + name, async (event, ...args) => {
      trusted(event);
      return fn(event, ...args);
    });
  }
  async function checkUpdates() {
    if (windowsUpdater) {
      update = await windowsUpdater.check();
      publish();
      return update;
    }
    if (update.checking) return update;
    update = { ...update, checking: true, error: null };
    publish();
    try {
      const response = await net.fetch(RELEASE_API, {
        headers: {
          Accept: "application/vnd.github+json",
          "User-Agent": "QuotaView-Windows",
        },
        signal: AbortSignal.timeout(15000),
      });
      if (response.status === 404) {
        update = {
          checking: false,
          available: false,
          url: RELEASE_PAGE,
          message: word(
            "No Windows release has been published yet.",
            "尚未发布 Windows 版本。",
          ),
        };
      } else {
        if (!response.ok) throw Error(`GitHub HTTP ${response.status}`);
        const body = await response.json();
        update = selectRelease(body, app.getVersion());
      }
    } catch (e) {
      update = {
        ...update,
        checking: false,
        error: String(e.message).slice(0, 300),
      };
    }
    update = { ...update, checkedAt: Date.now() };
    publish();
    return update;
  }
  function registerIPC() {
    handle("snapshot", () => snapshot());
    handle("inspectCodexHooks", () => codex.inspectHooks());
    handle("dismissTask", (_, request) => {
      const task = snapshot().tasks.find((t) => t.id === request?.id);
      if (!task) throw Error("Task no longer exists");
      dismissed.dismiss(task);
      publish();
      return { ok: true };
    });
    handle("restoreTasks", () => {
      dismissed.restore();
      publish();
      return { ok: true };
    });
    handle("settings", (_, patch) => {
      if (APPROVAL_DEMO) throw Error("模拟审批模式不修改应用设置。");
      if (patch?.providers)
        throw Error("Use Connections to enable or disable an integration.");
      return applySettings(patch);
    });
    handle("refresh", () => refresh());
    handle("configure", async (_, request) => {
      if (APPROVAL_DEMO) throw Error("模拟审批模式不连接真实客户端。");
      const { provider, enabled, options } = request || {};
      if (
        !["antigravity", "workbuddy", "trae", "doubao", "codex", "claude", "grok", "dsh", "kimi"].includes(provider) ||
        typeof enabled !== "boolean"
      )
        throw Error("Invalid connection request");
      const localMap = { antigravity, workbuddy, trae, doubao, grok };
      if (provider in localMap) {
        settings = store.update({ providers: { [provider]: enabled } });
        const svc = localMap[provider];
        if (svc) {
          svc.enabled = enabled;
          if (enabled) await svc.start();
          else await svc.stop();
        }
      } else if (provider === "codex") {
        if (options && typeof options.activityHooks === "boolean") {
          await codex.configure(options);
          settings = store.update({
            codexActivityHooks: options.activityHooks,
            codexHookScope: options.scope || settings.codexHookScope,
          });
        }
        settings = store.update({ providers: { codex: enabled } });
        await createServices(true);
      } else {
        await integrations.configure(provider, enabled, {
          ...(provider === "claude"
            ? { home: settings.claudeHome || undefined }
            : {}),
          ...(provider === "dsh" ? { roots: settings.dshRoots } : {}),
          ...options,
        });
        settings = store.update({ providers: { [provider]: enabled } });
      }
      publish();
      return snapshot();
    });
    handle("respond", async (_, request) => {
      if (
        !request ||
        typeof request.id !== "string" ||
        request.id.length > 512 ||
        !(
          (typeof request.decision === "string" &&
            [
              "allow",
              "deny",
              "accept",
              "acceptAlways",
              "acceptForSession",
              "decline",
              "cancel",
            ].includes(request.decision)) ||
          (request.decision &&
            typeof request.decision === "object" &&
            !Array.isArray(request.decision))
        ) ||
        JSON.stringify(request).length > 262144
      )
        throw Error("Invalid approval response");
      const s = snapshot();
      const task = s.tasks.find((t) => t.approval?.id === request.id);
      if (!task?.approval?.canRespond)
        throw Error("This request must be answered in the original client.");
      const service = task.provider === "codex" ? codex : integrations;
      const result = await service.respond(request.id, request.decision);
      publish();
      return result;
    });
    handle("openSettings", () => openSettings());
    handle("resize", (_, r) => {
      if (typeof r?.expanded !== "boolean") throw Error("Invalid resize");
      if (typeof r.pinned === "boolean") {
        pinned = r.pinned;
        if (pinned) clearTimeout(collapseTimer);
      }
      if (typeof r.hovered === "boolean") hovered = r.hovered;
      if (typeof r.catPaused === "boolean") catPaused = r.catPaused;
      if (r.resetPosition === true) {
        catOffsetX = 0;
        catOffsetY = 0;
        reposition(undefined, true);
      }
      if (
        r.dragDelta &&
        Number.isFinite(r.dragDelta.dx) &&
        Number.isFinite(r.dragDelta.dy)
      ) {
        const d = display();
        const b = d.bounds || d.workArea;
        const curW = (expanded ? settings.islandWidth : 270) + CAT_STAGE_EXTRA;
        const curH = boundsTarget?.height || (expanded ? 570 : 64);
        const maxOffX = Math.max(0, Math.floor((b.width - Math.min(curW, b.width)) / 2) - 8);
        const maxOffY = Math.max(0, b.height - curH - 16);
        catOffsetX = Math.max(-maxOffX, Math.min(maxOffX, catOffsetX + r.dragDelta.dx));
        catOffsetY = Math.max(0, Math.min(maxOffY, catOffsetY + r.dragDelta.dy));
        reposition(undefined, true);
        return { expanded };
      }
      if (expanded !== r.expanded) setExpanded(r.expanded);
      updateCatPatrolState();
      if (Number.isFinite(r.height))
        reposition(
          Number.isFinite(r.height)
            ? Math.max(64, Math.min(r.height, 900))
            : undefined,
        );
      publish();
      return { expanded };
    });
    handle("region", (event, r) => {
      const win = BrowserWindow.fromWebContents(event.sender);
      if (![island, capsule].includes(win))
        throw Error("This window has no overlay region");
      if (process.platform !== "win32") return { supported: false };
      try {
        win.setShape(roundedRegion(r, win.getBounds()));
        win.qvRegion = true;
      } catch {
        win.qvRegion = false;
      }
      const before = win.qvMaterial;
      material();
      if (before !== win.qvMaterial) publish();
      return { supported: win.qvRegion, material: win.qvMaterial };
    });
    handle("external", (_, url) => shell.openExternal(safeExternal(url)));
    handle("path", async (_, p) => {
      if (typeof p !== "string" || p.length > 4096 || p.includes("\0"))
        throw Error("Invalid path");
      const stat = await fs.promises.stat(p);
      if (stat.isDirectory()) return shell.openPath(p);
      shell.showItemInFolder(p);
      return "";
    });
    handle("updates", () => checkUpdates());
    handle("downloadUpdate", async () => {
      if (!windowsUpdater) throw Error("Use the WebView2 edition to install updates.");
      update = await windowsUpdater.download(); publish(); return update;
    });
    handle("cancelUpdate", async () => {
      update = await windowsUpdater.cancel(); publish(); return update;
    });
    handle("installUpdate", async () => {
      update = await windowsUpdater.install(); publish();
      if (update.phase === "restart") setTimeout(() => app.quit(), 300);
      return update;
    });
    handle("quit", () => app.quit());
    handle("minimize", (event) =>
      BrowserWindow.fromWebContents(event.sender)?.minimize(),
    );
    handle("maximize", (event) => {
      const win = BrowserWindow.fromWebContents(event.sender);
      if (win === preferences) {
        if (win.isMaximized()) win.unmaximize();
        else win.maximize();
      }
    });
    handle("showWindow", (_, name) => {
      if (name === "close-settings") preferences?.hide();
      else if (name === "settings") openSettings();
      else if (name === "island") {
        island.showInactive();
        setExpanded(true, "requested");
      } else if (name === "capsule") capsule.showInactive();
    });
    handle("directory", async (event) => {
      const result = await dialog.showOpenDialog(
        BrowserWindow.fromWebContents(event.sender),
        {
          properties: ["openDirectory"],
          title: word("Select agent data directory", "选择 Agent 数据目录"),
        },
      );
      return result.canceled ? null : result.filePaths[0];
    });
    handle("diagnostics", async (event) => {
      const result = await dialog.showSaveDialog(
        BrowserWindow.fromWebContents(event.sender),
        {
          defaultPath: "quotaview-diagnostics.json",
          filters: [{ name: "JSON", extensions: ["json"] }],
        },
      );
      if (result.canceled) return null;
      const s = snapshot();
      const data = {
        version: s.version,
        platform: process.platform,
        osRelease: os.release(),
        arch: process.arch,
        providers: Object.fromEntries(
          Object.entries(s.providers).map(([k, v]) => [
            k,
            {
              enabled: v.enabled,
              connected: v.connected,
              lastEventAt: v.lastEventAt,
            },
          ]),
        ),
        taskCount: s.tasks.length,
        statusCounts: s.tasks.reduce(
          (r, t) => ((r[t.status] = (r[t.status] || 0) + 1), r),
          {},
        ),
        displayCount: s.displays.length,
        settings: {
          language: settings.language,
          theme: settings.theme,
          material: settings.material,
        },
        generatedAt: new Date().toISOString(),
        privacy:
          "No task content, credentials, account identifiers, local paths, raw session IDs, or request payloads are included.",
      };
      await fs.promises.writeFile(
        result.filePath,
        JSON.stringify(data, null, 2),
      );
      return result.filePath;
    });
  }
  foreground.on("unavailable", () => {
    activeDisplayId = undefined;
    reposition();
    publish();
  });
  foreground.on("rect", (rect) => {
    const bounds = {
      x: rect.x,
      y: rect.y,
      width: rect.width,
      height: rect.height,
    };
    const dipBounds =
      process.platform === "win32"
        ? screen.screenToDipRect(null, bounds)
        : bounds;
    const d = screen.getDisplayMatching(dipBounds);
    if (activeDisplayId !== d.id) {
      activeDisplayId = d.id;
      reposition();
    }
  });
  app.on("cat-pet-toggle-pause", () => {
    catPaused = !catPaused;
    updateCatPatrolState();
    syncNativePet();
    publish();
  });
  app.on("second-instance", () => {
    if (island) {
      island.showInactive();
      setExpanded(true, "second-instance");
    }
  });
  app.on("window-all-closed", () => {});
  app.on("before-quit", () => {
    quitting = true;
    clearInterval(refreshTimer);
    clearInterval(pointerTimer);
    clearInterval(updateTimer);
    clearInterval(catTimer);
    clearTimeout(collapseTimer);
    clearTimeout(hideTimer);
    foreground.stop();
    void quotaProxy.stop();
    codex?.stop?.();
    antigravity?.stop?.();
    workbuddy?.stop?.();
    trae?.stop?.();
    doubao?.stop?.();
    grok?.stop?.();
    integrations?.stop?.();
    tray?.destroy();
  });
  app
    .whenReady()
    .then(async () => {
      store = new SettingsStore(app.getPath("userData"));
      dismissed = new DismissedTasks(app.getPath("userData"));
      settings = store.load();
      if (APPROVAL_DEMO) settings = { ...cleanSettings({language:"zh",showCapsule:false,autoExpand:true,providers:{codex:false,claude:false,dsh:false,kimi:false}}), notifications:false };
      foreground.executable = app.isPackaged
        ? require("./core/helper-runtime.cjs").materializeHelper(
            process.resourcesPath,
            app.getPath("userData"),
          )
        : path.join(ROOT, "dist/helper/quotaview-hook.exe");
      await session.defaultSession.setProxy(
        settings.proxy.mode === "manual" && settings.proxy.url
          ? { mode: "fixed_servers", proxyRules: settings.proxy.url }
          : { mode: settings.proxy.mode === "direct" ? "direct" : "system" },
      );
      session.defaultSession.setPermissionRequestHandler(
        (_wc, _permission, callback) => callback(false),
      );
      session.defaultSession.setPermissionCheckHandler(() => false);
      session.defaultSession.webRequest.onBeforeRequest(
        { urls: ["http://*/*", "https://*/*"] },
        (details, callback) => {
          if (details.webContentsId) callback({ cancel: true });
          else callback({});
        },
      );
      island = createWindow("island", 270 + CAT_STAGE_EXTRA, 66);
      capsule = createWindow("capsule", 360, 76);
      if (!SMOKE && !APPROVAL_DEMO) {
        try {
          app.setLoginItemSettings({
            openAtLogin: settings.startAtLogin !== false,
            path: process.env.PORTABLE_EXECUTABLE_FILE || process.execPath,
            args: app.isPackaged ? [] : [path.join(__dirname, "main.cjs")],
          });
        } catch {}
      }
      if (!settings.showCapsule)
        capsule.once("ready-to-show", () => capsule.hide());
      registerIPC();
      material();
      reposition();
      nativeTheme.on("updated", () => {
        material();
        publish();
      });
      screen.on("display-added", () => {
        reposition();
        publish();
      });
      screen.on("display-removed", () => {
        reposition();
        publish();
      });
      screen.on("display-metrics-changed", () => {
        reposition();
        publish();
      });
      if (APPROVAL_DEMO) {
        await Promise.all(windowLoads.values());
        const demo = require("../tests/approval-demo.cjs");
        const scenario = await demo.create({ root: approvalRoot, executable: foreground.executable, settings });
        integrations = scenario.service;
        codex = scenario.codexFixture.service;
        bindService(integrations); bindService(codex);
        app.on("before-quit", () => scenario.stop());
        expanded = true; pinned = true;
        buildTray(); publish();
        island.showInactive(); capsule.hide();
        if (APPROVAL_TEST) {
          const report = await demo.verify({island, scenario, folder: approvalReport ? path.dirname(approvalReport) : approvalRoot});
          if (approvalReport) fs.writeFileSync(approvalReport, JSON.stringify(report, null, 2));
          scenario.stop();
          app.exit(report.ok ? 0 : 1);
        } else await demo.present({island, scenario, root: approvalRoot});
        return;
      }
      if (SMOKE) {
        preferences = createWindow("settings", 920, 690);
        await Promise.race([
          Promise.all(windowLoads.values()),
          new Promise((_, reject) =>
            setTimeout(
              () => reject(Error("Renderer startup timed out")),
              20000,
            ).unref(),
          ),
        ]);
        const bridge = await island.webContents.executeJavaScript(
          "window.quotaView.snapshot().then(s => ({version:s.version,taskCount:s.tasks.length,hasSettings:!!s.settings}))",
        );
        if (!bridge.hasSettings || bridge.taskCount !== 0)
          throw Error("Smoke preload bridge failed");
        for (const win of [island, capsule, preferences]) {
          win.showInactive();
          const mounted = await win.webContents.executeJavaScript(
            "new Promise(resolve=>{let n=0;const check=()=>{if(document.querySelector('.fatal-error'))resolve(false);else if(document.getElementById('root')?.childElementCount)resolve(true);else if(++n>=30)resolve(false);else setTimeout(check,100);};check();})",
          );
          if (!mounted) throw Error("Renderer root did not mount");
        }
        if (rendererErrors.length) throw Error(rendererErrors.join("; "));
        const effects = await island.webContents.executeJavaScript(
          "window.QVEffects.selfTest()",
        );
        const ui = await require("../tests/renderer-qa.cjs")({
          island,
          capsule,
          preferences,
          folder: smokeReport ? path.dirname(smokeReport) : null,
        });
        const topAligned = island.getBounds().y === display().bounds.y;
        if (!topAligned) throw Error("Island is not aligned to screen top");
        const evidence = {
          topAligned,
          windowBackgrounds: [island, capsule].map((win) =>
            win.getBackgroundColor(),
          ),
          effects,
          ui,
          windowRegions: [island, capsule].map((win) => !!win.qvRegion),
          backdrops: [island, capsule, preferences].map(
            (win) => win.qvMaterial || "none",
          ),
          ok: true,
          version: app.getVersion(),
          platform: process.platform,
          arch: process.arch,
          packaged: app.isPackaged,
          rendererLoaded: true,
          views: [...windowLoads.keys()],
          preloadBridge: true,
          reactMounted: true,
          rendererErrors: [],
          contextIsolation:
            island.webContents.getLastWebPreferences().contextIsolation,
          nodeIntegration:
            island.webContents.getLastWebPreferences().nodeIntegration,
        };
        if (smokeReport)
          fs.writeFileSync(smokeReport, JSON.stringify(evidence, null, 2));
        console.log(JSON.stringify(evidence));
        app.exit(0);
        return;
      }
      buildTray();
      await createServices();
      configureTimers();
      startCatPatrolTimer();
      syncNativePet();
      if (windowsUpdater && !SMOKE && !APPROVAL_DEMO) {
        update = await windowsUpdater.status();
        publish();
      }
      if (settings.autoCheckUpdates) checkUpdates();
      publish();
    })
    .catch((error) => {
      console.error(error);
      if (APPROVAL_TEST && approvalReport) fs.writeFileSync(approvalReport, JSON.stringify({ok:false,error:String(error.message)}));
      if (SMOKE && smokeReport)
        fs.writeFileSync(
          smokeReport,
          JSON.stringify({ ok: false, error: String(error.message) }),
        );
      if (!SMOKE)
        dialog.showErrorBox("QuotaView Windows", String(error.message));
      app.exit(1);
    });
}
