create or replace function public.hb_recover(p_event_code text,p_player_code text,p_recovery_code text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare p hb_participants; e hb_events; token text;
begin
 select * into p from hb_participants
 where participant_code=upper(trim(p_player_code))
 and event_id=(select id from hb_events where event_code=upper(trim(p_event_code)))
 for update;
 if not found then return jsonb_build_object('error','Recovery details are incorrect'); end if;
 if p.recovery_window_at < now()-interval '15 minutes' then
  update hb_participants set recovery_attempts=0,recovery_window_at=now() where id=p.id;
  p.recovery_attempts:=0;
 end if;
 if p.recovery_attempts>=10 then return jsonb_build_object('error','Too many recovery attempts. Wait 15 minutes and try again.'); end if;
 if p.recovery_hash is null or p.recovery_hash<>encode(digest(upper(trim(p_recovery_code)),'sha256'),'hex') then
  update hb_participants set recovery_attempts=recovery_attempts+1 where id=p.id;
  return jsonb_build_object('error','Recovery details are incorrect');
 end if;
 token:=encode(gen_random_bytes(32),'hex');
 update hb_participants set token_hash=encode(digest(token,'sha256'),'hex'),recovery_attempts=0,recovery_window_at=now() where id=p.id;
 select * into e from hb_events where id=p.event_id;
 return jsonb_build_object('token',token,'event_name',e.event_name,'participant_code',p.participant_code);
end $$;
