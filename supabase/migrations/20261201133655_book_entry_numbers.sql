-- 単語帳の語の番号と、その番号の欄（オーナー 2026-12-01「単語帳をスキャンするときは数字も含めてスキャンしてその番号順に
-- 並べてほしい」「1から5まであって、その次にまた変わって1から20まである時がある…どっちの1が最初かっていうのを調べて
-- 正しく並べて」）。教科書の生詞の表は欄（引言・課文一・課文二…）ごとに 01 から数え直すので、番号だけでは並ばない。
--
-- number: 頁に印刷された番号（01 → 1）。番号の無い語（文章から読んだ語）は null。
-- section: その番号の欄の見出し（引言・課文一…）。頁に見出しが無い時は、同じ冊の前の頁の欄を継ぐ（iOS `BookOrder`）。
-- 並べ方は iOS（欄の順 → 番号 → 足した順。番号の無い語は後ろ）。足すだけの変更 — 今のアプリは読まない。
alter table public.book_entries add column if not exists number smallint check (number is null or number between 0 and 999);
alter table public.book_entries add column if not exists section text check (section is null or char_length(section) <= 20);
