import alfy from "alfy";
import { stringSimilarity } from "string-similarity-js";
import fs from "fs";
import os from "os";
import path from "path";

const items = fs
  .readFileSync(path.join(os.homedir(), ".aws", "credentials"), "utf8")
  .split(/\r?\n/)
  .filter((line) => line.startsWith("["))
  .map((line) => line.trim().slice(1, -1))
  .sort((a, b) => stringSimilarity(b, alfy.input) - stringSimilarity(a, alfy.input))
  .map((name) => ({ title: name, arg: name }));

alfy.output(items);
