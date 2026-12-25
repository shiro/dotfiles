// src/tui.tsx
import { createComponent as _$createComponent2 } from "opentui:runtime-module:%40opentui%2Fsolid";
import { homedir as homedir3 } from "node:os";
import { createSignal } from "opentui:runtime-module:solid-js";

// src/parse.ts
class UsageParseError extends Error {
  constructor(message) {
    super(message);
    this.name = "UsageParseError";
  }
}
var WINDOWS = [
  ["five_hour", "5h"],
  ["seven_day", "Week"],
  ["seven_day_opus", "Opus"],
  ["seven_day_sonnet", "Sonnet"]
];
function isObj(v) {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}
var clamp = (n) => Math.min(100, Math.max(0, n));
var num = (v) => typeof v === "number" && Number.isFinite(v) ? v : null;
var str = (v) => typeof v === "string" ? v : null;
function parseDate(v) {
  if (typeof v !== "string" || v === "")
    return null;
  const d = new Date(v);
  return Number.isNaN(d.getTime()) ? null : d;
}
function parseWindows(raw) {
  const out = [];
  for (const [id, label] of WINDOWS) {
    const w = raw[id];
    if (!isObj(w))
      continue;
    const utilization = num(w.utilization);
    if (utilization === null)
      continue;
    out.push({ id, label, utilization: clamp(utilization), resetsAt: parseDate(w.resets_at) });
  }
  return out;
}
function decimalPlaces(v) {
  return typeof v === "number" && Number.isInteger(v) && v >= 0 ? v : null;
}
function parseExtra(v) {
  if (!isObj(v))
    return null;
  return {
    enabled: v.is_enabled === true,
    usedCredits: num(v.used_credits),
    monthlyLimit: num(v.monthly_limit),
    currency: str(v.currency),
    decimalPlaces: decimalPlaces(v.decimal_places)
  };
}
function parseBreakdown(v) {
  if (!isObj(v) || !Array.isArray(v.rows))
    return [];
  const out = [];
  for (const row of v.rows) {
    if (!isObj(row))
      continue;
    const key = str(row.key);
    const label = str(row.display_name);
    const percent = num(row.percent);
    if (key === null || label === null || percent === null)
      continue;
    out.push({ key, label, percent: clamp(percent) });
  }
  return out;
}
function parseUsageResponse(raw, now) {
  if (!isObj(raw))
    throw new UsageParseError("Usage response is not a JSON object");
  return {
    windows: parseWindows(raw),
    extraUsage: parseExtra(raw.extra_usage),
    breakdown: parseBreakdown(raw.seven_day_breakdown),
    fetchedAt: now
  };
}

// src/user-agent.ts
import { execFile } from "node:child_process";
import { homedir } from "node:os";
import { join } from "node:path";
var FALLBACK_CLAUDE_CODE_VERSION = "2.1.287";
var FALLBACK_USER_AGENT = `claude-code/${FALLBACK_CLAUDE_CODE_VERSION}`;
var EXEC_TIMEOUT_MS = 3000;
var SEMVER = /\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.-]+)?/;
var nodeExec = (file, args, timeoutMs) => new Promise((resolve, reject) => {
  execFile(file, [...args], { timeout: timeoutMs, windowsHide: true }, (error, stdout) => error ? reject(error) : resolve(stdout));
});
function parseClaudeVersion(output) {
  return SEMVER.exec(output)?.[0] ?? null;
}
async function tryVersion(exec, file) {
  try {
    return parseClaudeVersion(await exec(file, ["--version"], EXEC_TIMEOUT_MS));
  } catch {
    return null;
  }
}
async function detectClaudeVersion(exec, home) {
  return await tryVersion(exec, "claude") ?? await tryVersion(exec, join(home, ".local", "bin", "claude"));
}
function createUserAgentResolver(exec = nodeExec, home = homedir()) {
  let cached = null;
  return () => {
    cached ??= detectClaudeVersion(exec, home).then((version) => version ? `claude-code/${version}` : FALLBACK_USER_AGENT, () => FALLBACK_USER_AGENT);
    return cached;
  };
}

