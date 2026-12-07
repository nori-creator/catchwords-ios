/**
 * The app's own readings (pinyin-pro + the MOE dictionary's Taiwan readings) for Common Voice zh-TW's sentences,
 * one JSON line per sentence: {sentence, units: [{c: character, s: its simplified form, p: tone-marked pinyin|null}]}.
 * cv_prepare.py turns them into AISHELL-3's numbered pinyin.
 *
 *   cd server && npm ci
 *   NODE_PATH=$PWD/node_modules ./node_modules/.bin/esbuild ../tools/pronunciation-lab/cv_read.ts --bundle \
 *     --platform=node --format=esm --outfile=<scratch>/cv_read.mjs
 *   node <scratch>/cv_read.mjs <sentences.txt> <readings.jsonl>
 */
import { readFileSync, writeFileSync } from "node:fs";
import { Converter } from "opencc-js/t2cn";
import { readSentence } from "../../server/src/lib/sentence-readings.server";

const [inp, out] = process.argv.slice(2);
const toSimplified = Converter({ from: "tw", to: "cn" });
const lines = readFileSync(inp, "utf8").split("\n").filter(Boolean);
const rows = lines.map((sentence) =>
  JSON.stringify({
    sentence,
    units: readSentence(sentence).map((u) => {
      const one = [...toSimplified(u.char)];
      return { c: u.char, s: one.length === 1 ? one[0] : u.char, p: u.pinyin };
    }),
  }),
);
writeFileSync(out, rows.join("\n") + "\n");
console.log("read", rows.length);
