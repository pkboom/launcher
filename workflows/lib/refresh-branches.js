// Fetches origin, works out whether each inboxmonster* branch is merged, and
// asks gh for its PR title. Writes the result to CACHE_FILE for
// code-folders.js. Started detached by code-folders.js; removes LOCK_FILE when done.
import { readdirSync, statSync, existsSync, writeFileSync, renameSync, unlinkSync } from "fs";
import { join } from "path";
import { execFile } from "child_process";
import { promisify } from "util";
import { CODE_DIR, MAIN_REPO, INBOXMONSTER, CACHE_FILE, LOCK_FILE } from "./paths.js";

const execFileAsync = promisify(execFile);

function git(cwd, args) {
  return execFileAsync("git", args, { cwd, encoding: "utf-8" });
}

async function gitOk(cwd, args) {
  try {
    await git(cwd, args);
    return true;
  } catch {
    return false;
  }
}

// One gh call for both the PR title and its state. A closed or merged PR means
// the branch is done, even if its commits never landed on develop.
async function prInfo(cwd, branch) {
  try {
    const { stdout } = await execFileAsync("gh", ["pr", "view", branch, "--json", "state,title"], {
      cwd,
      encoding: "utf-8",
    });
    return JSON.parse(stdout);
  } catch {
    return null;
  }
}

async function refreshRemoteRefs() {
  if (!existsSync(join(MAIN_REPO, ".git"))) return false;
  try {
    // Worktrees share refs; fetch once to avoid parallel fetch races.
    await git(MAIN_REPO, ["fetch", "origin", "--prune", "+refs/heads/*:refs/remotes/origin/*"]);
    return true;
  } catch {
    return false;
  }
}

async function isMerged(folderPath, branch, refsRefreshed, prPromise) {
  const hasRemoteBranch = await gitOk(folderPath, ["show-ref", "--verify", "--quiet", `refs/remotes/origin/${branch}`]);
  const branchRef = hasRemoteBranch ? `origin/${branch}` : "HEAD";

  // Merge, rebase or fast-forward.
  if (await gitOk(folderPath, ["merge-base", "--is-ancestor", branchRef, "origin/develop"])) return true;

  // Squash merge.
  try {
    const { stdout: devTree } = await git(folderPath, ["rev-parse", "origin/develop^{tree}"]);
    const { stdout: mergedTree } = await git(folderPath, ["merge-tree", "--write-tree", "origin/develop", branchRef]);
    if (devTree.trim() === mergedTree.trim().split("\n")[0]) return true;
  } catch {}

  // The PR deleted the remote branch.
  if (refsRefreshed && !hasRemoteBranch) return true;

  // The PR was closed or merged on GitHub.
  const state = (await prPromise)?.state;
  return state === "CLOSED" || state === "MERGED";
}

async function folderStatus(folder, refsRefreshed) {
  const folderPath = join(CODE_DIR, folder);
  if (!existsSync(join(folderPath, ".git"))) return null;
  try {
    const { stdout } = await git(folderPath, ["rev-parse", "--abbrev-ref", "HEAD"]);
    const branch = stdout.trim();
    if (branch === "develop") return { branch };

    // Start the network call early so it overlaps the local git checks.
    const prPromise = prInfo(folderPath, branch);
    let status;
    try {
      status = (await isMerged(folderPath, branch, refsRefreshed, prPromise)) ? " ✅" : " ⛔";
    } catch {
      status = " ⛔";
    }
    const prTitle = (await prPromise)?.title;
    return { branch, status, ...(prTitle && { prTitle }) };
  } catch {
    return null;
  }
}

try {
  const folders = readdirSync(CODE_DIR).filter(
    (name) => INBOXMONSTER.test(name) && statSync(join(CODE_DIR, name)).isDirectory()
  );
  const refsRefreshed = await refreshRemoteRefs();
  const statuses = await Promise.all(folders.map((folder) => folderStatus(folder, refsRefreshed)));

  const result = {};
  folders.forEach((folder, i) => {
    if (statuses[i]) result[folder] = statuses[i];
  });

  const tmp = `${CACHE_FILE}.${process.pid}.tmp`;
  writeFileSync(tmp, JSON.stringify({ folders: result }, null, 2));
  renameSync(tmp, CACHE_FILE);
} finally {
  try {
    unlinkSync(LOCK_FILE);
  } catch {}
}
