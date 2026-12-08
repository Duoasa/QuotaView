import { React } from "./react.js";
import { MarioMiniScreen } from "./mario-screen.js";
import {
  useApp,
  isFiniteNumber,
  formatNumber,
  formatCurrency,
  remainingQuota,
  formatCountdown,
  quotaWindows,
  taskLabel,
  creditValue,
  filterDays,
  dayKey,
  sumKnown,
  ProviderIcon,
  PROVIDER_LABELS,
  Notice,
} from "./common.js";
const h = React.createElement;

// Missing dates stay unknown. Account totals and local cost records are never added together.
export function calendarDays(records, count, now) {
  const byDate = new Map(
    (Array.isArray(records) ? records : []).map((day) => [day.date, day]),
  );
  return Array.from({ length: count }, (_, index) => {
    const date = new Date(now);
    date.setDate(date.getDate() - count + 1 + index);
    const key = dayKey(date);
    return byDate.get(key) || { date: key, total: null, cost: null };
  });
}

function QuotaCard({ item, stale }) {
  const { t, now, snapshot } = useApp();
  const value = remainingQuota(item),
    privacy = snapshot.settings.privacy;
  const reset = isFiniteNumber(item.resetAt)
    ? t(
        formatCountdown(item.resetAt, now, t) + "重置",
        "Resets in " + formatCountdown(item.resetAt, now, t),
      )
    : "—";
  return h(
    "article",
    { className: "data-card quota-card " + (stale ? "stale-data" : "") },
    h(
      "div",
      { className: "card-title-line" },
      h("span", null, taskLabel(item, t)),
      h(
        "span",
        {
          title: privacy
            ? ""
            : isFiniteNumber(item.resetAt)
              ? new Date(item.resetAt).toLocaleString()
              : "",
        },
        privacy ? "—" : reset,
      ),
    ),
    h(
      "div",
      { className: "quota-value" },
      h(
        "strong",
        null,
        privacy ? "•••" : value === null ? "—" : Math.round(value) + "%",
      ),
      h(
        "span",
        null,
        privacy
          ? ""
          : value === null
            ? t("额度未知", "Unavailable")
            : t(
                "已使用 " + Math.round(100 - value) + "%",
                "Used " + Math.round(100 - value) + "%",
              ),
      ),
    ),
    h(
      "div",
      {
        className: "quota-bar",
        role: "progressbar",
        "aria-label": t("剩余额度", "Remaining quota"),
        "aria-valuemin": 0,
        "aria-valuemax": 100,
        "aria-valuenow": privacy || value === null ? undefined : value,
      },
      h("span", {
        className: value <= 10 ? "danger" : value <= 30 ? "warning" : "",
        style: { width: (privacy || value === null ? 0 : value) + "%" },
      }),
    ),
  );
}

function CostCard({ days, currency = "USD" }) {
  const { t, locale, now, snapshot } = useApp();
  const visible = calendarDays(days, 30, now),
    available = filterDays(days, 30, now),
    latest = available.at(-1);
  const maximum = Math.max(
    1,
    ...visible.map((day) => (isFiniteNumber(day.cost) ? day.cost : 0)),
  );
  const money = (value) =>
    snapshot.settings.privacy ? "•••" : formatCurrency(value, locale, currency);
  return h(
    "section",
    { className: "data-card cost-bento" },
    h(
      "div",
      { className: "cost-total" },
      h("span", null, t("成本估算", "Cost estimate")),
      h("strong", null, money(sumKnown(available, "cost"))),
      h("small", null, t("最近 30 天", "Last 30 days")),
    ),
    h(
      "div",
      {
        className: "cost-bars",
        "aria-label": t("每日估算成本", "Daily estimated cost"),
      },
      ...visible.map((day) =>
        h(
          "div",
          {
            key: day.date,
            className: "cost-bar-slot",
            title: snapshot.settings.privacy
              ? ""
              : day.date + " · " + formatCurrency(day.cost, locale, currency),
          },
          h("i", {
            className: isFiniteNumber(day.cost) ? "" : "missing",
            style: {
              height: snapshot.settings.privacy
                ? "0%"
                : isFiniteNumber(day.cost)
                  ? Math.max(2, (day.cost / maximum) * 100) + "%"
                  : "2px",
            },
          }),
        ),
      ),
    ),
    h(
      "div",
      { className: "cost-latest", title: latest?.date },
      h("span", null, t("最近一天", "Latest day")),
      h("strong", null, money(latest?.cost)),
      h("small", null, t("估算值 · 非账单", "Estimate · not a bill")),
    ),
  );
}

