-- 学習のコース（オーナー 2026-12-09〜10。計画は docs/evolution/mtc-course.md）。足すだけ。
-- 2026-12-09 に本番へ流した（本番の記録の版 20261209170641。流す前に begin … rollback で全部を試した）。
--
-- 学習者が自分の教科書で進む道: Level（1〜6）→ 冊（1-1・1-2・1-3）→ 課 → 段（単語・文法・本文・作文・課のテスト）。
-- 段の小テストに合格すると次の段、課のテストで次の課、レベルのテストで次のレベルが開く。
--
-- 1) course_items: 課の中身。`source` は学習者の教科書から読んだ材料（語と番号・型の名前・本文の文）、`body` は
--    そこからアプリが作った物（解説・ドリル・問題。作り直せる）。**本人だけが読める**（教科書の中身を、共有の表・
--    ほかの人に出さない）。
-- 2) course_attempts: 学習者が受けた小テスト・テスト・作文・聽寫の結果（消さない。作り直しでは消えない）。鍵は
--    ここの合格から計算する。
-- 3) learner_words: 「習った語の帳面」の軽い行（解説カードを作らずに登録する語: 巻末の索引・「知っている」と
--    答えた語）。例文・問題を「習った語だけ」で作る時に読む。
-- 4) books.course_level / course_part: その単語帳がどの冊か（當代 1-1 なら 1 と 1）。

create table if not exists public.course_items (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  level smallint not null check (level between 1 and 6),
  part smallint not null check (part between 1 and 3),
  -- 0 は冊そのもの（題・索引）。
  lesson smallint not null check (lesson between 0 and 40),
  kind text not null check (kind in ('lesson', 'words', 'grammar', 'passage', 'activity', 'dictation', 'quiz', 'test', 'pack')),
  key text not null check (char_length(key) between 1 and 80),
  position integer not null default 0,
  source jsonb check (source is null or pg_column_size(source) <= 262144),
  body jsonb check (body is null or pg_column_size(body) <= 262144),
  status text not null default 'pending' check (status in ('pending', 'ready', 'failed')),
  version smallint not null default 1,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (user_id, level, part, lesson, kind, key)
);
create index if not exists course_items_lesson_idx on public.course_items (user_id, level, part, lesson, position);

create table if not exists public.course_attempts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  level smallint not null check (level between 1 and 6),
  -- 0 はレベルのテスト（冊をまたぐ）。
  part smallint not null check (part between 0 and 3),
  lesson smallint not null check (lesson between 0 and 40),
  step text not null check (step in ('words', 'grammar', 'passage', 'writing', 'lesson_test', 'level_test', 'dictation', 'unlock')),
  score smallint check (score is null or score between 0 and 100),
  passed boolean not null default false,
  body jsonb check (body is null or pg_column_size(body) <= 262144),
  created_at timestamptz not null default now()
);
create index if not exists course_attempts_lesson_idx on public.course_attempts (user_id, level, part, lesson, created_at desc);

create table if not exists public.learner_words (
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  headword text not null check (char_length(headword) between 1 and 12),
  status text not null default 'known' check (status in ('known', 'unknown')),
  source text not null default 'self' check (source in ('index', 'course', 'self', 'assumed')),
  level smallint check (level is null or level between 1 and 6),
  part smallint check (part is null or part between 1 and 3),
  lesson smallint check (lesson is null or lesson between 0 and 40),
  number smallint,
  reading text check (reading is null or char_length(reading) <= 80),
  gloss text check (gloss is null or char_length(gloss) <= 200),
  uses integer not null default 0,
  last_used_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (user_id, headword)
);

alter table public.books add column if not exists course_level smallint check (course_level is null or course_level between 1 and 6);
alter table public.books add column if not exists course_part smallint check (course_part is null or course_part between 1 and 3);

alter table public.course_items enable row level security;
alter table public.course_attempts enable row level security;
alter table public.learner_words enable row level security;

-- 本人の行だけを読み書きできる（books と同じ決まり）。
create policy "course items are read by their owner" on public.course_items
  for select to authenticated using (user_id = auth.uid());
create policy "course items are made by their owner" on public.course_items
  for insert to authenticated with check (user_id = auth.uid());
create policy "course items are changed by their owner" on public.course_items
  for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy "course items are deleted by their owner" on public.course_items
  for delete to authenticated using (user_id = auth.uid());

create policy "course attempts are read by their owner" on public.course_attempts
  for select to authenticated using (user_id = auth.uid());
create policy "course attempts are made by their owner" on public.course_attempts
  for insert to authenticated with check (user_id = auth.uid());
create policy "course attempts are deleted by their owner" on public.course_attempts
  for delete to authenticated using (user_id = auth.uid());

create policy "learner words are read by their owner" on public.learner_words
  for select to authenticated using (user_id = auth.uid());
create policy "learner words are made by their owner" on public.learner_words
  for insert to authenticated with check (user_id = auth.uid());
create policy "learner words are changed by their owner" on public.learner_words
  for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy "learner words are deleted by their owner" on public.learner_words
  for delete to authenticated using (user_id = auth.uid());

grant select, insert, update, delete on public.course_items to authenticated;
grant select, insert, delete on public.course_attempts to authenticated;
grant select, insert, update, delete on public.learner_words to authenticated;
