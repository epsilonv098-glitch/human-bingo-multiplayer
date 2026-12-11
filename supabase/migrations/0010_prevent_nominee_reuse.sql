-- A participant may only satisfy one square on their own card.
-- The event row lock in hb_submit serializes submissions within an event;
-- this unique index is a final database-level safeguard.
create unique index if not exists hb_selections_one_nominee_per_card
  on public.hb_selections (participant_id, nominated_participant_id);

create or replace function public.hb_submit(p_token text,p_prompt_id uuid,p_target_code text)
returns jsonb
language plpgsql
security definer
set search_path=public,extensions
as $$
declare
  p hb_participants;
  target hb_participants;
  e hb_events;
  q hb_prompts;
  n integer;
  mandatory_n integer;
  won boolean:=false;
  prior hb_selections;
  prior_code text;
begin
  select * into p
  from hb_participants
  where token_hash=encode(digest(p_token,'sha256'),'hex');

  if not found then
    raise exception 'Invalid rejoin token';
  end if;

  -- Serialize card submissions so concurrent requests cannot reuse a nominee.
  select * into e from hb_events where id=p.event_id for update;

  if e.status<>'running' then
    raise exception 'Event is not accepting nominations';
  end if;

  select * into q from hb_prompts where id=p_prompt_id and event_id=e.id;
  if not found then
    raise exception 'Invalid prompt';
  end if;

  select * into target
  from hb_participants
  where event_id=e.id and participant_code=upper(trim(p_target_code));

  if not found then
    raise exception 'That participant code is not in this event';
  end if;

  if target.id=p.id then
    raise exception 'You cannot nominate yourself';
  end if;

  -- Keep retries idempotent: the same nominee on the same square is success.
  select * into prior
  from hb_selections
  where participant_id=p.id and prompt_id=q.id;

  if found then
    select participant_code into prior_code
    from hb_participants
    where id=prior.nominated_participant_id;

    if prior_code=target.participant_code then
      select count(*) into n from hb_selections where participant_id=p.id;
      select count(*) into mandatory_n
      from hb_selections s
      join hb_prompts x on x.id=s.prompt_id
      where s.participant_id=p.id and x.category='mandatory';

      return jsonb_build_object(
        'success',true,
        'completed_count',n,
        'unlocked',mandatory_n=4,
        'blackout',exists(select 1 from hb_winners where participant_id=p.id),
        'new_winner',false,
        'already_saved',true
      );
    end if;

    raise exception 'You have already nominated someone for this prompt';
  end if;

  if exists (
    select 1
    from hb_selections
    where participant_id=p.id
      and nominated_participant_id=target.id
  ) then
    raise exception 'This person has already been used on your card';
  end if;

  select count(*) into mandatory_n
  from hb_selections s
  join hb_prompts x on x.id=s.prompt_id
  where s.participant_id=p.id and x.category='mandatory';

  if q.category='additional' and mandatory_n<4 then
    raise exception 'Complete all four mandatory prompts to unlock this square';
  end if;

  insert into hb_selections(event_id,participant_id,prompt_id,nominated_participant_id)
  values(e.id,p.id,q.id,target.id);

  select count(*) into n from hb_selections where participant_id=p.id;

  if n=8 then
    insert into hb_winners(participant_id,event_id)
    values(p.id,e.id)
    on conflict(participant_id) do nothing;
    won:=found;
  end if;

  return jsonb_build_object(
    'success',true,
    'completed_count',n,
    'unlocked',(mandatory_n+(case when q.category='mandatory' then 1 else 0 end))>=4,
    'blackout',exists(select 1 from hb_winners where participant_id=p.id),
    'new_winner',won,
    'already_saved',false
  );
end;
$$;
