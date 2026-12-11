-- Human Bingo 3x3 schema. New isolated tables avoid leaking legacy 4x4 data.
create extension if not exists pgcrypto;

create table if not exists public.hb_events (
 id uuid primary key default gen_random_uuid(),
 host_id uuid not null references auth.users(id) on delete cascade,
 event_code text not null unique,
 event_name text not null check(length(trim(event_name)) between 1 and 100),
 status text not null default 'draft' check(status in ('draft','running','paused','ended')),
 prompts_locked boolean not null default false,
 created_at timestamptz not null default now(),
 started_at timestamptz,
 ended_at timestamptz
);
create table if not exists public.hb_prompts (
 id uuid primary key default gen_random_uuid(),
 event_id uuid not null references public.hb_events(id) on delete cascade,
 prompt_index smallint not null check(prompt_index between 0 and 7),
 label text not null check(length(trim(label)) between 1 and 120),
 category text not null check(category in ('mandatory','additional')),
 unique(event_id,prompt_index),
 unique(id,event_id)
);
create table if not exists public.hb_participants (
 id uuid primary key default gen_random_uuid(),
 event_id uuid not null references public.hb_events(id) on delete cascade,
 display_name text not null check(length(trim(display_name)) between 1 and 60),
 participant_code text not null,
 token_hash text not null,
 joined_at timestamptz not null default now(),
 unique(event_id,participant_code),
 unique(id,event_id),
 unique(token_hash)
);
create table if not exists public.hb_cards (
 participant_id uuid primary key,
 event_id uuid not null,
 layout jsonb not null check(jsonb_typeof(layout)='array' and jsonb_array_length(layout)=9),
 created_at timestamptz not null default now(),
 foreign key(participant_id,event_id) references public.hb_participants(id,event_id) on delete cascade
);
create table if not exists public.hb_selections (
 id uuid primary key default gen_random_uuid(),
 event_id uuid not null,
 participant_id uuid not null,
 prompt_id uuid not null,
 nominated_participant_id uuid not null,
 created_at timestamptz not null default now(),
 foreign key(participant_id,event_id) references public.hb_participants(id,event_id) on delete cascade,
 foreign key(nominated_participant_id,event_id) references public.hb_participants(id,event_id),
 foreign key(prompt_id,event_id) references public.hb_prompts(id,event_id),
 unique(participant_id,prompt_id),
 check(participant_id<>nominated_participant_id)
);
create table if not exists public.hb_winners (
 participant_id uuid primary key,
 event_id uuid not null references public.hb_events(id) on delete cascade,
 completed_at timestamptz not null default now(),
 foreign key(participant_id,event_id) references public.hb_participants(id,event_id) on delete cascade
);
create index if not exists hb_selections_rank_idx on public.hb_selections(event_id,prompt_id,nominated_participant_id);
create index if not exists hb_participants_event_idx on public.hb_participants(event_id,joined_at);

alter table public.hb_events enable row level security;
alter table public.hb_prompts enable row level security;
alter table public.hb_participants enable row level security;
alter table public.hb_cards enable row level security;
alter table public.hb_selections enable row level security;
alter table public.hb_winners enable row level security;
-- No direct browser table access. All player actions go through token-validated RPCs;
-- host reads are returned only by host-authenticated RPCs.
revoke all on public.hb_events,public.hb_prompts,public.hb_participants,public.hb_cards,public.hb_selections,public.hb_winners from anon,authenticated;

create or replace function public.hb_create_event(p_name text,p_prompts text[])
returns jsonb language plpgsql security definer set search_path=public as $$
declare e hb_events; i integer; code text;
begin
 if auth.uid() is null then raise exception 'Host sign-in required'; end if;
 if p_name is null or length(trim(p_name)) not between 1 and 100 then raise exception 'Event name required'; end if;
 if coalesce(array_length(p_prompts,1),0)<>8 then raise exception 'Exactly eight prompts required'; end if;
 for i in 1..8 loop
  if p_prompts[i] is null or length(trim(p_prompts[i])) not between 1 and 120 then raise exception 'Every prompt must contain 1–120 characters'; end if;
 end loop;
 loop code:=upper(substr(encode(gen_random_bytes(5),'hex'),1,8)); exit when not exists(select 1 from hb_events where event_code=code); end loop;
 insert into hb_events(host_id,event_code,event_name) values(auth.uid(),code,trim(p_name)) returning * into e;
 for i in 1..8 loop
  insert into hb_prompts(event_id,prompt_index,label,category)
  values(e.id,i-1,trim(p_prompts[i]),case when i<=4 then 'mandatory' else 'additional' end);
 end loop;
 return jsonb_build_object('id',e.id,'event_code',e.event_code,'event_name',e.event_name,'status',e.status);
end $$;

