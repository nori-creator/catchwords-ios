/**
 * Common Voice zh-TW の文に、字ごとの台湾の読みと声調を付ける（AI の層の学習データの下ごしらえ）。
 *
 * 読みはアプリの例文と同じ道具で決める（`server/src/lib/sentence-readings.server.ts`: pinyin-pro ＋ 教育部の台湾の読み）。
 * 声調は辞書の字ごとの声調。言う声調（変調）は Python の `tone_sandhi.py` で付ける（Swift の ToneSandhi と同じ決まり）。
 *
 * 使い方（server フォルダで）:
 *   npx esbuild ../ml/pronunciation/label_sentences.ts --bundle --platform=node --format=esm --outfile=/tmp/label.mjs
 *   node /tmp/label.mjs < validated.tsv > labels.jsonl
 *
 * 入力: Common Voice の TSV（1 行目が見出し。`path` と `sentence` の列を使う）。
 * 出力: 1 行 1 クリップの JSON — {"path", "client_id", "sentence", "chars": [{"char", "pinyin", "tone"}]}。
 *       読めない漢字があるクリップは出さない（分からない物で学ばせない）。
 */
import { readFileSync } from "node:fs";
import { readSentence } from "../../server/src/lib/sentence-readings.server";

const MARKS: Record<string, number> = {
  ā: 1, ē: 1, ī: 1, ō: 1, ū: 1, ǖ: 1,
  á: 2, é: 2, í: 2, ó: 2, ú: 2, ǘ: 2,
  ǎ: 3, ě: 3, ǐ: 3, ǒ: 3, ǔ: 3, ǚ: 3,
  à: 4, è: 4, ì: 4, ò: 4, ù: 4, ǜ: 4,
};

export function toneOf(pinyin: string): number {
  for (const c of pinyin.normalize("NFC")) if (MARKS[c]) return MARKS[c];
  return 5;
}

const HAN = /\p{Script=Han}/u;

function main() {
  const lines = readFileSync(0, "utf8").split(/\r?\n/).filter((l) => l.length > 0);
  const head = lines.shift()?.split("\t") ?? [];
  const col = (name: string) => head.indexOf(name);
  const [pathCol, sentenceCol, clientCol] = [col("path"), col("sentence"), col("client_id")];
  if (pathCol < 0 || sentenceCol < 0) throw new Error("path / sentence の列がありません");
  let kept = 0;
  let dropped = 0;
  for (const line of lines) {
    const cells = line.split("\t");
    const sentence = cells[sentenceCol] ?? "";
    const units = readSentence(sentence).filter((u) => HAN.test(u.char));
    if (units.length === 0 || units.some((u) => !u.pinyin)) {
      dropped++;
      continue;
    }
    const chars = units.map((u) => ({ char: u.char, pinyin: u.pinyin as string, tone: toneOf(u.pinyin as string) }));
    process.stdout.write(
      JSON.stringify({ path: cells[pathCol], client_id: clientCol >= 0 ? cells[clientCol] : null, sentence, chars }) + "\n",
    );
    kept++;
  }
  process.stderr.write(`kept ${kept}, dropped ${dropped} (unreadable characters)\n`);
}

main();
