-- 単語帳の背表紙の写真（オーナー 2026-12-06「背表紙もスキャンして、そのまま背表紙に、スキャンしたものを使えるようにして、
-- ただ背表紙は曲がったりすることがあるから読み込んでちゃんと修正してほしい」）。
--
-- spine_path: 本人が撮った背表紙の写真（傾き・遠近・曲がりを端末で直した細長い絵）。表紙（cover_path）と同じく本人の置き場所の中、
-- 本人にだけ見える。null なら今までどおり布の背表紙（色と題）。本棚の「背表紙」の並べ方で出す（iOS `BookSpineView`）。
-- 足すだけの変更 — 今のアプリは読まない。
alter table public.books add column if not exists spine_path text check (spine_path is null or char_length(spine_path) <= 512);
