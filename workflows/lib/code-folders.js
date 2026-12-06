import { readdirSync, readFileSync, statSync, openSync, closeSync, unlinkSync } from "fs";
import { join } from "path";
import { spawn } from "child_process";
import { Fzf } from "fzf";
import { CODE_DIR, CACHE_FILE, LOCK_FILE, INBOXMONSTER, branchLabel } from "./paths.js";

const REFRESH_AFTER_MS = 60_000;
const LOCK_TIMEOUT_MS = 5 * 60_000;

function ageMs(path) {
  try {
    return Date.now() - statSync(path).mtimeMs;
  } catch {
    return Infinity;
  }
}

function readCache() {
  try {
    return JSON.parse(readFileSync(CACHE_FILE, "utf8")).folders ?? {};
  } catch {
    return {};
  }
}

function currentBranch(folderPath) {
  try {
    let gitDir = join(folderPath, ".git");
    // A worktree's .git is a file: "gitdir: /path/to/main/.git/worktrees/name".
    if (statSync(gitDir).isFile()) {
      gitDir = readFileSync(gitDir, "utf8").trim().replace(/^gitdir: /, "");
    }
    const head = readFileSync(join(gitDir, "HEAD"), "utf8").trim();
    return head.startsWith("ref: refs/heads/") ? head.slice("ref: refs/heads/".length) : head.slice(0, 7);
  } catch {
    return null;
  }
}

function tryCreateLock() {
  try {
    closeSync(openSync(LOCK_FILE, "wx"));
    return true;
  } catch {
    return false;
  }
}

function refreshInBackground() {
  if (ageMs(CACHE_FILE) < REFRESH_AFTER_MS) return;
  if (ageMs(LOCK_FILE) < LOCK_TIMEOUT_MS) return;
  try {
    unlinkSync(LOCK_FILE);
  } catch {}
  if (!tryCreateLock()) return;
  spawn(process.execPath, [new URL("./refresh-branches.js", import.meta.url).pathname], {
    detached: true,
    stdio: "ignore",
  }).unref();
}

export function codeFolderItems() {
  refreshInBackground();
  const cache = readCache();

  return readdirSync(CODE_DIR, { withFileTypes: true })
    .filter((entry) => !entry.name.startsWith(".") && (entry.isFile() || entry.isDirectory() || entry.isSymbolicLink()))
    .map((entry) => entry.name)
    .sort((a, b) => a.localeCompare(b, undefined, { numeric: true }))
    .map((name) => {
      const arg = join(CODE_DIR, name);
      const branch = INBOXMONSTER.test(name) ? currentBranch(arg) : null;
      if (!branch) return { title: name, arg };

      const cached = cache[name]?.branch === branch ? cache[name] : {};
      return {
        title: `${name}: ${branchLabel(branch)}${cached.status ?? ""}`,
        ...(cached.prTitle && { subtitle: cached.prTitle }),
        arg,
      };
    });
}

const RENDERING_FOLDERS = ["rendering-ios", "rendering-extension"].map((title) => ({
  title,
  arg: join(CODE_DIR, title),
}));

export function codeFolderResults(input) {
  if (input === "re" || input === "ren") return RENDERING_FOLDERS;
  const items = codeFolderItems();
  if (!input) return items;
  return new Fzf(items, { selector: (item) => item.title }).find(input).map((entry) => entry.item);
}