// src/api.ts
var USAGE_URL = "https://api.anthropic.com/api/oauth/usage";
var DEFAULT_TIMEOUT_MS = 1e4;
var MAX_RETRY_MS = 60 * 60000;
function retryAfterMs(header) {
  const seconds = header === null ? NaN : Number(header.trim());
  return header !== null && header.trim() !== "" && Number.isFinite(seconds) && seconds > 0 ? Math.min(seconds * 1000, MAX_RETRY_MS) : undefined;
}
function failure(kind, message, retryMs) {
  return retryMs === undefined ? { ok: false, kind, message } : { ok: false, kind, message, retryAfterMs: retryMs };
}
function statusFailure(res) {
  if (res.status === 401 || res.status === 403) {
    return failure("unauthorized", `Claude rejected the token (HTTP ${res.status}) — run \`claude\` to log in again`);
  }
  if (res.status === 429) {
    return failure("rate_limited", "Claude usage endpoint rate limited (HTTP 429)", retryAfterMs(res.headers.get("retry-after")));
  }
  return failure("http", `Claude usage endpoint returned HTTP ${res.status}`);
}
async function request(token, opts) {
  const controller = new AbortController;
  const timer = setTimeout(() => controller.abort(), opts.timeoutMs ?? DEFAULT_TIMEOUT_MS);
  try {
    const res = await (opts.fetch ?? fetch)(USAGE_URL, {
      method: "GET",
      headers: {
        Authorization: `Bearer ${token}`,
        "anthropic-beta": "oauth-2025-04-20",
        Accept: "application/json",
        "User-Agent": opts.userAgent ?? FALLBACK_USER_AGENT
      },
      signal: controller.signal
    });
    return res.ok ? await res.text() : res;
  } finally {
    clearTimeout(timer);
  }
}
function networkFailure(err) {
  const reason = err instanceof Error && err.name === "AbortError" ? "request timed out" : "request failed";
  return failure("network", `Network error: ${reason}`);
}
async function fetchUsage(token, opts = {}) {
  let outcome;
  try {
    outcome = await request(token, opts);
  } catch (err) {
    return networkFailure(err);
  }
  if (typeof outcome !== "string")
    return statusFailure(outcome);
  try {
    const raw = JSON.parse(outcome);
    return { ok: true, snapshot: parseUsageResponse(raw, (opts.now ?? (() => new Date))()) };
  } catch {
    return failure("parse", "Unexpected response from the Claude usage endpoint");
  }
}

// src/credentials.ts
import { execFile as execFile2 } from "node:child_process";
import { readFile as fsReadFile } from "node:fs/promises";
import { homedir as homedir2 } from "node:os";
import { join as join2 } from "node:path";
var MISSING = "Claude Code credentials not found — run `claude` and log in";
var INVALID = "Claude Code credentials are unreadable or malformed — run `claude` to log in again";
var EXPIRED = "Claude Code token expired — run `claude` once to refresh it";
function readMacKeychain() {
  return new Promise((resolve) => {
    execFile2("security", ["find-generic-password", "-s", "Claude Code-credentials", "-w"], { timeout: 5000 }, (err, stdout) => resolve(err ? null : stdout));
  });
}
function defaultCredentialDeps() {
  return {
    env: process.env,
    homeDir: homedir2(),
    readFile: (p) => fsReadFile(p, "utf8"),
    now: new Date,
    platform: process.platform,
    readKeychain: readMacKeychain,
    refreshLogin
  };
}
function isObject(value) {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}
function interpret(content, source, now) {
  let parsed;
  try {
    parsed = JSON.parse(content);
  } catch {
    return { ok: false, reason: "invalid", message: INVALID };
  }
  const oauth = isObject(parsed) ? parsed.claudeAiOauth : undefined;
  if (!isObject(oauth) || typeof oauth.accessToken !== "string" || oauth.accessToken.trim() === "") {
    return { ok: false, reason: "invalid", message: INVALID };
  }
  const { accessToken, expiresAt } = oauth;
  const expiry = typeof expiresAt === "number" && Number.isFinite(expiresAt) ? new Date(expiresAt) : null;
  if (expiry !== null && expiry.getTime() <= now.getTime())
    return { ok: false, reason: "expired", message: EXPIRED };
  return { ok: true, token: accessToken, source, expiresAt: expiry };
}
async function tryRead(deps, path) {
  try {
    return await deps.readFile(path);
  } catch {
    return null;
  }
}
function candidatePath(deps) {
  if (deps.credentialsPath)
    return deps.credentialsPath;
  const dir = deps.env.CLAUDE_CONFIG_DIR?.trim();
  return join2(dir ? dir : join2(deps.homeDir, ".claude"), ".credentials.json");
}
// PATCHED (dotfiles): prefer the `claude auth login` file over CLAUDE_CODE_OAUTH_TOKEN.
// The setup-token gets rate limited on the usage endpoint almost immediately; the login
// token doesn't. An expired (or nearly expired) login is refreshed through the CLI with
// the setup-token unset, so the CLI refreshes the file instead of using the token.
// Only without a usable login file does it fall back to the env token.
var REFRESH_MARGIN_MS = 2 * 60000;
function refreshLogin(env) {
  const childEnv = { ...env };
  delete childEnv.CLAUDE_CODE_OAUTH_TOKEN;
  return new Promise((resolve) => {
    execFile2("claude", ["auth", "status"], { timeout: 20000, env: childEnv }, () => resolve());
  });
}
async function readLogin(deps) {
  const file = await tryRead(deps, candidatePath(deps));
  return file === null ? null : interpret(file, "file", new Date);
}
async function resolveAccessToken(deps) {
  let login = await readLogin(deps);
  const stale = login !== null && (login.ok ? login.expiresAt !== null && login.expiresAt.getTime() - Date.now() < REFRESH_MARGIN_MS : login.reason === "expired");
  if (stale && deps.refreshLogin) {
    await deps.refreshLogin(deps.env).catch(() => {});
    login = await readLogin(deps);
  }
  if (login?.ok)
    return login;
  const envToken = deps.env.CLAUDE_CODE_OAUTH_TOKEN?.trim();
  if (envToken)
    return { ok: true, token: envToken, source: "env", expiresAt: null };
  if (login !== null)
    return login;
  if (deps.platform === "darwin" && deps.readKeychain) {
    const stored = await deps.readKeychain().catch(() => null);
    if (stored)
      return interpret(stored, "keychain", deps.now);
  }
  return { ok: false, reason: "missing", message: MISSING };
}