function Activity({ days, lifetimeTokens }) {
  const { t, locale, now, snapshot } = useApp();
  const [mode, setMode] = React.useState("daily"),
    [selected, setSelected] = React.useState(null);
  const scrollRef = React.useRef(null);
  React.useLayoutEffect(() => {
    const el = scrollRef.current;
    if (!el) return;
    el.scrollLeft = el.scrollWidth;
    const raf = requestAnimationFrame(() => {
      if (scrollRef.current) {
        scrollRef.current.scrollLeft = scrollRef.current.scrollWidth;
      }
    });
    return () => cancelAnimationFrame(raf);
  }, [mode, days.length, snapshot.settings.islandWidth]);
  const today = new Date(now);
  today.setUTCHours(0, 0, 0, 0);
  const start = new Date(today);
  start.setUTCDate(start.getUTCDate() - start.getUTCDay() - 364);
  const values = new Map(days.map((d) => [d.date, d.total]));
  const daily = Array.from({ length: 371 }, (_, i) => {
    const date = new Date(+start + i * 86400000);
    const key = date.toISOString().slice(0, 10);
    return { date: key, total: values.get(key) ?? null, future: date > today };
  });
  const windowTotal = daily.reduce(
    (s, d) => s + (d.future ? 0 : d.total || 0),
    0,
  );
  let running = isFiniteNumber(lifetimeTokens)
    ? Math.max(0, lifetimeTokens - windowTotal)
    : days
        .filter((d) => d.date < daily[0].date)
        .reduce((s, d) => s + (d.total || 0), 0);
  let hasData = running > 0;
  const weeks = Array.from({ length: 53 }, (_, i) => {
    const week = daily.slice(i * 7, i * 7 + 7),
      known = week.filter((d) => !d.future && isFiniteNumber(d.total));
    const total = known.reduce((s, d) => s + d.total, 0);
    if (known.length) hasData = true;
    running += total;
    return {
      date: week[0].date,
      total:
        mode === "weekly"
          ? known.length
            ? total
            : null
          : hasData
            ? running
            : null,
    };
  });
  const data = mode === "daily" ? daily : weeks;
  const maximum = Math.max(
    1,
    ...data.map((d) => (d.future ? 0 : d.total || 0)),
  );
  const months = [];
  for (let col = 0; col < 53; col++) {
    const date = daily[col * 7].date;
    if (!col || date.slice(0, 7) !== daily[(col - 1) * 7].date.slice(0, 7)) {
      if (months.length && col - months.at(-1).col < 3) months.pop();
      months.push({ col, date });
    }
  }
  const describe = (d) =>
    d.date + " · " + formatNumber(d.total, locale) + " tokens";
  return h(
    "section",
    { className: "data-card activity-bento" },
    h(
      "div",
      { className: "card-title-line" },
      h("span", null, t("Token 活动", "Token activity")),
      selected &&
        h("span", { className: "activity-selection" }, describe(selected)),
      h(
        "div",
        {
          className: "activity-mode",
          role: "group",
          "aria-label": t("活动范围", "Activity mode"),
        },
        ...["daily", "weekly", "cumulative"].map((v, i) =>
          h(
            "button",
            {
              key: v,
              "aria-pressed": mode === v,
              className: mode === v ? "selected" : "",
              onClick: () => {
                setMode(v);
                setSelected(null);
              },
            },
            t(["每天", "每周", "累计总量"][i], ["Daily", "Weekly", "Total"][i]),
          ),
        ),
      ),
    ),
    snapshot.settings.privacy
      ? h("p", { className: "muted" }, t("数据已隐藏", "Data hidden"))
      : h(
          "div",
          { ref: scrollRef, className: "activity-scroll" },
          h(
            "div",
            { className: "activity-plot" },
            h(
              "div",
              { className: "activity-grid mode-" + mode },
              ...Array.from({ length: 371 }, (_, i) => {
                const col = Math.floor(i / 7),
                  row = i % 7,
                  d = mode === "daily" ? daily[i] : weeks[col];
                const filled =
                  d.total > 0 &&
                  row >= 7 - Math.max(1, Math.ceil((d.total / maximum) * 7));
                const level = !d.total ? 0 : d.total / maximum;
                const color =
                  mode !== "daily"
                    ? filled
                      ? "#39d353"
                      : "#21262d"
                    : !level
                      ? "#21262d"
                      : level < 0.25
                        ? "#0e4429"
                        : level < 0.5
                          ? "#006d32"
                          : level < 0.75
                            ? "#26a641"
                            : "#39d353";
                return h("button", {
                  key: i,
                  className:
                    "activity-cell" +
                    (mode === "daily" && selected?.date === d.date
                      ? " selected"
                      : ""),
                  disabled: !!d.future,
                  style: {
                    background: color,
                    visibility: d.future ? "hidden" : "visible",
                  },
                  title: describe(d),
                  "aria-label": describe(d),
                  onClick: () => setSelected(d),
                });
              }),
            ),
            h(
              "div",
              { className: "activity-months" },
              ...months.map((m) =>
                h(
                  "span",
                  { key: m.date, style: { left: (m.col / 53) * 100 + "%" } },
                  new Date(m.date + "T12:00:00Z").toLocaleDateString(locale, {
                    month: "short",
                    timeZone: "UTC",
                  }),
                ),
              ),
            ),
          ),
        ),
  );
}

