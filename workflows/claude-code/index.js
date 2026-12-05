import alfy from "alfy";
import { Fzf } from "fzf";
import { codeFolderItems } from "../lib/code-folders.js";

const items = codeFolderItems();

let result;

if (alfy.input === "re" || alfy.input === "ren") {
  result = [
    { title: "rendering-ios", arg: "/Users/keunbae/code/rendering-ios" },
    { title: "rendering-extension", arg: "/Users/keunbae/code/rendering-extension" },
  ];
} else if (alfy.input) {
  // Match on the title so a branch name finds its inboxmonster folder.
  const fzf = new Fzf(items, { selector: (item) => item.title });
  result = fzf.find(alfy.input).map((entry) => entry.item);
} else {
  result = items;
}

alfy.output(result);
