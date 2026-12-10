create extension if not exists pgcrypto;
create type public.game_status as enum ('draft','running','paused','finished');
create type public.submission_status as enum ('active','undone','invalid');

create table public.games (
 id uuid primary key default gen_random_uuid(), host_id uuid not null references auth.users(id) on delete cascade,
 room_code text not null unique, event_name text not null, prompts jsonb not null default '[]'::jsonb,
 status public.game_status not null default 'draft', duration_seconds integer not null default 7200 check(duration_seconds>0),
 started_at timestamptz, deadline_at timestamptz, remaining_seconds integer, paused_at timestamptz, ended_at timestamptz,
 winner_participant_id uuid, allow_reuse boolean not null default true, require_match_confirmation boolean not null default false,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 check(jsonb_typeof(prompts)='array' and jsonb_array_length(prompts)<=16)
);
create table public.participants (
 id uuid primary key default gen_random_uuid(), game_id uuid not null references public.games(id) on delete cascade,
 display_name text not null check(length(display_name) between 1 and 60), player_code text not null,
 participant_token_hash text not null, joined_at timestamptz not null default now(), last_active_at timestamptz not null default now(),
 removed_at timestamptz, unique(game_id,player_code), unique(id,game_id)
);
create table public.bingo_cards (
 id uuid primary key default gen_random_uuid(), game_id uuid not null references public.games(id) on delete cascade,
 participant_id uuid not null unique references public.participants(id) on delete cascade,
 shuffled_prompt_ids jsonb not null check(jsonb_typeof(shuffled_prompt_ids)='array' and jsonb_array_length(shuffled_prompt_ids)=16),
 created_at timestamptz not null default now()
);
create table public.bingo_submissions (
 id uuid primary key default gen_random_uuid(), game_id uuid not null references public.games(id) on delete cascade,
 prompt_id integer not null check(prompt_id between 0 and 15),
 submitting_participant_id uuid not null references public.participants(id),
 matched_participant_id uuid not null references public.participants(id),
 status public.submission_status not null default 'active', submitted_at timestamptz not null default now(),
 confirmed_at timestamptz, undone_at timestamptz,
 check(submitting_participant_id<>matched_participant_id)
);
create table public.game_events (
 id bigint generated always as identity primary key, game_id uuid not null references public.games(id) on delete cascade,
 actor_id uuid, event_type text not null, event_data jsonb not null default '{}'::jsonb, created_at timestamptz not null default now()
);
create table public.timer_extensions (
 id bigint generated always as identity primary key, game_id uuid not null references public.games(id) on delete cascade,
 seconds_added integer not null check(seconds_added>0), actor_id uuid not null references auth.users(id), created_at timestamptz not null default now()
);
alter table public.games add constraint games_winner_fk foreign key(winner_participant_id) references public.participants(id);
create index participants_game_idx on public.participants(game_id) where removed_at is null;
create unique index one_active_submission_per_prompt on public.bingo_submissions(game_id,submitting_participant_id,prompt_id) where status='active';
create index submissions_prompt_match_idx on public.bingo_submissions(game_id,prompt_id,matched_participant_id) where status='active';
create index submissions_submitter_idx on public.bingo_submissions(submitting_participant_id,prompt_id);
create index game_events_game_idx on public.game_events(game_id,created_at desc);

create or replace function public.shuffle_16(a jsonb) returns jsonb language plpgsql immutable as $$
declare v jsonb:=a; i integer; j integer; tmp jsonb;
begin
 if jsonb_typeof(a)<>'array' or jsonb_array_length(a)<>16 then raise exception 'Exactly 16 prompts required'; end if;
 for i in reverse 15..1 loop j:=floor(random()*(i+1))::int; tmp:=v->i; v:=jsonb_set(v,array[i::text],v->j); v:=jsonb_set(v,array[j::text],tmp); end loop;
 return v;
end $$;