// src/loader.ts
function createLoader(credentialsPath, resolveUserAgent = createUserAgentResolver()) {
  return async () => {
    try {
      const deps = { ...defaultCredentialDeps(), now: new Date, credentialsPath };
      const token = await resolveAccessToken(deps);
      if (!token.ok)
        return { ok: false, kind: "credentials", message: token.message };
      return await fetchUsage(token.token, { userAgent: await resolveUserAgent() });
    } catch {
      return { ok: false, kind: "internal", message: "Unexpected error loading Claude usage" };
    }
  };
}

// src/poller.ts
var DEFAULT_INTERVAL_MS = 120000;
var MIN_INTERVAL_MS = 60000;
var POST_TURN_MAX_AGE_MS = 60000;
var MANUAL_MAX_AGE_MS = 30000;
var MIN_DELAY_MS = 1000;
function clampInterval(ms) {
  if (ms === undefined || !Number.isFinite(ms))
    return DEFAULT_INTERVAL_MS;
  return Math.max(MIN_INTERVAL_MS, Math.floor(ms));
}
var realTimers = {
  set: (fn, ms) => setTimeout(fn, ms),
  clear: (handle) => clearTimeout(handle)
};
function createPoller(options) {
  return new PollerImpl(options);
}

class PollerImpl {
  options;
  intervalMs;
  now;
  timers;
  listeners = new Set;
  state;
  handle = null;
  running = false;
  stopped = false;
  inFlight = null;
  constructor(options) {
    this.options = options;
    this.intervalMs = clampInterval(options.intervalMs);
    this.now = options.now ?? (() => new Date);
    this.timers = options.timers ?? realTimers;
    this.state = { snapshot: options.initial ?? null, error: null, lastAttemptAt: null, loading: false };
  }
  start() {
    if (this.running)
      return;
    this.running = true;
    this.stopped = false;
    this.run(this.intervalMs);
  }
  stop() {
    this.running = false;
    this.stopped = true;
    if (this.handle !== null)
      this.timers.clear(this.handle);
    this.handle = null;
    this.listeners.clear();
  }
  async refresh(maxAgeMs = MANUAL_MAX_AGE_MS) {
    if (this.inFlight)
      return false;
    await this.run(maxAgeMs);
    return true;
  }
  getState() {
    return this.state;
  }
  subscribe(listener) {
    this.listeners.add(listener);
    return () => this.listeners.delete(listener);
  }
  setState(patch) {
    this.state = { ...this.state, ...patch };
    for (const listener of this.listeners)
      listener(this.state);
  }
  schedule(delay) {
    if (this.handle !== null)
      this.timers.clear(this.handle);
    this.handle = this.running ? this.timers.set(() => void this.run(this.intervalMs), delay) : null;
  }
  run(maxAgeMs) {
    if (!this.inFlight) {
      this.inFlight = this.attempt(maxAgeMs).finally(() => {
        this.inFlight = null;
      });
    }
    return this.inFlight;
  }
  async attempt(maxAgeMs) {
    this.setState({ loading: true, lastAttemptAt: this.now() });
    const result = await this.options.load({ maxAgeMs });
    if (this.stopped)
      return;
    const retryAfter = result.ok ? undefined : result.retryAfterMs;
    const retryAt = retryAfter === undefined ? null : new Date(this.now().getTime() + retryAfter);
    const error = result.ok ? null : { kind: result.kind, message: result.message, retryAt };
    this.setState({ snapshot: result.snapshot ?? this.state.snapshot, error, loading: false });
    this.schedule(Math.max(MIN_DELAY_MS, result.nextInMs ?? this.intervalMs));
  }
}

