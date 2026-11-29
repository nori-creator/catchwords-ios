-- 文字で撮る単語帳（オーナー決定 2026-11-28〜29）。
--
-- 1) books: 単語帳1冊（撮った頁ごとに1冊、名前は頁の見出しから。前の冊にまとめることもできる）。
--    表紙は本人が撮った写真か色（本人にだけ見える。cover_path は本人の置き場所の中）。exam_date は聽寫の日。
-- 2) book_entries: 冊の中の1語。語そのものは今までと同じ stickers の行（1人1語に1行。図鑑にもある語は
--    その行を指す）。crop_path はその語の所の文字の切り抜き（頁の写真全体はサーバーに上げない）。
-- 3) stickers.capture_type に 'scan'（文字で撮った語）を足す。図鑑・ホームのアルバム・地図には出さず、
--    単語帳と単語帳の復習に出す（iOS）。
--
-- 古い Web の wordbooks / wordbook_entries は使わない（CLAUDE.md「過去に作って消した物は使わない」）。

create table if not exists public.books (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  title text not null check (char_length(title) between 1 and 80),
  cover_path text check (cover_path is null or char_length(cover_path) <= 512),
  cover_color text check (cover_color is null or cover_color ~ '^#[0-9A-Fa-f]{6}$'),
  -- 聽寫の日（オーナー 2026-11-29「MTC の授業に聽寫はある」）。前日は「聽寫の練習」、新しい語は前倒し。
  exam_date date,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists books_user_idx on public.books (user_id, created_at desc);

create table if not exists public.book_entries (
  id uuid primary key default gen_random_uuid(),
  book_id uuid not null references public.books (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  sticker_id uuid not null references public.stickers (id) on delete cascade,
  crop_path text check (crop_path is null or char_length(crop_path) <= 512),
  position integer not null default 0,
  created_at timestamptz not null default now(),
  unique (book_id, sticker_id)
);
create index if not exists book_entries_user_idx on public.book_entries (user_id);
create index if not exists book_entries_book_idx on public.book_entries (book_id, position);
create index if not exists book_entries_sticker_idx on public.book_entries (sticker_id);

alter table public.books enable row level security;
alter table public.book_entries enable row level security;

-- 本人の冊・語だけを読み書きできる。
create policy "books are read by their owner" on public.books
  for select to authenticated using (user_id = auth.uid());
create policy "books are made by their owner" on public.books
  for insert to authenticated with check (user_id = auth.uid());
create policy "books are changed by their owner" on public.books
  for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy "books are deleted by their owner" on public.books
  for delete to authenticated using (user_id = auth.uid());

-- 冊の語は、本人の冊に本人の語（stickers）だけを入れられる。
create policy "book entries are read by their owner" on public.book_entries
  for select to authenticated using (user_id = auth.uid());
create policy "book entries are added by their owner" on public.book_entries
  for insert to authenticated with check (
    user_id = auth.uid()
    and exists (select 1 from public.books b where b.id = book_id and b.user_id = auth.uid())
    and exists (select 1 from public.stickers s where s.id = sticker_id and s.user_id = auth.uid())
  );
-- 変える時も、本人の冊・本人の語だけを指せる（足す時と同じ確かめ。直接 PostgREST で他人の id を指させない）。
create policy "book entries are changed by their owner" on public.book_entries
  for update to authenticated using (user_id = auth.uid()) with check (
    user_id = auth.uid()
    and exists (select 1 from public.books b where b.id = book_id and b.user_id = auth.uid())
    and exists (select 1 from public.stickers s where s.id = sticker_id and s.user_id = auth.uid())
  );
create policy "book entries are deleted by their owner" on public.book_entries
  for delete to authenticated using (user_id = auth.uid());

grant select, insert, update, delete on public.books to authenticated;
grant select, insert, update, delete on public.book_entries to authenticated;

alter table public.stickers drop constraint if exists stickers_capture_type_check;
alter table public.stickers add constraint stickers_capture_type_check
  check (capture_type = any (array['photo'::text, 'text'::text, 'voice'::text, 'scan'::text]));

-- 4) writing_levels: 書く問題（④）の字ごとの段（1 なぞる・2 始点だけ・3 何も無し・4 聽寫。オーナー 2026-11-29
--    「覚え具合は字ごと」）。端末を替えても続きから書けるように、本人の行として持つ。
create table if not exists public.writing_levels (
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  ch text not null check (char_length(ch) between 1 and 2),
  level smallint not null check (level between 1 and 4),
  updated_at timestamptz not null default now(),
  primary key (user_id, ch)
);

alter table public.writing_levels enable row level security;

create policy "writing levels are read by their owner" on public.writing_levels
  for select to authenticated using (user_id = auth.uid());
create policy "writing levels are written by their owner" on public.writing_levels
  for insert to authenticated with check (user_id = auth.uid());
create policy "writing levels are changed by their owner" on public.writing_levels
  for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy "writing levels are deleted by their owner" on public.writing_levels
  for delete to authenticated using (user_id = auth.uid());

grant select, insert, update, delete on public.writing_levels to authenticated;

-- 5) review_history.source: どこで答えたか（'dex' 図鑑の復習・'book' 単語帳の復習）。1日の数は図鑑と単語帳それぞれに
--    数える（CLAUDE.md「review_daily_limit は図鑑と単語帳それぞれに効く」）。今までの行と、今のアプリ（送らない）は 'dex'。
alter table public.review_history add column if not exists source text not null default 'dex';
alter table public.review_history drop constraint if exists review_history_source_check;
alter table public.review_history add constraint review_history_source_check check (source in ('dex', 'book'));

-- 6) word_pictures: 単語の絵（Pro。オーナー 2026-11-29「すべての単語に画像」— すべての品詞）。語ごとに1回作り、全員で共有する
--    （絵に字は入れない。字と意味はアプリが重ねる）。読むのも書くのもサーバーの鍵だけ（`word-pictures.functions.ts`）— Pro の人に
--    だけ期限付きの URL を渡す（無料の人には見せない）。絵そのものは stickers の置き場所の shared/word-pictures/ の下。
create table if not exists public.word_pictures (
  id uuid primary key default gen_random_uuid(),
  language text not null,
  headword text not null check (char_length(headword) between 1 and 20),
  kind text not null check (kind in ('one', 'panels')),
  captions jsonb not null default '[]'::jsonb,
  plan jsonb,
  path text not null,
  model text,
  created_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (language, headword)
);
alter table public.word_pictures enable row level security;
-- 決まり（policy）は作らない: authenticated からは読めも書けもしない。