create or replace function public.host_create_game(p_event_name text,p_prompts jsonb,p_duration_seconds integer,p_allow_reuse boolean default true,p_require_confirmation boolean default false)
returns jsonb language plpgsql security definer set search_path=public as $$
declare g public.games; p text; seen text[]:='{}'; code text;
begin
 if auth.uid() is null then raise exception 'Host authentication required'; end if;
 if length(trim(p_event_name)) not between 1 and 100 then raise exception 'Event name must be 1–100 characters'; end if;
 if jsonb_typeof(p_prompts)<>'array' or jsonb_array_length(p_prompts)<>16 then raise exception 'Exactly 16 prompts required'; end if;
 for p in select jsonb_array_elements_text(p_prompts) loop
  if length(trim(p))=0 or length(p)>120 then raise exception 'Prompts must be 1–120 characters'; end if;
  if lower(trim(p))=any(seen) then raise exception 'Duplicate prompts are not allowed'; end if;
  seen:=array_append(seen,lower(trim(p)));
 end loop;
 if p_duration_seconds<60 or p_duration_seconds>604800 then raise exception 'Duration must be between 1 minute and 7 days'; end if;
 code:=upper(substr(encode(gen_random_bytes(5),'hex'),1,8));
 insert into games(host_id,room_code,event_name,prompts,duration_seconds,allow_reuse,require_match_confirmation)
 values(auth.uid(),code,trim(p_event_name),p_prompts,p_duration_seconds,p_allow_reuse,p_require_confirmation) returning * into g;
 insert into game_events(game_id,actor_id,event_type,event_data) values(g.id,auth.uid(),'game_created',jsonb_build_object('room_code',code));
 return jsonb_build_object('id',g.id,'room_code',g.room_code,'event_name',g.event_name,'status',g.status);
end $$;

create or replace function public.host_start_game(p_game_id uuid) returns jsonb language plpgsql security definer set search_path=public as $$
declare g games;
begin
 select * into g from games where id=p_game_id and host_id=auth.uid() for update;
 if not found then raise exception 'Game not found'; end if;
 if g.status<>'draft' then raise exception 'Only draft games can start'; end if;
 if jsonb_array_length(g.prompts)<>16 then raise exception 'Exactly 16 prompts required'; end if;
 update games set status='running',started_at=now(),deadline_at=now()+make_interval(secs=>duration_seconds),updated_at=now() where id=p_game_id;
 insert into game_events(game_id,actor_id,event_type) values(p_game_id,auth.uid(),'game_started');
 return jsonb_build_object('status','running','started_at',now(),'deadline_at',now()+make_interval(secs=>g.duration_seconds));
end $$;

create or replace function public.join_game(p_room_code text,p_display_name text) returns jsonb language plpgsql security definer set search_path=public as $$
declare g games; pid uuid; raw_token text; v_player_code text; order_ids jsonb;
begin
 select * into g from games where room_code=upper(trim(p_room_code)) and status in ('draft','running','paused');
 if not found then raise exception 'Room not found or closed'; end if;
 if length(trim(p_display_name)) not between 1 and 60 then raise exception 'Name must be 1–60 characters'; end if;
 raw_token:=encode(gen_random_bytes(32),'hex');\n loop v_player_code:='HB-'||upper(substr(encode(gen_random_bytes(8),'hex'),1,8)); exit when not exists(select 1 from participants where game_id=g.id and participants.player_code=v_player_code); end loop;
 insert into participants(game_id,display_name,player_code,participant_token_hash) values(g.id,trim(p_display_name),v_player_code,encode(digest(raw_token,'sha256'),'hex')) returning id into pid;
 select jsonb_agg(x order by random()) into order_ids from generate_series(0,15) x;
 insert into bingo_cards(game_id,participant_id,shuffled_prompt_ids) values(g.id,pid,order_ids);
 insert into game_events(game_id,actor_id,event_type,event_data) values(g.id,pid,'participant_joined',jsonb_build_object('display_name',trim(p_display_name)));
 return jsonb_build_object('participant_id',pid,'player_code',v_player_code,'session_token',raw_token,'event_name',g.event_name,'room_code',g.room_code,'prompts',g.prompts,'card_order',order_ids,'status',g.status,'deadline_at',g.deadline_at,'duration_seconds',g.duration_seconds);
