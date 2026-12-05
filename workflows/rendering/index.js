import alfy from "alfy";
import { devices } from "/Users/keunbae/code/rendering-ios/dev/devices.js";
import { stringSimilarity } from "string-similarity-js";

let items = [
  ...Object.entries(devices).reduce(
    (acc, [key, value]) => acc.add(`${value.server}|${value.server}`).add(`${key}|${value.server}`),
    new Set()
  ),
]
  .map((item) => item.split("|"))
  .map((item) => ({
    device: item[0],
    server: item[1],
  }))
  .sort((a, b) => stringSimilarity(b.device, alfy.input) - stringSimilarity(a.device, alfy.input))
  .reduce(
    (acc, device) =>
      acc.concat({
        title: device.device,
        arg: device.server,
      }),
    []
  );

alfy.output(items);
