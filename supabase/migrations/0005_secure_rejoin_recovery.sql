alter table public.hb_participants add column if not exists recovery_hash text;
alter table public.hb_participants add column if not exists recovery_attempts integer not null default 0;
alter table public.hb_participants add column if not exists recovery_window_at timestamptz not null default now();

create or replace function public.hb_join(p_code text,p_name text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare e hb_events; pid uuid; token text; recovery text; pcode text; ids uuid[]; layout jsonb; prompts jsonb;
begin
 select * into e from hb_events where event_code=upper(trim(p_code)) and status in ('running','draft','paused') for update;
 if not found then raise exception 'Event code not found or event ended'; end if;
 if length(trim(p_name)) not between 1 and 60 then raise exception 'Name must be 1–60 characters'; end if;
 if (select count(*) from hb_prompts where event_id=e.id)<>8 then raise exception 'Event prompts are incomplete'; end if;
 token:=encode(gen_random_bytes(32),'hex');
 recovery:=upper(encode(gen_random_bytes(6),'hex'));
 loop pcode:='P'||lpad((floor(random()*999999)+1)::int::text,6,'0'); exit when not exists(select 1 from hb_participants where event_id=e.id and participant_code=pcode); end loop;
 insert into hb_participants(event_id,display_name,participant_code,token_hash,recovery_hash)
 values(e.id,trim(p_name),pcode,encode(digest(token,'sha256'),'hex'),encode(digest(recovery,'sha256'),'hex')) returning id into pid;
 select array_agg(id order by random()) into ids from hb_prompts where event_id=e.id;
 layout:=jsonb_build_array(to_jsonb(ids[1]),to_jsonb(ids[2]),to_jsonb(ids[3]),to_jsonb(ids[4]),'FREE',to_jsonb(ids[5]),to_jsonb(ids[6]),to_jsonb(ids[7]),to_jsonb(ids[8]));
 insert into hb_cards(participant_id,event_id,layout) values(pid,e.id,layout);
 select jsonb_agg(jsonb_build_object('id',id,'label',label,'category',category) order by prompt_index) into prompts from hb_prompts where event_id=e.id;
 return jsonb_build_object('token',token,'recovery_code',recovery,'participant_id',pid,'participant_code',pcode,'display_name',trim(p_name),'event_id',e.id,'event_name',e.event_name,'event_code',e.event_code,'layout',layout,'prompts',prompts,'status',e.status);
end $$;

create or replace function public.hb_recover(p_event_code text,p_player_code text,p_recovery_code text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare p hb_participants; e hb_events; token text;
begin
 select * into p from hb_participants
 where participant_code=upper(trim(p_player_code))
 and event_id=(select id from hb_events where event_code=upper(trim(p_event_code)))
 for update;
 if not found then raise exception 'Recovery details are incorrect'; end if;
 if p.recovery_window_at < now()-interval '15 minutes' then
  update hb_participants set recovery_attempts=0,recovery_window_at=now() where id=p.id;
  p.recovery_attempts:=0;
 end if;
 if p.recovery_attempts>=10 then raise exception 'Too many recovery attempts. Wait 15 minutes and try again.'; end if;
 if p.recovery_hash is null or p.recovery_hash<>encode(digest(upper(trim(p_recovery_code)),'sha256'),'hex') then
  update hb_participants set recovery_attempts=recovery_attempts+1 where id=p.id;
  raise exception 'Recovery details are incorrect';
 end if;
 token:=encode(gen_random_bytes(32),'hex');
 update hb_participants set token_hash=encode(digest(token,'sha256'),'hex'),recovery_attempts=0,recovery_window_at=now() where id=p.id;
 select * into e from hb_events where id=p.event_id;
 return jsonb_build_object('token',token,'event_name',e.event_name,'participant_code',p.participant_code);
end $$;
grant execute on function public.hb_recover(text,text,text) to anon,authenticated;