// src/options.ts
function bool(value, fallback) {
  return typeof value === "boolean" ? value : fallback;
}
function parseOptions(raw) {
  const input = raw ?? {};
  const seconds = typeof input.refreshInterval === "number" ? input.refreshInterval * 1000 : undefined;
  const path = typeof input.credentialsPath === "string" ? input.credentialsPath.trim() : "";
  return {
    refreshIntervalMs: clampInterval(seconds),
    showBreakdown: bool(input.showBreakdown, true),
    showModels: bool(input.showModels, true),
    credentialsPath: path === "" ? undefined : path
  };
}

// src/shared-state.ts
import { join as join3 } from "node:path";

// src/snapshot-codec.ts
var WINDOW_IDS = ["five_hour", "seven_day", "seven_day_opus", "seven_day_sonnet"];
function isObject2(value) {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}
var isFiniteNumber = (value) => typeof value === "number" && Number.isFinite(value);
var isWindowId = (value) => typeof value === "string" && WINDOW_IDS.includes(value);
function dateOrNull(value) {
  if (value === null)
    return null;
  if (typeof value !== "string")
    return;
  const date = new Date(value);
  return Number.isNaN(date.getTime()) ? undefined : date;
}
var numberOrNull = (value) => value === null ? null : isFiniteNumber(value) ? value : undefined;
var stringOrNull = (value) => value === null ? null : typeof value === "string" ? value : undefined;
function reviveWindow(value) {
  if (!isObject2(value) || !isWindowId(value.id) || typeof value.label !== "string")
    return null;
  const resetsAt = dateOrNull(value.resetsAt);
  if (!isFiniteNumber(value.utilization) || resetsAt === undefined)
    return null;
  return { id: value.id, label: value.label, utilization: value.utilization, resetsAt };
}
function reviveBreakdownRow(value) {
  if (!isObject2(value) || typeof value.key !== "string" || typeof value.label !== "string")
    return null;
  return isFiniteNumber(value.percent) ? { key: value.key, label: value.label, percent: value.percent } : null;
}
function reviveExtra(value) {
  if (value === null)
    return null;
  if (!isObject2(value) || typeof value.enabled !== "boolean")
    return;
  const usedCredits = numberOrNull(value.usedCredits);
  const monthlyLimit = numberOrNull(value.monthlyLimit);
  const currency = stringOrNull(value.currency);
  const decimalPlaces2 = numberOrNull(value.decimalPlaces);
  if (usedCredits === undefined || monthlyLimit === undefined || currency === undefined || decimalPlaces2 === undefined) {
    return;
  }
  return { enabled: value.enabled, usedCredits, monthlyLimit, currency, decimalPlaces: decimalPlaces2 };
}
function reviveList(value, revive) {
  if (!Array.isArray(value))
    return null;
  const items = value.map(revive);
  return items.every((item) => item !== null) ? items : null;
}
function reviveSnapshot(value) {
  if (!isObject2(value))
    return null;
  const windows = reviveList(value.windows, reviveWindow);
  const breakdown = reviveList(value.breakdown, reviveBreakdownRow);
  const extraUsage = reviveExtra(value.extraUsage);
  const fetchedAt = dateOrNull(value.fetchedAt);
  if (!windows || !breakdown || extraUsage === undefined || !fetchedAt)
    return null;
  return { windows, extraUsage, breakdown, fetchedAt };
}

