alter table public.hb_events add column if not exists winners_announced boolean not null default false;
create or replace function public.hb_announce_winners(p_event_id uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
begin
 update hb_events set winners_announced=true where id=p_event_id and host_id=auth.uid();
 if not found then raise exception 'Not authorized'; end if;
 return jsonb_build_object('announced',true);
end $$;
create or replace function public.hb_public_announcement(p_event_code text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare e hb_events; winners jsonb;
begin
 select * into e from hb_events where event_code=upper(trim(p_event_code));
 if not found then raise exception 'Event not found'; end if;
 if not e.winners_announced then
  return jsonb_build_object('event_name',e.event_name,'announced',false,'winners','[]'::jsonb);
 end if;
 select coalesce(jsonb_agg(jsonb_build_object('name',p.display_name,'code',p.participant_code,'completed_at',w.completed_at) order by w.completed_at),'[]'::jsonb)
 into winners from hb_winners w join hb_participants p on p.id=w.participant_id where w.event_id=e.id;
 return jsonb_build_object('event_name',e.event_name,'announced',true,'winners',winners);
end $$;
grant execute on function public.hb_announce_winners(uuid) to authenticated;
grant execute on function public.hb_public_announcement(text) to anon,authenticated;
