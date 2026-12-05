import alfy from "alfy";
import { stringSimilarity } from "string-similarity-js";
import fs from "fs";
import os from "os";
import path from "path";

let currentProfile = "";

let items = fs
  .readFileSync(path.join(os.homedir(), ".aws", "credentials"), "utf8")
  .split(/\r?\n/)
  .filter((line) => line.trim())
  .reduce((acc, line) => {
    if (line.startsWith("[")) {
      currentProfile = line.slice(1, -1);

      acc.push({ name: currentProfile });
    } else {
      let [name, value] = line.split("=");

      acc.find((profile) => profile.name === currentProfile)[name.trim()] = value.trim();
    }

    return acc;
  }, [])
  .sort((a, b) => stringSimilarity(b.name, alfy.input) - stringSimilarity(a.name, alfy.input))
  .reduce(
    (acc, profile) =>
      acc.concat({
        title: profile.name,
        arg: profile.name,
      }),
    []
  );

alfy.output(items);