// src/shared-state.ts
var STATE_VERSION = 2;
var LOCK_STALE_MS = 30000;
var ERROR_KINDS = ["network", "unauthorized", "rate_limited", "http", "parse"];
function emptyState() {
  return { version: STATE_VERSION, snapshot: null, fetchedAt: null, blockedUntil: 0, consecutiveFailures: 0, lastError: null };
}
function reviveError(value) {
  if (!isObject2(value) || typeof value.message !== "string")
    return null;
  const kind = value.kind;
  return typeof kind === "string" && ERROR_KINDS.includes(kind) ? { kind, message: value.message } : null;
}
function reviveState(raw) {
  if (!isObject2(raw) || raw.version !== STATE_VERSION)
    return emptyState();
  const snapshot = reviveSnapshot(raw.snapshot);
  const failures = raw.consecutiveFailures;
  return {
    version: STATE_VERSION,
    snapshot,
    fetchedAt: snapshot && isFiniteNumber(raw.fetchedAt) ? raw.fetchedAt : null,
    blockedUntil: isFiniteNumber(raw.blockedUntil) ? raw.blockedUntil : 0,
    consecutiveFailures: isFiniteNumber(failures) && failures > 0 ? Math.floor(failures) : 0,
    lastError: reviveError(raw.lastError)
  };
}
function createSharedStore({ dir, fs, now }) {
  const statePath = join3(dir, "state.json");
  const lockPath = join3(dir, "fetch.lock");
  const acquire = () => fs.createExclusive(lockPath, String(now()));
  const clearStale = () => {
    const modified = fs.mtimeMs(lockPath);
    if (modified !== null && now() - modified <= LOCK_STALE_MS)
      return false;
    fs.remove(lockPath);
    return true;
  };
  return {
    read() {
      try {
        return reviveState(JSON.parse(fs.readText(statePath)));
      } catch {
        return emptyState();
      }
    },
    write(state) {
      const tmp = `${statePath}.${process.pid}-${Math.random().toString(36).slice(2)}.tmp`;
      try {
        fs.mkdirp(dir);
        fs.writeText(tmp, JSON.stringify(state));
        fs.rename(tmp, statePath);
        return true;
      } catch {
        try {
          fs.remove(tmp);
        } catch {}
        return false;
      }
    },
    tryLock() {
      try {
        fs.mkdirp(dir);
        if (!acquire() && !(clearStale() && acquire()))
          return null;
        return () => {
          try {
            fs.remove(lockPath);
          } catch {}
        };
      } catch {
        return () => {};
      }
    }
  };
}

// src/coordinator.ts
var BACKOFF_BASE_MS = 2 * 60000;
var BACKOFF_MAX_MS = 30 * 60000;
var LOCK_RETRY_MS = 3000;
var MIN_ADOPT_DELAY_MS = 5000;
var LOCAL_BACKOFF_MAX_MS = 10 * 60000;
var SHARED_KINDS = new Set(["network", "http", "rate_limited"]);
var backoffMs = (failures) => Math.min(BACKOFF_MAX_MS, BACKOFF_BASE_MS * 2 ** Math.max(0, failures - 1));
function blocked(state, remainingMs) {
  const base = {
    ok: false,
    kind: state.lastError?.kind ?? "rate_limited",
    message: state.lastError?.message ?? "Claude usage endpoint rate limited (HTTP 429)",
    retryAfterMs: remainingMs,
    nextInMs: remainingMs
  };
  return state.snapshot ? { ...base, snapshot: state.snapshot } : base;
}
function fromShared(o, state, req) {
  const now = o.now();
  if (state.blockedUntil > now)
    return blocked(state, state.blockedUntil - now);
  if (!state.snapshot || state.fetchedAt === null)
    return null;
  const age = now - state.fetchedAt;
  if (age >= req.maxAgeMs)
    return null;
  return { ok: true, snapshot: state.snapshot, nextInMs: Math.max(MIN_ADOPT_DELAY_MS, o.intervalMs - age) };
}
function waiting(state) {
  if (state.snapshot)
    return { ok: true, snapshot: state.snapshot, nextInMs: LOCK_RETRY_MS };
  return { ok: false, kind: "internal", message: "Waiting for another OpenCode window…", nextInMs: LOCK_RETRY_MS };
}
function keepSnapshot(result, snapshot) {
  return snapshot && !result.ok ? { ...result, snapshot } : result;
}
function createCoordinator(o) {
  let localFailures = 0;
  async function fetchAndPersist(prior) {
    const result = await o.fetchOnce();
    if (result.ok) {
      localFailures = 0;
      const fetchedAt = result.snapshot.fetchedAt.getTime();
      o.store.write({ version: STATE_VERSION, snapshot: result.snapshot, fetchedAt, blockedUntil: 0, consecutiveFailures: 0, lastError: null });
      return { ...result, nextInMs: o.intervalMs };
    }
    if (SHARED_KINDS.has(result.kind)) {
      const failures = prior.consecutiveFailures + 1;
      const delay2 = result.kind === "rate_limited" && result.retryAfterMs ? result.retryAfterMs : backoffMs(failures);
      const lastError = { kind: result.kind, message: result.message };
      o.store.write({ ...prior, consecutiveFailures: failures, blockedUntil: o.now() + delay2, lastError });
      return keepSnapshot({ ...result, retryAfterMs: delay2, nextInMs: delay2 }, prior.snapshot);
    }
    localFailures = result.kind === "unauthorized" ? localFailures + 1 : 0;
    const delay = Math.min(LOCAL_BACKOFF_MAX_MS, o.intervalMs * 2 ** Math.max(0, localFailures - 1));
    return keepSnapshot({ ...result, nextInMs: delay }, prior.snapshot);
  }
  return async (req) => {
    const early = fromShared(o, o.store.read(), req);
    if (early)
      return early;
    const release = o.store.tryLock();
    if (!release)
      return waiting(o.store.read());
    try {
      const current = o.store.read();
      return fromShared(o, current, req) ?? await fetchAndPersist(current);
    } finally {
      release();
    }
  };
}

