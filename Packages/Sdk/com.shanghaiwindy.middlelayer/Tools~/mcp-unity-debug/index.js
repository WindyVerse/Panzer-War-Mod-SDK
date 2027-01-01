import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { z } from "zod";
import { execFile } from "node:child_process";
import { fileURLToPath } from "node:url";
import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

// The tool list is not written here. Unity's debug server declares every route once
// (GameDebugServer.RegisterRoute / AgentTools.Bind) and serves the table at /schema; this
// bridge turns that table into MCP tools at startup. When no editor is up it falls back to
// schema.json, a snapshot refreshed every time a live fetch succeeds, so the tools exist
// before Play and new C# routes need no JavaScript.

const DEFAULT_PORT = 19840;
const PORT_ATTEMPTS = 10; // GameDebugServer.PortAttempts: 19840, then the next free one
const FIXED_PORT = Number(process.env.UNITY_DEBUG_PORT) || 0;
// Another repository's Unity project (e.g. Panzer-War-Mods/Projects/Vehicles, relative to the working directory) to
// drive instead of this repository's: its editor is picked by projectPath, and its schema snapshot is kept out of
// this repository's schema.json.
const TARGET_PROJECT = process.env.UNITY_DEBUG_PROJECT ? path.resolve(process.env.UNITY_DEBUG_PROJECT) : "";
const HERE = path.dirname(fileURLToPath(import.meta.url));
const PACKAGES_DIR = path.resolve(HERE, "..", "..", "Packages");
const REPO_ROOT = path.resolve(HERE, "..", "..");
const FOCUS_SCRIPT = path.resolve(HERE, "..", "unity_focus.py");
const PROBE_SCRIPT = path.resolve(HERE, "..", "unity_probe.py");
// The halves of a probe load that unity_probe.py drives around its compile; agents use probe_run and probe_mount.
const INTERNAL_ROUTES = new Set(["probe_env", "probe_load"]);
const SCHEMA_SNAPSHOT = TARGET_PROJECT
  ? path.join(os.tmpdir(), `unity-debug-schema-${crypto.createHash("sha256").update(TARGET_PROJECT.toLowerCase()).digest("hex").slice(0, 12)}.json`)
  : path.resolve(HERE, "schema.json");
const DEFAULT_TIMEOUT = 5000;

let unityPort = FIXED_PORT || DEFAULT_PORT;
let unityProject = null; // projectPath of the editor answering on unityPort
let lastResolve = 0;
const base = () => `http://localhost:${unityPort}`;

const normPath = (p) => (p ? path.normalize(path.resolve(p)).toLowerCase() : "");

// The Unity project whose manifest has file: packages in this repository's Packages/ is the
// one these sources compile into; with several editors open, that is the one to talk to.
function projectOwnsRepo(projectPath) {
  try {
    const deps = JSON.parse(fs.readFileSync(path.join(projectPath, "Packages", "manifest.json"), "utf8")).dependencies ?? {};
    for (const ref of Object.values(deps)) {
      if (typeof ref !== "string" || !ref.startsWith("file:")) continue;
      if (normPath(path.dirname(path.resolve(projectPath, "Packages", ref.slice(5)))) === normPath(PACKAGES_DIR)) return true;
    }
  } catch {}
  return false;
}

async function probe(port) {
  try {
    const res = await fetch(`http://localhost:${port}/editor_status`, { signal: AbortSignal.timeout(1500) });
    const st = JSON.parse(await res.text());
    return st && typeof st.compiling === "boolean" ? st : null;
  } catch {
    return null;
  }
}

// Which port is this repo's editor on. Probes 19840-19849 and keeps the one whose project
// references this repository; a lone editor that predates projectPath is accepted as-is. Any
// other editor is never adopted silently: talking to the wrong project writes into its Build/.
async function resolvePort(force = false) {
  if (FIXED_PORT) return unityPort;
  const now = Date.now();
  if (!force && now - lastResolve < 5000) return unityPort;
  lastResolve = now;
  const ports = Array.from({ length: PORT_ATTEMPTS }, (_, i) => DEFAULT_PORT + i);
  const up = (await Promise.all(ports.map(async (p) => [p, await probe(p)]))).filter(([, st]) => st);
  // A shell inside this repository (Projects/DE, Free, FreeCN) wins over another repository's project that merely
  // references these packages (the mods Vehicles project does).
  const inRepo = (st) => st.projectPath && normPath(st.projectPath).startsWith(normPath(REPO_ROOT) + path.sep);
  let pick = TARGET_PROJECT
    ? up.find(([, st]) => st.projectPath && normPath(st.projectPath) === normPath(TARGET_PROJECT))
    : up.find(([, st]) => inRepo(st) && projectOwnsRepo(st.projectPath)) ??
      up.find(([, st]) => st.projectPath && projectOwnsRepo(st.projectPath));
  if (!pick && !TARGET_PROJECT && up.length === 1 && !up[0][1].projectPath) pick = up[0];
  if (pick) {
    const [port, st] = pick;
    if (port !== unityPort || unityProject !== (st.projectPath ?? null)) {
      console.error(`[unity-debug] using :${port} <- ${st.projectPath ?? "?"}${up.length > 1 ? ` (${up.length} editors up)` : ""}`);
    }
    unityPort = port;
    unityProject = st.projectPath ?? null;
  } else if (up.length > 0) {
    const wanted = TARGET_PROJECT ? `is ${TARGET_PROJECT}` : `uses packages in ${PACKAGES_DIR}`;
    console.error(`[unity-debug] ${up.length} editor(s) up (${up.map(([p, st]) => `:${p} ${st.projectPath ?? "?"}`).join(", ")}), none ${wanted}; staying on :${unityPort}`);
  }
  return unityPort;
}

