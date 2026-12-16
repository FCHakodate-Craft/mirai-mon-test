-- 既存のschema.sql実行済みプロジェクトに追加。登録データは削除しません。
begin;
create table if not exists public.miranoko_growth (
 profile_id uuid primary key references public.test_profiles(id) on delete cascade,
 started_at timestamptz not null default now(), points integer not null default 0 check(points>=0),
 kindness integer not null default 0, inspiration integer not null default 0, challenge integer not null default 0,
 stage text not null default 'baby' check(stage in ('baby','kids','adult')),
 shape text check(shape in ('round','square','triangle')),
 hunger integer not null default 50, mood integer not null default 50, energy integer not null default 50
);
create table if not exists public.miranoko_actions (
 profile_id uuid not null references public.test_profiles(id) on delete cascade,
 day date not null, action text not null, primary key(profile_id,day,action)
);
create table if not exists public.miranoko_visit_codes (
 code uuid primary key default gen_random_uuid(), valid_from timestamptz not null default now(),
 valid_until timestamptz not null, points integer not null check(points in(15,25)), enabled boolean not null default true,
 check(valid_until>valid_from)
);
alter table public.miranoko_growth enable row level security;
alter table public.miranoko_actions enable row level security;
alter table public.miranoko_visit_codes enable row level security;
revoke all on public.miranoko_growth,public.miranoko_actions,public.miranoko_visit_codes from public,anon,authenticated;
-- 以前のAPIから育成値を直接指定して登録できないよう、登録列を限定。
revoke insert,update,delete on public.test_profiles from authenticated;
grant insert(display_name) on public.test_profiles to authenticated;
-- 旧お世話APIが残っていても、新しい育成値の入口にはしない。
do $$ begin
 if to_regprocedure('public.care_for_test_monster(uuid,text)') is not null then
  execute 'revoke execute on function public.care_for_test_monster(uuid,text) from public,anon,authenticated';
 end if;
end $$;
create or replace function public.miranoko_action(p_profile uuid,p_action text default 'state',p_choice text default null,p_code uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare g public.miranoko_growth; d date; age_days integer; earned integer; max_trait integer; candidates text[]; selected_shape text;
begin
 if auth.uid() is null then raise exception 'ログインが必要です'; end if;
 -- プロフィール単位で全操作を直列化（同時押し・同時リクエストを含む）。
 perform 1 from public.test_profiles where id=p_profile and owner_id=auth.uid() for update;
 if not found then raise exception 'このみらのこは操作できません'; end if;
 insert into public.miranoko_growth(profile_id) values(p_profile) on conflict do nothing;
 select * into strict g from public.miranoko_growth where profile_id=p_profile for update;
 d:=(now() at time zone 'Asia/Tokyo')::date;
 age_days:=d-(g.started_at at time zone 'Asia/Tokyo')::date+1;
 if p_action in('food','play','exercise') then
  insert into public.miranoko_actions values(p_profile,d,p_action) on conflict do nothing;
  if not found then raise exception '今日のお世話はもうできています'; end if;
  g.points:=g.points+1;
  if p_action='food' then g.hunger:=least(100,g.hunger+20);
  elsif p_action='play' then g.mood:=least(100,g.mood+20);
  else g.energy:=least(100,g.energy+20); end if;
 elsif p_action in('personality','visit') then
  if p_choice is null or p_choice not in('round','square','triangle') then raise exception 'アイテムを選んでください'; end if;
  if p_action='visit' then
   select points into earned from public.miranoko_visit_codes where code=p_code and enabled and now()>=valid_from and now()<valid_until;
   if earned is null then raise exception '来館コードが無効、または期限切れです'; end if;
  else earned:=0; end if;
  insert into public.miranoko_actions values(p_profile,d,p_action) on conflict do nothing;
  if not found then raise exception '今日はもう受け取りました'; end if;
  g.points:=g.points+earned;
  if p_choice='round' then g.kindness:=g.kindness+case when p_action='visit' then 3 else 1 end;
  elsif p_choice='square' then g.inspiration:=g.inspiration+case when p_action='visit' then 3 else 1 end;
  else g.challenge:=g.challenge+case when p_action='visit' then 3 else 1 end; end if;
 elsif p_action='evolve' then
  if g.stage='baby' and g.points>=30 and age_days>=3 then
   max_trait:=greatest(g.kindness,g.inspiration,g.challenge); candidates:=array[]::text[];
   if g.kindness=max_trait then candidates:=array_append(candidates,'round'); end if;
   if g.inspiration=max_trait then candidates:=array_append(candidates,'square'); end if;
   if g.challenge=max_trait then candidates:=array_append(candidates,'triangle'); end if;
   if cardinality(candidates)=1 then selected_shape:=candidates[1];
   elsif p_choice=any(candidates) then selected_shape:=p_choice;
   else raise exception '同点の個性から進化先を選んでください'; end if;
   g.stage:='kids'; g.shape:=selected_shape;
  elsif g.stage='kids' and g.points>=120 and age_days>=14 then g.stage:='adult';
  else raise exception 'まだ進化の条件に達していません'; end if;
 elsif p_action<>'state' or p_action is null then raise exception '操作が正しくありません';
 end if;
 update public.miranoko_growth set points=g.points,kindness=g.kindness,inspiration=g.inspiration,challenge=g.challenge,
 stage=g.stage,shape=g.shape,hunger=g.hunger,mood=g.mood,energy=g.energy where profile_id=p_profile;
 return to_jsonb(g)||jsonb_build_object('age_days',age_days,'done',coalesce((select jsonb_agg(action) from public.miranoko_actions where profile_id=p_profile and day=d),'[]'::jsonb));
end $$;
revoke all on function public.miranoko_action(uuid,text,text,uuid) from public,anon;
grant execute on function public.miranoko_action(uuid,text,text,uuid) to authenticated;
-- 既存の名前を引き継ぎ、新しい育成は更新時点から開始。
insert into public.miranoko_growth(profile_id) select id from public.test_profiles on conflict do nothing;
commit;
