-- Tighten join concurrency, validate prompt edits, and expose host-only event listing.
create or replace function public.hb_update_prompts(p_event_id uuid,p_prompts text[])
returns jsonb language plpgsql security definer set search_path=public as $$
declare i integer;
begin
 if not exists(select 1 from hb_events where id=p_event_id and host_id=auth.uid() and status='draft' and not prompts_locked) then raise exception 'Prompts can only be edited before the event starts'; end if;
 if coalesce(array_length(p_prompts,1),0)<>8 then raise exception 'Exactly eight prompts required'; end if;
 for i in 1..8 loop
  if p_prompts[i] is null or length(trim(p_prompts[i])) not between 1 and 120 then raise exception 'Each prompt must contain 1–120 characters'; end if;
 end loop;
 update hb_prompts p set label=trim(p_prompts[p.prompt_index+1]) where p.event_id=p_event_id;
 return jsonb_build_object('success',true);
end $$;

create or replace function public.hb_join(p_code text,p_name text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare e hb_events; pid uuid; token text; pcode text; ids uuid[]; layout jsonb; prompts jsonb;
begin
 select * into e from hb_events where event_code=upper(trim(p_code)) and status in ('running','draft','paused') for update;
 if not found then raise exception 'Event code not found or event ended'; end if;
 if length(trim(p_name)) not between 1 and 60 then raise exception 'Name must be 1–60 characters'; end if;
 if (select count(*) from hb_prompts where event_id=e.id)<>8 then raise exception 'Event prompts are incomplete'; end if;
 token:=encode(gen_random_bytes(32),'hex');
 loop pcode:='P'||lpad((floor(random()*999999)+1)::int::text,6,'0'); exit when not exists(select 1 from hb_participants where event_id=e.id and participant_code=pcode); end loop;
 insert into hb_participants(event_id,display_name,participant_code,token_hash)
 values(e.id,trim(p_name),pcode,encode(digest(token,'sha256'),'hex')) returning id into pid;
 select array_agg(id order by random()) into ids from hb_prompts where event_id=e.id;
 layout:=jsonb_build_array(to_jsonb(ids[1]),to_jsonb(ids[2]),to_jsonb(ids[3]),to_jsonb(ids[4]),'FREE',to_jsonb(ids[5]),to_jsonb(ids[6]),to_jsonb(ids[7]),to_jsonb(ids[8]));
 insert into hb_cards(participant_id,event_id,layout) values(pid,e.id,layout);
 select jsonb_agg(jsonb_build_object('id',id,'label',label,'category',category) order by prompt_index) into prompts from hb_prompts where event_id=e.id;
 return jsonb_build_object('token',token,'participant_id',pid,'participant_code',pcode,'display_name',trim(p_name),'event_id',e.id,'event_name',e.event_name,'event_code',e.event_code,'layout',layout,'prompts',prompts,'status',e.status);
end $$;

create or replace function public.hb_list_events()
returns jsonb language plpgsql security definer set search_path=public as $$
begin
 if auth.uid() is null then raise exception 'Host sign-in required'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',id,'event_name',event_name,'event_code',event_code,'status',status,'created_at',created_at) order by created_at desc) from hb_events where host_id=auth.uid()),'[]'::jsonb);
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
 from (select nominated_participant_id,count(*) cnt from hb_selections where prompt_id=q.id group by nominated_participant_id) r join hb_participants p on p.id=r.nominated_participant_id)) order by q.prompt_index) into boards from hb_prompts q where q.event_id=e.id and q.category='mandatory';
 select coalesce(jsonb_agg(jsonb_build_object('name',p.display_name,'code',p.participant_code,'completed_at',w.completed_at) order by w.completed_at),'[]'::jsonb) into winners from hb_winners w join hb_participants p on p.id=w.participant_id where w.event_id=e.id;
 select jsonb_agg(jsonb_build_object('id',id,'label',label,'category',category) order by prompt_index) into prompts from hb_prompts where event_id=e.id;
 return jsonb_build_object('event',to_jsonb(e),'participants',coalesce(people,'[]'::jsonb),'leaderboards',coalesce(boards,'[]'::jsonb),'winners',winners,'prompts',prompts);
end $$;
grant execute on function public.hb_list_events() to authenticated;
grant execute on function public.hb_host_dashboard(uuid) to authenticated;