// A dead socket has three causes an agent can act on; a bare "fetch failed" names none of them.
const unreachable = () =>
  `ERROR: Unity debug server on :${unityPort}${unityProject ? ` (${unityProject})` : ""} is not answering. Either the editor is compiling/reloading ` +
  `(wait, then retry), or it is unfocused and stuck in the background (run unity_focus), or the server was ` +
  `stopped this editor session (GM panel: # MCP Agent 调试服务器 → 启动). ` +
  `unity_focus with status=true tells you which.`;

async function unityFetch(route, { timeout = DEFAULT_TIMEOUT, body } = {}, retried = false) {
  // Editors restart on other ports and can swap; a live port is not proof it is still this repo's editor.
  if (!retried) await resolvePort();
  const url = `${base()}/${route}`;
  let res;
  try {
    res = await fetch(url, {
      signal: AbortSignal.timeout(timeout),
      ...(body !== undefined ? { method: "POST", body } : {}),
    });
  } catch (e) {
    if (e?.name === "TimeoutError") {
      return `ERROR: Unity did not answer /${route.split("?")[0]} within ${timeout / 1000}s. The editor main thread is busy ` +
        `(synchronous compile, domain reload, asset import) or throttled in the background — run unity_focus, then retry.`;
    }
    // Nobody home on this port: the editor may have restarted on another one.
    if (!retried) {
      const before = unityPort;
      await resolvePort();
      if (unityPort !== before) return unityFetch(route, { timeout, body }, true);
    }
    return unreachable();
  }
  return await res.text();
}

const server = new McpServer({
  name: "unity-debug",
  version: "2.0.0",
});

const asImage = (text) =>
  text.startsWith("ERROR:")
    ? { content: [{ type: "text", text }] }
    : { content: [{ type: "image", data: text, mimeType: "image/jpeg" }] };

const asText = (text) => ({ content: [{ type: "text", text }] });

// ===== schema-driven tools =====

const registered = new Set();

function zodFor(p) {
  let t;
  switch (p.type) {
    case "integer": t = z.number().int(); break;
    case "number": t = z.number(); break;
    case "boolean": t = z.boolean(); break;
    case "string[]": t = z.array(z.string()); break;
    default: t = Array.isArray(p.enum) && p.enum.length ? z.enum(p.enum) : z.string();
  }
  const suffix = p.default !== undefined && p.default !== null && p.default !== "" ? ` (default ${p.default})` : "";
  if (p.description || suffix) t = t.describe(`${p.description ?? ""}${suffix}`.trim());
  return p.required ? t : t.optional();
}

// Every tool is the same shape: named args in, plain text out. The schema says which arg
// is renamed to which query key (`key`), which one travels as the POST body (`in: body`),
// which arrays expand into repeated keys, and which tool returns an image.
function defineTool(tool) {
  if (registered.has(tool.name) || INTERNAL_ROUTES.has(tool.name)) return false;
  const args = {};
  const keys = {};
  let body;
  for (const p of tool.params ?? []) {
    args[p.name] = zodFor(p);
    keys[p.name] = p.key ?? p.name;
    if (p.in === "body") body = p.name;
  }
  server.tool(tool.name, tool.description ?? tool.name, args, async (input) => {
    const query = new URLSearchParams();
    let payload;
    for (const [name, value] of Object.entries(input ?? {})) {
      if (value === undefined || value === null || value === "") continue;
      if (name === body) { payload = String(value); continue; }
      const key = keys[name] ?? name;
      if (Array.isArray(value)) {
        for (const item of value) query.append(key, String(item));
      } else {
        query.set(key, String(value));
      }
    }
    const qs = query.toString();
    const text = await unityFetch(`${tool.name}${qs ? "?" + qs : ""}`, { timeout: tool.timeoutMs ?? DEFAULT_TIMEOUT, body: payload });
    return tool.returns === "image" ? asImage(text) : asText(text);
  });
  registered.add(tool.name);
  return true;
}