function aggregateAllUsage(usageMap) {
  const byDate = new Map();
  let last5hTokens = 0;
  let last7dTokens = 0;
  let sessionCount = 0;
  let lifetimeTokens = 0;
  let totalCost = 0;
  let latestTs = 0;
  let activeSources = 0;
  for (const [key, u] of Object.entries(usageMap || {})) {
    if (!u || key === "all") continue;
    activeSources++;
    const isCny = u.currency === "CNY" || ["workbuddy", "trae", "doubao", "dsh", "kimi"].includes(key);
    const toUsd = isCny ? 1 / 7.2 : 1;
    const days = Array.isArray(u.days) ? u.days : [];
    for (const d of days) {
      if (!d?.date) continue;
      const cur = byDate.get(d.date) || { date: d.date, total: 0, cost: 0 };
      if (isFiniteNumber(d.total)) cur.total += d.total;
      if (isFiniteNumber(d.cost)) cur.cost += d.cost * toUsd;
      byDate.set(d.date, cur);
    }
    if (isFiniteNumber(u.summary?.last5hTokens)) last5hTokens += u.summary.last5hTokens;
    if (isFiniteNumber(u.summary?.last7dTokens)) last7dTokens += u.summary.last7dTokens;
    if (isFiniteNumber(u.summary?.sessionCount)) sessionCount += u.summary.sessionCount;
    if (isFiniteNumber(u.summary?.lifetimeTokens)) lifetimeTokens += u.summary.lifetimeTokens;
    else lifetimeTokens += days.reduce((s, d) => s + (isFiniteNumber(d.total) ? d.total : 0), 0);
    if (isFiniteNumber(u.summary?.totalCost)) totalCost += u.summary.totalCost * toUsd;
    else totalCost += days.reduce((s, d) => s + (isFiniteNumber(d.cost) ? d.cost * toUsd : 0), 0);
    if (isFiniteNumber(u.updatedAt) && u.updatedAt > latestTs) latestTs = u.updatedAt;
  }
  const days = [...byDate.values()].sort((a, b) => a.date.localeCompare(b.date));
  return {
    provider: "all",
    days,
    summary: {
      lifetimeTokens,
      last5hTokens,
      last7dTokens,
      sessionCount,
      activeDays: days.length,
      totalCost,
      primaryModel: `${activeSources} 个平台已接入`,
    },
    updatedAt: latestTs || Date.now(),
  };
}

