import { homedir } from "os";
import { join } from "path";

export const CODE_DIR = join(homedir(), "code");
export const MAIN_REPO = join(CODE_DIR, "inboxmonster");
export const INBOXMONSTER = /^inboxmonster\d*$/;
export const CACHE_FILE = join(homedir(), "Library/Caches/launcher-branches.json");
export const LOCK_FILE = `${CACHE_FILE}.lock`;

export const branchLabel = (branch) => branch.replace(/^(feature|bug)[/_]/, "");