function checkSchema(schema) {
  if (schema?.version !== 2 || !Array.isArray(schema.tools) || schema.tools.length === 0) {
    throw new Error("expected a version-2 schema with tools");
  }
  return schema;
}

async function fetchLiveSchema() {
  const res = await fetch(`${base()}/schema`, { signal: AbortSignal.timeout(3000) });
  return checkSchema(JSON.parse(await res.text()));
}

function readSnapshot() {
  return checkSchema(JSON.parse(fs.readFileSync(SCHEMA_SNAPSHOT, "utf8")));
}

function writeSnapshot(schema) {
  try {
    const next = JSON.stringify(schema, null, 2) + "\n";
    const prev = fs.existsSync(SCHEMA_SNAPSHOT) ? fs.readFileSync(SCHEMA_SNAPSHOT, "utf8") : "";
    if (prev !== next) fs.writeFileSync(SCHEMA_SNAPSHOT, next);
  } catch (e) {
    console.error(`[unity-debug] could not refresh ${SCHEMA_SNAPSHOT}: ${e.message}`);
  }
}

async function loadTools() {
  let schema;
  let source;
  try {
    schema = await fetchLiveSchema();
    source = "live";
    writeSnapshot(schema);
  } catch (liveError) {
    try {
      schema = readSnapshot();
      source = "snapshot";
    } catch (snapshotError) {
      schema = { tools: [] };
      source = "none";
      console.error(`[unity-debug] live schema: ${liveError.message}; snapshot: ${snapshotError.message}`);
    }
  }
  let added = 0;
  for (const tool of schema.tools) {
    if (defineTool(tool)) added++;
  }
  return { source, added, total: schema.tools.length };
}

// ===== tools that exist without Unity =====

function runPython(args, timeoutSeconds, input) {
  return new Promise((resolve) => {
    const child = execFile("python", args, { timeout: timeoutSeconds * 1000, windowsHide: true }, (err, stdout, stderr) => {
      const out = (stdout || "") + (stderr ? "\n" + stderr : "");
      resolve(err && !stdout ? `ERROR: ${err.message}\n${out}` : out);
    });
    if (input !== undefined) child.stdin.end(input);
  });
}

server.tool(
  "unity_http",
  "Call any debug-server route directly (GET /<path>?query, or POST body). Use for a route that /help lists but this tool list does not yet have — e.g. one added since the schema snapshot; unity_reload_tools picks it up as a first-class tool.",
  {
    path: z.string().describe("Route name, e.g. inspect, gm_run, editor_status"),
    query: z.record(z.string(), z.string()).optional().describe("Query parameters as a string→string object"),
    body: z.string().optional().describe("POST body (large JSON payloads)"),
    timeoutSeconds: z.number().optional().default(30),
  },
  async ({ path: route, query, body, timeoutSeconds }) => {
    const qs = new URLSearchParams(query ?? {}).toString();
    const text = await unityFetch(`${route}${qs ? "?" + qs : ""}`, { timeout: timeoutSeconds * 1000, body });
    return asText(text);
  },
);

server.tool(
  "unity_reload_tools",
  "Re-read /schema from the running Unity instance and register any routes this session does not have yet (after adding a C# route and recompiling). Also refreshes schema.json.",
  {},
  async () => {
    await resolvePort(true);
    const result = await loadTools();
    return asText(`tools: ${result.total} in schema (${result.source}), ${result.added} newly registered, ${registered.size} total; editor :${unityPort} ${unityProject ?? "?"}`);
  },
);

// Unity only refreshes/compiles when its window regains focus, and a backgrounded editor
// is throttled to ~4 ticks/s; Tools/unity_focus.py fixes both from the OS side.
server.tool(
  "unity_focus",
  "Bring the Unity editor window to the foreground from outside (Win32, no Unity API). Unity imports changed files and recompiles only when it regains focus, and while unfocused its loop is throttled. compile=true waits for the refresh → compile → domain reload that the focus triggers and reports compiler errors (editor_status, falling back to Editor.log) plus the editor status; status=true only reports focus/server/uncompiled sources. Focus is given back to the previous window when the refresh starts (restore=start) unless told otherwise. With several editors open, the one running this repo's project is chosen automatically (the same editor this server talks to).",
  {
    compile: z.boolean().optional().default(false).describe("Wait for the compile the focus triggers and report its result"),
    status: z.boolean().optional().default(false).describe("Only report: foreground window, debug server, .cs newer than ScriptAssemblies"),
    restore: z.enum(["start", "done", "never"]).optional().default("start").describe("When to give focus back to the previous window"),
    timeoutSeconds: z.number().optional().default(300).describe("Max seconds to wait for the compile"),
    project: z.string().optional().describe("Override: substring of the Unity window title, when the automatic choice is wrong"),
  },
  async ({ compile, status, restore, timeoutSeconds, project }) => {
    await resolvePort();
    const args = [FOCUS_SCRIPT, "--restore", restore, "--timeout", String(timeoutSeconds), "--port", String(unityPort)];
    if (compile) args.push("--compile");
    if (status) args.push("--status");
    if (project) args.push("--project", project);
    else if (unityProject) args.push("--project-path", unityProject);
    return asText(await runPython(args, timeoutSeconds + 30));
  },
);