// src/shared-fs.ts
import { mkdirSync, readFileSync, renameSync, statSync, unlinkSync, writeFileSync } from "node:fs";
import { isAbsolute, join as join4 } from "node:path";
var hasCode = (error, code) => typeof error === "object" && error !== null && error.code === code;
var nodeFs = {
  readText: (path) => readFileSync(path, "utf8"),
  writeText: (path, data) => writeFileSync(path, data, { mode: 384 }),
  rename: renameSync,
  mkdirp: (dir) => void mkdirSync(dir, { recursive: true, mode: 448 }),
  createExclusive(path, data) {
    try {
      writeFileSync(path, data, { flag: "wx", mode: 384 });
      return true;
    } catch (error) {
      if (hasCode(error, "EEXIST"))
        return false;
      throw error;
    }
  },
  mtimeMs(path) {
    try {
      return statSync(path).mtimeMs;
    } catch (error) {
      if (hasCode(error, "ENOENT"))
        return null;
      throw error;
    }
  },
  remove(path) {
    try {
      unlinkSync(path);
    } catch (error) {
      if (!hasCode(error, "ENOENT"))
        throw error;
    }
  }
};
function defaultCacheDir(env, home) {
  const xdg = env.XDG_CACHE_HOME?.trim();
  return join4(xdg && isAbsolute(xdg) ? xdg : join4(home, ".cache"), "opencode-claude-quota");
}

// src/format.ts
var SECOND = 1000;
var MINUTE = 60 * SECOND;
var HOUR = 60 * MINUTE;
var DAY = 24 * HOUR;
function formatDuration(ms) {
  if (!(ms > 0))
    return "now";
  if (ms >= DAY) {
    const days = Math.floor(ms / DAY);
    return `${days}d ${Math.floor(ms % DAY / HOUR)}h`;
  }
  if (ms >= HOUR) {
    const hours = Math.floor(ms / HOUR);
    return `${hours}h ${Math.floor(ms % HOUR / MINUTE)}m`;
  }
  return `${Math.max(1, Math.floor(ms / MINUTE))}m`;
}
function formatAge(ms) {
  if (ms < 10 * SECOND)
    return "just now";
  if (ms < MINUTE)
    return `${Math.floor(ms / SECOND)}s ago`;
  if (ms < HOUR)
    return `${Math.floor(ms / MINUTE)}m ago`;
  return `${Math.floor(ms / HOUR)}h ago`;
}
function severity(pct) {
  if (pct >= 100)
    return "critical";
  if (pct >= 75)
    return "high";
  if (pct >= 50)
    return "warn";
  return "ok";
}
function renderBar(pct, width) {
  if (!(width > 0))
    return { filled: "", empty: "" };
  const safe = Number.isNaN(pct) ? 0 : Math.min(100, Math.max(0, pct));
  const cells = Math.round(safe / 100 * width);
  return { filled: "━".repeat(cells), empty: "─".repeat(width - cells) };
}

