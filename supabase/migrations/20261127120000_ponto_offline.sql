-- Marcação de ponto sem internet (opção A escolhida pelo Rafael em 27/11/2026, limite de 4 dias).
-- O app guarda a marcação no aparelho (horário do celular corrigido pela diferença para o servidor medida na última
-- conexão + GPS) e envia quando volta a ter internet, por registrar_ponto_offline:
--  * idempotente pelo id_local gerado no aparelho (reenvio não duplica);
--  * até 4 dias: entra direto como marcação de origem 'offline' (com hora_dispositivo e sincronizado_em) + linha no histórico;
--  * mais de 4 dias: vira solicitação de inclusão pendente para o gestor aprovar;
--  * horário no futuro (mais de 2 min à frente do servidor) é recusado.

alter table public.punches drop constraint punches_origem_check,
  add constraint punches_origem_check check (origem in ('app','ajuste','gestor','offline'));
alter table public.punches
  add column if not exists id_local uuid,
  add column if not exists hora_dispositivo timestamptz,
  add column if not exists sincronizado_em timestamptz;
create unique index if not exists punches_id_local on public.punches(id_local) where id_local is not null;
alter table public.requests add column if not exists id_local uuid;
create unique index if not exists requests_id_local on public.requests(id_local) where id_local is not null;

-- Hora do servidor (o app mede a diferença para o relógio do celular)
create or replace function public.agora() returns timestamptz
language sql stable set search_path = '' as $$ select now(); $$;

create or replace function public.registrar_ponto_offline(
  p_id_local uuid, p_quando timestamptz,
  p_lat double precision default null, p_lng double precision default null,
  p_precisao double precision default null, p_geo text default null)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_prof public.profiles;
  v_cfg public.config;
  v_local timestamp;
  r public.punches;
  q public.requests;
begin
  if v_uid is null then raise exception 'nao_autenticado'; end if;
  select * into v_prof from public.profiles where id = v_uid and ativo;
  if not found then raise exception 'usuario_inativo'; end if;
  if p_id_local is null or p_quando is null then raise exception 'dados_invalidos'; end if;

  -- Reenvio da mesma marcação: devolve o que já foi gravado
  select * into r from public.punches where id_local = p_id_local;
  if found then
    if r.user_id <> v_uid then raise exception 'dados_invalidos'; end if;
    return jsonb_build_object('status', 'registrada', 'punch', to_jsonb(r));
  end if;
  select * into q from public.requests where id_local = p_id_local;
  if found then
    if q.user_id <> v_uid then raise exception 'dados_invalidos'; end if;
    return jsonb_build_object('status', 'pendente', 'request', to_jsonb(q));
  end if;

  if p_quando > now() + interval '2 minutes' then raise exception 'hora_futura'; end if;
  select * into v_cfg from public.config where id = 1;
  if p_lat is not null and (p_lng is null or p_lat not between -90 and 90 or p_lng not between -180 and 180) then
    raise exception 'coordenadas_invalidas';
  end if;
  if v_cfg.exigir_gps and p_lat is null then raise exception 'gps_obrigatorio'; end if;
  if p_lat is not null then p_geo := 'ok';
  elsif p_geo is null or p_geo not in ('negado','indisponivel','timeout') then p_geo := 'indisponivel';
  end if;
  v_local := date_trunc('second', p_quando at time zone v_prof.fuso);

  if now() - p_quando > interval '4 days' then
    insert into public.requests (user_id, tipo, dia, hora_nova, motivo, id_local)
      values (v_uid, 'incluir', v_local::date, date_trunc('minute', v_local::time)::time,
        'Marcação offline sincronizada após mais de 4 dias (registrada no aparelho em ' || to_char(v_local, 'DD/MM/YYYY HH24:MI')
          || case when p_lat is not null then '; local ' || round(p_lat::numeric, 5) || ', ' || round(p_lng::numeric, 5) else '' end || ')',
        p_id_local)
      returning * into q;
    return jsonb_build_object('status', 'pendente', 'request', to_jsonb(q));
  end if;

  insert into public.punches (user_id, dia, hora, origem, lat, lng, precisao, geo_status, created_by, id_local, hora_dispositivo, sincronizado_em)
    values (v_uid, v_local::date, v_local::time, 'offline', p_lat, p_lng, p_precisao, p_geo, v_uid, p_id_local, p_quando, now())
    returning * into r;
  insert into public.historico (user_id, dia, acao, detalhe, autor)
    values (v_uid, r.dia, 'offline', 'Marcação offline ' || to_char(r.hora, 'HH24:MI') || ' sincronizada em '
      || to_char(now() at time zone v_prof.fuso, 'DD/MM HH24:MI'), v_uid);
  return jsonb_build_object('status', 'registrada', 'punch', to_jsonb(r));
exception when unique_violation then
  -- Dois envios simultâneos da mesma marcação: devolve o que ficou gravado
  select * into r from public.punches where id_local = p_id_local and user_id = v_uid;
  if found then return jsonb_build_object('status', 'registrada', 'punch', to_jsonb(r)); end if;
  select * into q from public.requests where id_local = p_id_local and user_id = v_uid;
  if found then return jsonb_build_object('status', 'pendente', 'request', to_jsonb(q)); end if;
  raise;
end $$;

revoke execute on function public.agora() from public, anon;
revoke execute on function public.registrar_ponto_offline(uuid, timestamptz, double precision, double precision, double precision, text) from public, anon;
grant execute on function public.agora() to authenticated;
grant execute on function public.registrar_ponto_offline(uuid, timestamptz, double precision, double precision, double precision, text) to authenticated;
