-- Safe follow-up migration: preserves the original schema and replaces only host_create_game.
create or replace function public.host_create_game(
  p_event_name text,
  p_prompts jsonb,
  p_duration_seconds integer,
  p_allow_reuse boolean default true,
  p_require_confirmation boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  g public.games;
  p text;
  seen text[] := '{}';
  code text;
begin
  if auth.uid() is null then
    raise exception 'Host authentication required';
  end if;

  if p_event_name is null or length(trim(p_event_name)) not between 1 and 100 then
    raise exception 'Event name must be 1–100 characters';
  end if;

  if coalesce(jsonb_typeof(p_prompts), '') <> 'array' then
    raise exception 'Prompts must be a JSON array';
  end if;

  if jsonb_array_length(p_prompts) <> 16 then
    raise exception 'Exactly 16 prompts required';
  end if;

  for p in select jsonb_array_elements_text(p_prompts) loop
    if p is null or length(trim(p)) not between 1 and 120 then
      raise exception 'Prompts must be 1–120 characters';
    end if;

    if lower(trim(p)) = any(seen) then
      raise exception 'Duplicate prompts are not allowed';
    end if;

    seen := array_append(seen, lower(trim(p)));
  end loop;

  if p_duration_seconds is null or p_duration_seconds < 60 or p_duration_seconds > 604800 then
    raise exception 'Duration must be between 1 minute and 7 days';
  end if;

  code := upper(substr(encode(gen_random_bytes(5), 'hex'), 1, 8));

  insert into public.games (
    host_id, room_code, event_name, prompts, duration_seconds,
    allow_reuse, require_match_confirmation
  )
  values (
    auth.uid(), code, trim(p_event_name), p_prompts, p_duration_seconds,
    coalesce(p_allow_reuse, true), coalesce(p_require_confirmation, false)
  )
  returning * into g;

  insert into public.game_events (game_id, actor_id, event_type, event_data)
  values (g.id, auth.uid(), 'game_created', jsonb_build_object('room_code', code));

  return jsonb_build_object(
    'id', g.id,
    'room_code', g.room_code,
    'event_name', g.event_name,
    'status', g.status
  );
end;
$$;

grant execute on function public.host_create_game(text, jsonb, integer, boolean, boolean) to authenticated;