// src/rows.ts
var BAR_WIDTH = 14;
var LABEL_WIDTH = 7;
var PRIMARY = new Set(["five_hour", "seven_day"]);
var SEVERITY_TONE = {
  ok: "success",
  warn: "warning",
  high: "error",
  critical: "error"
};
var indent = " ".repeat(LABEL_WIDTH);
function windowRows(w, now) {
  const pct = Math.round(w.utilization);
  const bar = renderBar(w.utilization, BAR_WIDTH);
  const rows = [
    {
      kind: "bar",
      label: w.label.padEnd(LABEL_WIDTH),
      ...bar,
      percent: `${String(pct).padStart(4)}%`,
      tone: SEVERITY_TONE[severity(w.utilization)]
    }
  ];
  if (w.resetsAt) {
    const left = w.resetsAt.getTime() - now.getTime();
    rows.push({ kind: "text", text: `${indent}resets in ${formatDuration(left)}`, tone: "muted" });
  }
  return rows;
}
function formatMoney(amount, currency, decimalPlaces2) {
  const major = decimalPlaces2 === null ? amount : amount / 10 ** decimalPlaces2;
  try {
    return new Intl.NumberFormat("en-US", { style: "currency", currency: currency ?? "USD" }).format(major);
  } catch {
    return `${major.toFixed(2)} ${currency ?? ""}`.trim();
  }
}
function extraRow(extra) {
  if (!extra?.enabled)
    return [];
  const { currency, decimalPlaces: decimalPlaces2 } = extra;
  const used = formatMoney(extra.usedCredits ?? 0, currency, decimalPlaces2);
  const limit = extra.monthlyLimit === null ? "" : ` / ${formatMoney(extra.monthlyLimit, currency, decimalPlaces2)}`;
  return [{ kind: "text", text: `Extra  ${used}${limit}`, tone: "text" }];
}
function errorRows(state, now) {
  const { error, snapshot } = state;
  if (!error)
    return [];
  if (error.kind === "rate_limited") {
    const retry = error.retryAt ? ` · retry in ${formatDuration(error.retryAt.getTime() - now.getTime())}` : "";
    return [{ kind: "text", text: `rate limited${retry}`, tone: "muted" }];
  }
  return [{ kind: "text", text: `${error.message}${snapshot ? " (stale)" : ""}`, tone: "muted" }];
}
function breakdownRows(breakdown) {
  const parts = breakdown.filter((b) => Math.round(b.percent) > 0);
  if (parts.length === 0)
    return [];
  const labelWidth = LABEL_WIDTH + BAR_WIDTH;
  return [
    { kind: "text", text: "This week", tone: "muted" },
    ...parts.map((b) => {
      const pct = `${String(Math.round(b.percent)).padStart(4)}%`;
      return { kind: "text", text: `${b.label.slice(0, labelWidth - 1).padEnd(labelWidth)}${pct}`, tone: "text" };
    })
  ];
}
function buildRows(state, now, options) {
  const rows = [];
  const snap = state.snapshot;
  if (snap) {
    const windows = snap.windows.filter((w) => PRIMARY.has(w.id) || options.showModels);
    for (const w of windows)
      rows.push(...windowRows(w, now));
    rows.push(...extraRow(snap.extraUsage));
    if (options.showBreakdown)
      rows.push(...breakdownRows(snap.breakdown));
  } else if (state.loading) {
    rows.push({ kind: "text", text: "Loading…", tone: "muted" });
  }
  rows.push(...errorRows(state, now));
  if (snap) {
    const age = formatAge(now.getTime() - snap.fetchedAt.getTime());
    rows.push({ kind: "text", text: `updated ${age}`, tone: "muted" });
  }
  return rows;
}

// src/command.tsx
function RefreshCommand(props) {
  props.keymap.layer(() => ({
    mode: "global",
    commands: [{
      id: `${props.id}.refresh`,
      title: "Refresh Claude quota",
      group: "Claude Quota",
      palette: true,
      slash: {
        name: "claude-quota"
      },
      run: props.run
    }]
  }));
  return null;
}

// src/toast.ts
function createRefreshCommand(poller, toast) {
  return async () => {
    const ran = await poller.refresh();
    const { error } = poller.getState();
    if (error?.kind === "rate_limited") {
      const wait = error.retryAt ? ` — retrying in ${formatDuration(error.retryAt.getTime() - Date.now())}` : "";
      toast.show({ message: `Rate limited by Anthropic${wait}`, variant: "warning" });
    } else if (error)
      toast.show({ message: error.message, variant: "error" });
    else if (ran)
      toast.show({ message: "Claude quota refreshed", variant: "success" });
    else
      toast.show({ message: "Claude quota is already fresh", variant: "info" });
  };
}