create or replace function public.hb_update_prompts(p_event_id uuid,p_prompts text[])
returns jsonb language plpgsql security definer set search_path=public as $$
begin
 if not exists(select 1 from hb_events where id=p_event_id and host_id=auth.uid() and status='draft' and not prompts_locked) then raise exception 'Prompts can only be edited before the event starts'; end if;
 if coalesce(array_length(p_prompts,1),0)<>8 then raise exception 'Exactly eight prompts required'; end if;
 update hb_prompts p set label=trim(p_prompts[p.prompt_index+1]) where p.event_id=p_event_id
 and length(trim(p_prompts[p.prompt_index+1])) between 1 and 120;
 if (select count(*) from hb_prompts where event_id=p_event_id)<>8 then raise exception 'Invalid prompts'; end if;
 return jsonb_build_object('success',true);
end $$;

create or replace function public.hb_host_action(p_event_id uuid,p_action text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare e hb_events;
begin
 select * into e from hb_events where id=p_event_id and host_id=auth.uid() for update;
 if not found then raise exception 'Not authorized'; end if;
 if p_action='start' and e.status='draft' then update hb_events set status='running',prompts_locked=true,started_at=now() where id=e.id;
 elsif p_action='pause' and e.status='running' then update hb_events set status='paused' where id=e.id;
 elsif p_action='resume' and e.status='paused' then update hb_events set status='running' where id=e.id;
 elsif p_action='end' and e.status in ('running','paused') then update hb_events set status='ended',ended_at=now() where id=e.id;
 else raise exception 'Action is not valid for the current event status'; end if;
 return jsonb_build_object('success',true);
end $$;

create or replace function public.hb_join(p_code text,p_name text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare e hb_events; pid uuid; token text; pcode text; ids uuid[]; layout jsonb; prompts jsonb;
begin
 select * into e from hb_events where event_code=upper(trim(p_code)) and status in ('running','draft','paused');
 if not found then raise exception 'Event code not found or event ended'; end if;
 if length(trim(p_name)) not between 1 and 60 then raise exception 'Name must be 1–60 characters'; end if;
 if (select count(*) from hb_prompts where event_id=e.id)<>8 then raise exception 'Event prompts are incomplete'; end if;
 token:=encode(gen_random_bytes(32),'hex');
 loop pcode:='P'||lpad((floor(random()*999999)+1)::int::text,6,'0'); exit when not exists(select 1 from hb_participants where event_id=e.id and participant_code=pcode); end loop;
 insert into hb_participants(event_id,display_name,participant_code,token_hash)
 values(e.id,trim(p_name),pcode,encode(digest(token,'sha256'),'hex')) returning id into pid;
 select array_agg(id order by random()) into ids from hb_prompts where event_id=e.id;
 layout:=jsonb_build_array(to_jsonb(ids[1]),to_jsonb(ids[2]),to_jsonb(ids[3]),to_jsonb(ids[4]),to_jsonb(ids[5]),to_jsonb(ids[6]),to_jsonb(ids[7]),to_jsonb(ids[8]),'FREE');
 -- Shuffle prompt positions, then place free square at the center.
 layout:=jsonb_build_array(to_jsonb(ids[1]),to_jsonb(ids[2]),to_jsonb(ids[3]),to_jsonb(ids[4]),'FREE',to_jsonb(ids[5]),to_jsonb(ids[6]),to_jsonb(ids[7]),to_jsonb(ids[8]));
 insert into hb_cards(participant_id,event_id,layout) values(pid,e.id,layout);
 select jsonb_agg(jsonb_build_object('id',id,'label',label,'category',category) order by prompt_index) into prompts from hb_prompts where event_id=e.id;
 return jsonb_build_object('token',token,'participant_id',pid,'participant_code',pcode,'display_name',trim(p_name),'event_id',e.id,'event_name',e.event_name,'event_code',e.event_code,'layout',layout,'prompts',prompts,'status',e.status);
end $$;

create or replace function public.hb_player_state(p_token text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare p hb_participants; e hb_events; c hb_cards; prompts jsonb; completed jsonb; n integer; won boolean;
begin
 select * into p from hb_participants where token_hash=encode(digest(p_token,'sha256'),'hex');
 if not found then raise exception 'Invalid rejoin token'; end if;
 select * into e from hb_events where id=p.event_id;
 select * into c from hb_cards where participant_id=p.id;
 select jsonb_agg(jsonb_build_object('id',id,'label',label,'category',category) order by prompt_index) into prompts from hb_prompts where event_id=e.id;
 select coalesce(jsonb_agg(prompt_id),'[]'::jsonb),count(*) into completed,n from hb_selections where participant_id=p.id;
 select exists(select 1 from hb_winners where participant_id=p.id) into won;
 return jsonb_build_object('participant_id',p.id,'participant_code',p.participant_code,'display_name',p.display_name,'event_id',e.id,'event_name',e.event_name,'event_code',e.event_code,'status',e.status,'layout',c.layout,'prompts',prompts,'completed_prompt_ids',completed,'mandatory_complete',(select count(*)=4 from hb_selections s join hb_prompts q on q.id=s.prompt_id where s.participant_id=p.id and q.category='mandatory'),'blackout',won,'completed_at',(select completed_at from hb_winners where participant_id=p.id));
end $$;

create or replace function public.hb_submit(p_token text,p_prompt_id uuid,p_target_code text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare p hb_participants; target hb_participants; e hb_events; q hb_prompts; n integer; mandatory_n integer; won boolean:=false;
begin
 select * into p from hb_participants where token_hash=encode(digest(p_token,'sha256'),'hex');
 if not found then raise exception 'Invalid rejoin token'; end if;
 select * into e from hb_events where id=p.event_id for update;
 if e.status<>'running' then raise exception 'Event is not accepting nominations'; end if;
 select * into q from hb_prompts where id=p_prompt_id and event_id=e.id;
 if not found then raise exception 'Invalid prompt'; end if;
 select count(*) into mandatory_n from hb_selections s join hb_prompts x on x.id=s.prompt_id where s.participant_id=p.id and x.category='mandatory';
 if q.category='additional' and mandatory_n<4 then raise exception 'Complete all four mandatory prompts to unlock this square'; end if;
 select * into target from hb_participants where event_id=e.id and participant_code=upper(trim(p_target_code));
 if not found then raise exception 'That participant code is not in this event'; end if;
 if target.id=p.id then raise exception 'You cannot nominate yourself'; end if;
 insert into hb_selections(event_id,participant_id,prompt_id,nominated_participant_id) values(e.id,p.id,q.id,target.id);
 select count(*) into n from hb_selections where participant_id=p.id;
 if n=8 then
  insert into hb_winners(participant_id,event_id) values(p.id,e.id) on conflict(participant_id) do nothing;
  won:=found;
 end if;
 return jsonb_build_object('success',true,'completed_count',n,'unlocked',(mandatory_n+(case when q.category='mandatory' then 1 else 0 end))>=4,'blackout',exists(select 1 from hb_winners where participant_id=p.id),'new_winner',won);
exception when unique_violation then raise exception 'You have already completed this prompt';
end $$;

create or replace function public.hb_host_dashboard(p_event_id uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare e hb_events; people jsonb; boards jsonb; winners jsonb; prompts jsonb;
begin
 select * into e from hb_events where id=p_event_id and host_id=auth.uid();
 if not found then raise exception 'Not authorized'; end if;
 select jsonb_agg(jsonb_build_object('id',p.id,'name',p.display_name,'code',p.participant_code,'joined_at',p.joined_at,
 'completed',(select count(*) from hb_selections s where s.participant_id=p.id),
 'mandatory_completed',(select count(*) from hb_selections s join hb_prompts q on q.id=s.prompt_id where s.participant_id=p.id and q.category='mandatory'),
 'blackout',(select exists(select 1 from hb_winners w where w.participant_id=p.id))) order by p.joined_at) into people from hb_participants p where p.event_id=e.id;
 select jsonb_agg(jsonb_build_object('prompt_id',q.id,'prompt',q.label,'category',q.category,'total_nominations',
 (select count(*) from hb_selections s where s.prompt_id=q.id),'rankings',
 (select coalesce(jsonb_agg(jsonb_build_object('name',p.display_name,'code',p.participant_code,'count',r.cnt) order by r.cnt desc,p.participant_code),'[]'::jsonb)
 from (select nominated_participant_id,count(*) cnt from hb_selections where prompt_id=q.id group by nominated_participant_id) r join hb_participants p on p.id=r.nominated_participant_id)) order by q.prompt_index) into boards from hb_prompts q where q.event_id=e.id;
 select coalesce(jsonb_agg(jsonb_build_object('name',p.display_name,'code',p.participant_code,'completed_at',w.completed_at) order by w.completed_at),'[]'::jsonb) into winners from hb_winners w join hb_participants p on p.id=w.participant_id where w.event_id=e.id;
 select jsonb_agg(jsonb_build_object('id',id,'label',label,'category',category) order by prompt_index) into prompts from hb_prompts where event_id=e.id;
 return jsonb_build_object('event',to_jsonb(e),'participants',coalesce(people,'[]'::jsonb),'leaderboards',coalesce(boards,'[]'::jsonb),'winners',winners,'prompts',prompts);
end $$;

grant execute on function public.hb_create_event(text,text[]) to authenticated;
grant execute on function public.hb_update_prompts(uuid,text[]) to authenticated;
grant execute on function public.hb_host_action(uuid,text) to authenticated;
grant execute on function public.hb_host_dashboard(uuid) to authenticated;
grant execute on function public.hb_join(text,text) to anon,authenticated;
grant execute on function public.hb_player_state(text) to anon,authenticated;
grant execute on function public.hb_submit(text,uuid,text) to anon,authenticated;
