// Folder list for the `co` and `cl` workflows. inboxmonster* folders also show
// their branch, merged status and PR title. The branch is read live from
// .git/HEAD; the status and PR title come from a cache that
// refresh-branches.js fills in the background, because git fetch and gh take
// seconds.
import { readdirSync, readFileSync, statSync, openSync, closeSync, unlinkSync } from "fs";
import { join } from "path";
import { spawn } from "child_process";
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

function refreshInBackground() {
  if (ageMs(CACHE_FILE) < REFRESH_AFTER_MS) return;
  if (ageMs(LOCK_FILE) < LOCK_TIMEOUT_MS) return;
  try {
    unlinkSync(LOCK_FILE);
  } catch {}
  try {
    // "wx" fails if another keystroke's run created the lock first.
    closeSync(openSync(LOCK_FILE, "wx"));
  } catch {
    return;
  }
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

      // Use cached status and PR title only if they belong to the current branch.
      const cached = cache[name]?.branch === branch ? cache[name] : {};
      return {
        title: `${name}: ${branchLabel(branch)}${cached.status ?? ""}`,
        ...(cached.prTitle && { subtitle: cached.prTitle }),
        arg,
      };
    });
}