export function UsageDashboard() {
  const { snapshot, t, locale, now } = useApp();
  const settings = snapshot.settings;
  const enabledProviders = [
    "antigravity",
    "workbuddy",
    "trae",
    "doubao",
    "codex",
    "claude",
    "grok",
    "dsh",
    "kimi",
  ].filter((key) => settings.providers?.[key] === true);
  const providers =
    enabledProviders.length > 1
      ? [...enabledProviders, "all"]
      : enabledProviders.length === 1
        ? enabledProviders
        : ["antigravity"];
  const [provider, setProvider] = React.useState(providers[0]);
  React.useEffect(() => {
    if (!providers.includes(provider)) {
      setProvider(providers[0]);
    }
  }, [providers.join(","), provider]);
  const allUsage = React.useMemo(() => {
    const filtered = {};
    for (const key of enabledProviders) {
      if (snapshot.usage?.[key]) filtered[key] = snapshot.usage[key];
    }
    return aggregateAllUsage(filtered);
  }, [snapshot.usage, enabledProviders.join(",")]);
  const quota = provider === "all" ? null : snapshot.quotas[provider],
    usage = provider === "all" ? allUsage : snapshot.usage[provider];
  const windows = quotaWindows(quota);
  const localSummary = usage?.summary;
  const useLocalWindowCards =
    !windows.length &&
    isFiniteNumber(localSummary?.last5hTokens) &&
    isFiniteNumber(localSummary?.last7dTokens);
  const cards = windows.length
    ? windows
    : [
        { name: t("5 小时额度", "5-hour quota"), windowMinutes: 300 },
        { name: t("每周额度", "Weekly quota"), windowMinutes: 10080 },
      ];
  const days = filterDays(usage?.days, 36500, now),
    month = filterDays(days, 30, now),
    latest = days.at(-1);
  const lifetime = isFiniteNumber(usage?.summary?.lifetimeTokens);
  const metrics = [
    [t("最近一天 Tokens", "Latest day tokens"), latest?.total, latest?.date],
    [t("30 天 Tokens", "30-day tokens"), sumKnown(month, "total")],
    [
      t("累计 Tokens", "Total tokens"),
      lifetime ? usage.summary.lifetimeTokens : sumKnown(days, "total"),
      lifetime
        ? t("账户累计", "Account lifetime")
        : t("本地记录累计，可能不完整", "Local recorded total, may be partial"),
    ],
  ];
  return h(
    "div",
    { className: "usage-panel usage-dashboard" },
    h(
      "div",
      {
        className: "usage-provider-tabs",
        role: "tablist",
        "aria-label": t("数据来源", "Data provider"),
      },
      ...providers.map((key) =>
        h(
          "button",
          {
            key,
            role: "tab",
            "aria-selected": provider === key,
            className: provider === key ? "selected" : "",
            onClick: () => setProvider(key),
          },
          key !== "all" && h(ProviderIcon, { provider: key, size: 15 }),
          key === "all" ? t("全部汇总", "All") : PROVIDER_LABELS[key],
        ),
      ),
    ),
    quota?.error &&
      h(
        Notice,
        { tone: "warning" },
        t(
          "最新数据获取失败，显示上次快照。",
          "Latest fetch failed; showing the previous snapshot.",
        ),
      ),
    h(
      "div",
      { className: "usage-bento-top" },
      h(
        "div",
        { className: "usage-bento-metrics" },
        h(
          "div",
          { className: "quota-grid" },
          ...(useLocalWindowCards
            ? [
                h(
                  "article",
                  { key: "local-5h", className: "data-card quota-card" },
                  h(
                    "div",
                    { className: "card-title-line" },
                    h("span", null, t("近 5 小时用量", "Last 5h usage")),
                    h("span", null, t("本地实时统计", "Local live")),
                  ),
                  h(
                    "div",
                    { className: "quota-value" },
                    h(
                      "strong",
                      null,
                      settings.privacy
                        ? "•••"
                        : formatNumber(localSummary.last5hTokens, locale, true),
                    ),
                    h("span", null, "tokens"),
                  ),
                  h(
                    "div",
                    { className: "quota-bar" },
                    h("span", {
                      style: {
                        width:
                          (settings.privacy
                            ? 0
                            : localSummary.last5hTokens > 0
                              ? Math.max(
                                  10,
                                  Math.min(
                                    100,
                                    (localSummary.last5hTokens /
                                      Math.max(1, localSummary.last7dTokens)) *
                                      100,
                                  ),
                                )
                              : 0) + "%",
                      },
                    }),
                  ),
                ),
                h(
                  "article",
                  { key: "local-7d", className: "data-card quota-card" },
                  h(
                    "div",
                    { className: "card-title-line" },
                    h("span", null, t("近 7 天用量", "Last 7d usage")),
                    h(
                      "span",
                      null,
                      t(
                        `${localSummary.sessionCount || 0} 个会话`,
                        `${localSummary.sessionCount || 0} sessions`,
                      ),
                    ),
                  ),
                  h(
                    "div",
                    { className: "quota-value" },
                    h(
                      "strong",
                      null,
                      settings.privacy
                        ? "•••"
                        : formatNumber(localSummary.last7dTokens, locale, true),
                    ),
                    h("span", null, "tokens"),
                  ),
                  h(
                    "div",
                    { className: "quota-bar" },
                    h("span", {
                      style: {
                        width:
                          (settings.privacy
                            ? 0
                            : localSummary.last7dTokens > 0
                              ? Math.max(
                                  18,
                                  Math.min(
                                    100,
                                    (localSummary.last7dTokens /
                                      Math.max(1, localSummary.lifetimeTokens)) *
                                      100,
                                  ),
                                )
                              : 0) + "%",
                      },
                    }),
                  ),
                ),
              ]
            : cards.map((item, index) =>
                h(QuotaCard, { key: index, item, stale: !!quota?.error }),
              )),
        ),
        h(
          "div",
          { className: "usage-summary-stats" },
          ...metrics.map(([label, value, title]) =>
            h(
              "article",
              {
                key: label,
                className: "data-card usage-summary-stat",
                title: settings.privacy ? "" : title,
              },
              h("span", null, label),
              h(
                "strong",
                null,
                settings.privacy ? "•••" : formatNumber(value, locale, true),
              ),
            ),
          ),
        ),
      ),
      h(
        "article",
        { className: "data-card account-bento" },
        h("span", { className: "muted" }, t("账户", "Account")),
        h(
          "h3",
          null,
          settings.privacy
            ? "•••"
            : quota?.account?.plan ||
                (useLocalWindowCards ? localSummary.primaryModel || "Local" : "—"),
        ),
        h(
          "p",
          {
            className: "account-email",
            title: settings.privacy ? "" : quota?.account?.email,
          },
          settings.privacy
            ? "•••"
            : quota?.account?.email || PROVIDER_LABELS[provider],
        ),
        h(
          "div",
          { className: "account-stats-inline" },
          h(
            "div",
            { className: "account-balance" },
            h(
              "span",
              null,
              useLocalWindowCards
                ? t("本地会话", "Sessions")
                : t("积分余额", "Credits"),
            ),
            h(
              "strong",
              null,
              settings.privacy
                ? "•••"
                : useLocalWindowCards
                  ? t(
                      `${localSummary.sessionCount || 0} 个`,
                      String(localSummary.sessionCount || 0),
                    )
                  : quota?.credits?.unlimited
                    ? t("无限", "Unlimited")
                    : formatCurrency(creditValue(quota?.credits?.balance), locale),
            ),
          ),
          h(
            "div",
            { className: "account-balance" },
            h(
              "span",
              null,
              useLocalWindowCards
                ? t("活跃天数", "Active days")
                : t("额度重置", "Resets"),
            ),
            h(
              "strong",
              null,
              settings.privacy
                ? "•••"
                : useLocalWindowCards
                  ? t(
                      `${localSummary.activeDays || 0} 天`,
                      `${localSummary.activeDays || 0}d`,
                    )
                  : isFiniteNumber(quota?.credits?.resetCount)
                    ? t(
                        quota.credits.resetCount + "次",
                        String(quota.credits.resetCount),
                      )
                    : "—",
            ),
          ),
        ),
        h(
          "div",
          { className: "account-mario-row" },
          h(MarioMiniScreen, { sceneKey: provider }),
        ),
      ),
    ),
    settings.showCost &&
      h(CostCard, {
        days: usage?.localDays || usage?.days || [],
        currency:
          usage?.currency === "CNY" ||
          ["workbuddy", "trae", "doubao", "dsh", "kimi"].includes(provider)
            ? "CNY"
            : "USD",
      }),
    settings.showActivity &&
      h(Activity, {
        days: usage?.days || [],
        lifetimeTokens: usage?.summary?.lifetimeTokens,
      }),
    !lifetime &&
      h(
        "p",
        { className: "chart-note" },
        t(
          "累计值来自可读取的本地记录，可能不完整。",
          "Totals cover readable local records and may be incomplete.",
        ),
      ),
  );
}