// ===== runtime probes: C# loaded into the running editor, Docs/dev/RuntimeProbes.md =====

const PROBE_COMPILE_SECONDS = 60;
const probeSession = z.string().describe("Your session's name, the one your editor locks use. Refused while another session holds the lock.");
const probeChanges = z.boolean().optional().default(false)
  .describe("Needed for patches and Set() that change the game. Refused while the editor is signed in to production.");

async function probeCommand(command, args, timeoutSeconds, input) {
  await resolvePort();
  const all = [PROBE_SCRIPT, "--port", String(unityPort)];
  if (unityProject) all.push("--project", unityProject);
  return asText(await runPython([...all, command, ...args], timeoutSeconds, input));
}

server.tool(
  "probe_run",
  "Compile a C# method body and run it once in the running editor, in Play or not: no script compilation, no domain reload, about a second. Private members of game types are directly accessible. `return x;` gives the reply, Log(x) adds lines, await works; leading using lines are allowed. Runs outside the player loop: for per-frame values or patches use probe_mount. For one value or call, inspect / invoke are enough.",
  {
    code: z.string().describe("Method body, e.g. var m = GameModeManager.Instance; return m._mode;"),
    session: probeSession,
    allowChanges: probeChanges,
    timeoutSeconds: z.number().int().optional().default(60).describe("Seconds to wait for awaited work"),
  },
  async ({ code, session, allowChanges, timeoutSeconds }) => {
    const args = ["--session", session, "--file", "-", "--timeout", String(timeoutSeconds)];
    if (allowChanges) args.push("--allow-changes");
    return probeCommand("run", args, timeoutSeconds + PROBE_COMPILE_SECONDS, code);
  },
);

server.tool(
  "probe_mount",
  "Compile a probe class (ProbeKit.Probe) and mount it in the running editor: patch methods (prefix, postfix, finalizer, replace), sample at a player-loop phase, write a log or CSV. The same id replaces the mounted one. It is taken out after its lifetime, on 3 faults, when Play starts or ends and on a script reload. Read it with probe_read, drive it with probe_call, see hit counts with probe_list. Guide and examples: Docs/dev/RuntimeProbes.md, Tools/unity-probe/examples/.",
  {
    session: probeSession,
    file: z.string().optional().describe("C# source file, relative to the repository root; or pass source"),
    source: z.string().optional().describe("C# source text; needs id"),
    id: z.string().optional().describe("Probe id (default: the file name)"),
    type: z.string().optional().describe("Probe class, when the source has several"),
    args: z.record(z.string(), z.string()).optional().describe("Values the probe reads with Arg / ArgInt / ArgFloat"),
    lifetimeSeconds: z.number().optional().default(600),
    allowChanges: probeChanges,
  },
  async ({ session, file, source, id, type, args: values, lifetimeSeconds, allowChanges }) => {
    if (!file === !source) return asText("ERROR: pass file or source, one of them");
    const args = ["--session", session, "--file", source ? "-" : path.resolve(REPO_ROOT, file), "--lifetime", String(lifetimeSeconds)];
    if (id) args.push("--id", id);
    if (type) args.push("--type", type);
    if (allowChanges) args.push("--allow-changes");
    for (const [name, value] of Object.entries(values ?? {})) args.push(`--arg=${name}=${value}`);
    return probeCommand("mount", args, PROBE_COMPILE_SECONDS * 2, source);
  },
);

await resolvePort(true);
const startup = await loadTools();
console.error(`[unity-debug] ${startup.total} tools from ${startup.source} schema (${base()}${unityProject ? " <- " + unityProject : ""})`);
if (startup.source === "none") {
  console.error("[unity-debug] no schema.json yet: start Unity's debug server and call unity_reload_tools");
}

// `node index.js --dump-schema` refreshes schema.json from the running editor and exits;
// handy right after adding routes, without going through an MCP client.
if (process.argv.includes("--dump-schema")) {
  console.error(`[unity-debug] ${startup.source === "live" ? "snapshot refreshed" : "no live schema, snapshot untouched"}: ${SCHEMA_SNAPSHOT}`);
  process.exit(startup.source === "live" ? 0 : 1);
}

const transport = new StdioServerTransport();
await server.connect(transport);
