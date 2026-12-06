import alfy from "alfy";
import { devices } from "/Users/keunbae/code/rendering-ios/dev/devices.js";
import { stringSimilarity } from "string-similarity-js";

const items = [
  ...new Set(Object.entries(devices).flatMap(([key, { server }]) => [`${server}|${server}`, `${key}|${server}`])),
]
  .map((item) => item.split("|"))
  .sort(([a], [b]) => stringSimilarity(b, alfy.input) - stringSimilarity(a, alfy.input))
  .map(([device, server]) => ({ title: device, arg: server }));

alfy.output(items);