end $$;

create or replace function public.player_state(p_token text) returns jsonb language plpgsql security definer set search_path=public as $$
declare p participants; g games; c bingo_cards; subs jsonb;
begin
 select * into p from participants where participant_token_hash=encode(digest(p_token,'sha256'),'hex') and removed_at is null;
 if not found then raise exception 'Invalid participant session'; end if;
 update games set status='finished',ended_at=coalesce(ended_at,deadline_at),updated_at=now() where id=p.game_id and status='running' and deadline_at<=now();
 select * into g from games where id=p.game_id; select * into c from bingo_cards where participant_id=p.id;
 select coalesce(jsonb_agg(jsonb_build_object('prompt_id',prompt_id,'matched_name',m.display_name,'matched_code',m.player_code,'submitted_at',s.submitted_at) order by prompt_id),'[]'::jsonb)
 into subs from bingo_submissions s join participants m on m.id=s.matched_participant_id where s.submitting_participant_id=p.id and s.status='active';
 update participants set last_active_at=now() where id=p.id;
 return jsonb_build_object('participant_id',p.id,'display_name',p.display_name,'player_code',p.player_code,'event_name',g.event_name,'room_code',g.room_code,'prompts',g.prompts,'card_order',c.shuffled_prompt_ids,'submissions',subs,'status',g.status,'deadline_at',g.deadline_at,'remaining_seconds',g.remaining_seconds,'winner',g.winner_participant_id=p.id);
end $$;

create or replace function public.submit_match(p_token text,p_prompt_id integer,p_matched_code text) returns jsonb language plpgsql security definer set search_path=public as $$
declare p participants; m participants; g games; n integer; win boolean:=false;
begin
 select * into p from participants where participant_token_hash=encode(digest(p_token,'sha256'),'hex') and removed_at is null;
 if not found then raise exception 'Invalid participant session'; end if;
 select * into g from games where id=p.game_id for update;
 if g.status<>'running' or now()>=g.deadline_at then raise exception 'Game is not accepting submissions'; end if;
 if p_prompt_id<0 or p_prompt_id>15 then raise exception 'Invalid prompt'; end if;
 select * into m from participants where game_id=p.game_id and player_code=upper(trim(p_matched_code)) and removed_at is null;
 if not found then raise exception 'Invalid player code'; end if;
 if m.id=p.id then raise exception 'You cannot select yourself'; end if;
 if not g.allow_reuse and exists(select 1 from bingo_submissions where submitting_participant_id=p.id and matched_participant_id=m.id and status='active') then raise exception 'This person has already been used on your card'; end if;
 insert into bingo_submissions(game_id,prompt_id,submitting_participant_id,matched_participant_id,status,confirmed_at)
 values(g.id,p_prompt_id,p.id,m.id,'active',case when g.require_match_confirmation then null else now() end);
 insert into game_events(game_id,actor_id,event_type,event_data) values(g.id,p.id,'match_submitted',jsonb_build_object('prompt_id',p_prompt_id));
 select count(*) into n from bingo_submissions where submitting_participant_id=p.id and status='active';
 if n=16 and g.winner_participant_id is null then
  update games set winner_participant_id=p.id,ended_at=now(),status='finished',updated_at=now() where id=g.id and winner_participant_id is null;
  win:=found;
  if win then insert into game_events(game_id,actor_id,event_type,event_data) values(g.id,p.id,'blackout',jsonb_build_object('completed_at',now(),'valid_matches',16)); end if;
 end if;
 return jsonb_build_object('success',true,'completed',n,'blackout',win,'winner',win);
exception when unique_violation then raise exception 'This square has already been completed';
end $$;

