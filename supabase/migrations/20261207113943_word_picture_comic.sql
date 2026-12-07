-- 単語の絵に4コマ（comic）を足す（オーナー 2026-12-07「はい　全てその通りですすめて」— 話の流れで意味が決まる語を 2×2 の
-- 4コマ1枚に描き、アプリが1コマずつ大きく出す。先に開発者だけ）。足すだけ: kind に 'comic' を許す。今ある行は変わらない。
-- 字幕の訳は plan.glosses（表示言語 → コマごとの訳）に置く（列は足さない）。
alter table public.word_pictures drop constraint if exists word_pictures_kind_check;
alter table public.word_pictures
  add constraint word_pictures_kind_check check (kind in ('one', 'panels', 'comic'));