// src/view.tsx
import { createComponent as _$createComponent } from "opentui:runtime-module:%40opentui%2Fsolid";
import { createTextNode as _$createTextNode } from "opentui:runtime-module:%40opentui%2Fsolid";
import { insertNode as _$insertNode } from "opentui:runtime-module:%40opentui%2Fsolid";
import { setProp as _$setProp } from "opentui:runtime-module:%40opentui%2Fsolid";
import { effect as _$effect } from "opentui:runtime-module:%40opentui%2Fsolid";
import { insert as _$insert } from "opentui:runtime-module:%40opentui%2Fsolid";
import { createElement as _$createElement } from "opentui:runtime-module:%40opentui%2Fsolid";
import { For, Show } from "opentui:runtime-module:solid-js";
function toneColor(theme, tone) {
  switch (tone) {
    case "muted":
      return theme.text.muted;
    case "success":
      return theme.text.feedback.success.base;
    case "warning":
      return theme.text.feedback.warning.base;
    case "error":
      return theme.text.feedback.error.base;
    default:
      return theme.text.base;
  }
}
function RowView(props) {
  const row = props.row;
  if (row.kind === "text")
    return (() => {
      var _el$ = _$createElement("text");
      _$insert(_el$, () => row.text);
      _$effect((_$p) => _$setProp(_el$, "fg", toneColor(props.theme, row.tone), _$p));
      return _el$;
    })();
  return (() => {
    var _el$2 = _$createElement("text"), _el$3 = _$createElement("span"), _el$4 = _$createElement("span"), _el$5 = _$createElement("span"), _el$6 = _$createElement("span");
    _$insertNode(_el$2, _el$3);
    _$insertNode(_el$2, _el$4);
    _$insertNode(_el$2, _el$5);
    _$insertNode(_el$2, _el$6);
    _$insert(_el$3, () => row.label);
    _$insert(_el$4, () => row.filled);
    _$insert(_el$5, () => row.empty);
    _$insert(_el$6, () => row.percent);
    _$effect((_p$) => {
      var _v$ = {
        fg: props.theme.text.muted
      }, _v$2 = {
        fg: toneColor(props.theme, row.tone)
      }, _v$3 = {
        fg: props.theme.border.base
      }, _v$4 = {
        fg: props.theme.text.base
      };
      _v$ !== _p$.e && (_p$.e = _$setProp(_el$3, "style", _v$, _p$.e));
      _v$2 !== _p$.t && (_p$.t = _$setProp(_el$4, "style", _v$2, _p$.t));
      _v$3 !== _p$.a && (_p$.a = _$setProp(_el$5, "style", _v$3, _p$.a));
      _v$4 !== _p$.o && (_p$.o = _$setProp(_el$6, "style", _v$4, _p$.o));
      return _p$;
    }, {
      e: undefined,
      t: undefined,
      a: undefined,
      o: undefined
    });
    return _el$2;
  })();
}
function QuotaView(props) {
  return (() => {
    var _el$7 = _$createElement("box"), _el$8 = _$createElement("text"), _el$9 = _$createElement("b");
    _$insertNode(_el$7, _el$8);
    _$setProp(_el$7, "flexDirection", "column");
    _$setProp(_el$7, "paddingTop", 1);
    _$insertNode(_el$8, _el$9);
    _$insertNode(_el$9, _$createTextNode(`Claude Quota`));
    _$insert(_el$7, _$createComponent(Show, {
      get when() {
        return props.rows().length > 0;
      },
      get children() {
        return _$createComponent(For, {
          get each() {
            return props.rows();
          },
          children: (row) => _$createComponent(RowView, {
            get theme() {
              return props.theme;
            },
            row
          })
        });
      }
    }), null);
    _$effect((_$p) => _$setProp(_el$8, "fg", props.theme.text.base, _$p));
    return _el$7;
  })();
}

// src/tui.tsx
var TICK_MS = 30000;
var ID = "opencode-claude-quota";
var plugin = {
  id: ID,
  setup(context) {
    const options = parseOptions(context.options);
    const store = createSharedStore({
      dir: defaultCacheDir(process.env, homedir3()),
      fs: nodeFs,
      now: Date.now
    });
    const poller = createPoller({
      intervalMs: options.refreshIntervalMs,
      initial: store.read().snapshot,
      load: createCoordinator({
        store,
        fetchOnce: createLoader(options.credentialsPath),
        intervalMs: options.refreshIntervalMs,
        now: Date.now
      })
    });
    const [state, setState] = createSignal(poller.getState());
    const [now, setNow] = createSignal(new Date);
    const unsubscribe = poller.subscribe((next) => setState(next));
    const ticker = setInterval(() => setNow(new Date), TICK_MS);
    const rows = () => buildRows(state(), now(), options);
    const stopEvents = context.data.on("session.execution.succeeded", () => void poller.refresh(POST_TURN_MAX_AGE_MS));
    const forceRefresh = createRefreshCommand(poller, context.ui.toast);
    const removeSidebar = context.ui.slot({
      append: "sidebar.content",
      render: () => _$createComponent2(QuotaView, {
        get theme() {
          return context.theme;
        },
        rows
      })
    });
    const removeCommands = context.ui.slot({
      append: "app",
      render: () => _$createComponent2(RefreshCommand, {
        get keymap() {
          return context.keymap;
        },
        id: ID,
        run: forceRefresh
      })
    });
    poller.start();
    return () => {
      removeSidebar();
      removeCommands();
      stopEvents();
      unsubscribe();
      clearInterval(ticker);
      poller.stop();
    };
  }
};
var tui_default = plugin;
export {
  tui_default as default
};