create or replace function public.host_prompt_rankings(p_game_id uuid,p_prompt_id integer default null)
returns jsonb language plpgsql security definer set search_path=public as $$
declare result jsonb;
begin
 if not exists(select 1 from games where id=p_game_id and host_id=auth.uid()) then raise exception 'Not authorized'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('prompt_id',x.prompt_id,'prompt',g.prompts->x.prompt_id,'total_submissions',x.total,'rankings',x.rankings) order by x.prompt_id),'[]'::jsonb)
 into result
 from (
  select i as prompt_id,
   (select count(*) from bingo_submissions s where s.game_id=p_game_id and s.prompt_id=i and s.status='active') as total,
   (select coalesce(jsonb_agg(jsonb_build_object('participant_id',z.participant_id,'name',z.display_name,'selections',z.selections,'percentage',round(z.selections*100.0/nullif((select count(*) from bingo_submissions s2 where s2.game_id=p_game_id and s2.prompt_id=i and s2.status='active'),0),1)) order by z.selections desc,z.last_at asc),'[]'::jsonb)
    from (select m.id participant_id,m.display_name,count(*) selections,max(s.submitted_at) last_at
     from bingo_submissions s join participants m on m.id=s.matched_participant_id
     where s.game_id=p_game_id and s.prompt_id=i and s.status='active'
     group by m.id,m.display_name) z) as rankings
  from generate_series(0,15) i
  where p_prompt_id is null or i=p_prompt_id
 ) x cross join games g where g.id=p_game_id;
 return result;
end $$;

create or replace function public.host_undo_match(p_game_id uuid,p_submission_id uuid) returns jsonb language plpgsql security definer set search_path=public as $$
begin
 if not exists(select 1 from games where id=p_game_id and host_id=auth.uid()) then raise exception 'Not authorized'; end if;
 update bingo_submissions set status='undone',undone_at=now() where id=p_submission_id and game_id=p_game_id and status='active';
 if not found then raise exception 'Active submission not found'; end if;
 insert into game_events(game_id,actor_id,event_type,event_data) values(p_game_id,auth.uid(),'match_undone',jsonb_build_object('submission_id',p_submission_id));
 return jsonb_build_object('success',true);
end $$;

create or replace function public.host_set_timer(p_game_id uuid,p_action text,p_seconds integer default null) returns jsonb language plpgsql security definer set search_path=public as $$
declare g games; rem integer;
begin
 select * into g from games where id=p_game_id and host_id=auth.uid() for update;
 if not found then raise exception 'Game not found'; end if;
 if p_action='pause' and g.status='running' then
  rem:=greatest(0,ceil(extract(epoch from(g.deadline_at-now())))::int);
  update games set status='paused',remaining_seconds=rem,paused_at=now(),updated_at=now() where id=p_game_id;
 elsif p_action='resume' and g.status='paused' then
  update games set status='running',deadline_at=now()+make_interval(secs=>g.remaining_seconds),paused_at=null,updated_at=now() where id=p_game_id;
 elsif p_action='extend' and g.status in ('running','paused') and p_seconds between 1 and 604800 then
  if g.status='running' then update games set deadline_at=deadline_at+make_interval(secs=>p_seconds),duration_seconds=duration_seconds+p_seconds where id=p_game_id;
  else update games set remaining_seconds=remaining_seconds+p_seconds,duration_seconds=duration_seconds+p_seconds where id=p_game_id; end if;
  insert into timer_extensions(game_id,seconds_added,actor_id) values(p_game_id,p_seconds,auth.uid());
 elsif p_action='end' and g.status in ('running','paused') then
  update games set status='finished',ended_at=now(),updated_at=now() where id=p_game_id;
 else raise exception 'Invalid timer action for current game state'; end if;
 insert into game_events(game_id,actor_id,event_type,event_data) values(p_game_id,auth.uid(),'timer_'||p_action,jsonb_build_object('seconds',p_seconds));
 return jsonb_build_object('success',true);
end $$;

