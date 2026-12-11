create or replace function public.hb_public_announcement(p_event_code text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare e hb_events; winners jsonb; category_winners jsonb;
begin
 select * into e from hb_events where event_code=upper(trim(p_event_code));
 if not found then raise exception 'Event not found'; end if;
 if not e.winners_announced then
  return jsonb_build_object('event_name',e.event_name,'announced',false,'winners','[]'::jsonb,'category_winners','[]'::jsonb);
 end if;
 select coalesce(jsonb_agg(jsonb_build_object('name',p.display_name,'code',p.participant_code,'completed_at',w.completed_at) order by w.completed_at),'[]'::jsonb)
 into winners from hb_winners w join hb_participants p on p.id=w.participant_id where w.event_id=e.id;
 select coalesce(jsonb_agg(jsonb_build_object('category',q.label,'winners',
  (select coalesce(jsonb_agg(jsonb_build_object('name',p.display_name,'code',p.participant_code,'nominations',r.cnt) order by p.participant_code),'[]'::jsonb)
   from (select nominated_participant_id,count(*) cnt from hb_selections where prompt_id=q.id group by nominated_participant_id) r
   join hb_participants p on p.id=r.nominated_participant_id
   where r.cnt=(select max(cnt) from (select count(*) cnt from hb_selections where prompt_id=q.id group by nominated_participant_id) mx)
  )) order by q.prompt_index),'[]'::jsonb)
 into category_winners from hb_prompts q where q.event_id=e.id and q.category='mandatory';
 return jsonb_build_object('event_name',e.event_name,'announced',true,'winners',winners,'category_winners',category_winners);
end $$;