alter table public.games enable row level security;
alter table public.participants enable row level security;
alter table public.bingo_cards enable row level security;
alter table public.bingo_submissions enable row level security;
alter table public.game_events enable row level security;
alter table public.timer_extensions enable row level security;
create policy "hosts manage own games" on public.games for all to authenticated using(host_id=auth.uid()) with check(host_id=auth.uid());
create policy "hosts read participants" on public.participants for select to authenticated using(exists(select 1 from games g where g.id=game_id and g.host_id=auth.uid()));
create policy "hosts read cards" on public.bingo_cards for select to authenticated using(exists(select 1 from games g where g.id=game_id and g.host_id=auth.uid()));
create policy "hosts read submissions" on public.bingo_submissions for select to authenticated using(exists(select 1 from games g where g.id=game_id and g.host_id=auth.uid()));
create policy "hosts read events" on public.game_events for select to authenticated using(exists(select 1 from games g where g.id=game_id and g.host_id=auth.uid()));
create policy "hosts read timer extensions" on public.timer_extensions for select to authenticated using(exists(select 1 from games g where g.id=game_id and g.host_id=auth.uid()));
revoke all on public.participants,public.bingo_cards,public.bingo_submissions,public.game_events,public.timer_extensions from anon,authenticated;
grant select on public.games to authenticated;
grant select on public.participants,public.bingo_cards,public.bingo_submissions,public.game_events,public.timer_extensions to authenticated;
grant execute on function public.host_create_game(text,jsonb,integer,boolean,boolean) to authenticated;
grant execute on function public.host_start_game(uuid) to authenticated;
grant execute on function public.join_game(text,text) to anon,authenticated;
grant execute on function public.player_state(text) to anon,authenticated;
grant execute on function public.submit_match(text,integer,text) to anon,authenticated;
grant execute on function public.host_prompt_rankings(uuid,integer) to authenticated;
grant execute on function public.host_undo_match(uuid,uuid) to authenticated;
grant execute on function public.host_set_timer(uuid,text,integer) to authenticated;
alter publication supabase_realtime add table public.games,public.participants,public.bingo_submissions,public.game_events;

create or replace function public.identify_player(p_room_code text,p_player_code text) returns jsonb language plpgsql security definer set search_path=public as $$
declare p participants; g games;
begin
 select * into g from games where room_code=upper(trim(p_room_code));
 if not found then raise exception 'Game not found'; end if;
 select * into p from participants where game_id=g.id and player_code=upper(trim(p_player_code)) and removed_at is null;
 if not found then raise exception 'Player not found'; end if;
 return jsonb_build_object('display_name',p.display_name,'player_code',p.player_code,'event_name',g.event_name,'room_code',g.room_code);
end $$;
grant execute on function public.identify_player(text,text) to anon,authenticated;

create or replace function public.host_expire_game(p_game_id uuid) returns jsonb language plpgsql security definer set search_path=public as $$
declare changed boolean:=false;
begin
 if not exists(select 1 from games where id=p_game_id and host_id=auth.uid()) then raise exception 'Not authorized'; end if;
 update games set status='finished',ended_at=coalesce(ended_at,deadline_at),updated_at=now()
 where id=p_game_id and status='running' and deadline_at<=now();
 changed:=found;
 return jsonb_build_object('expired',changed);
end $$;
grant execute on function public.host_expire_game(uuid) to authenticated;

create or replace function public.presentation_info(p_room_code text) returns jsonb language plpgsql security definer set search_path=public as $$
declare g games; n integer;
begin
 select * into g from games where room_code=upper(trim(p_room_code));
 if not found then raise exception 'Game not found'; end if;
 select count(*) into n from participants where game_id=g.id and removed_at is null;
 return jsonb_build_object('event_name',g.event_name,'room_code',g.room_code,'status',g.status,'participant_count',n,'deadline_at',g.deadline_at,'duration_seconds',g.duration_seconds);
end $$;
grant execute on function public.presentation_info(text) to anon,authenticated;
