-- Marcador "a revisar" em marcações (lembrete do gestor antes de fechar o ponto; 04/12/2026).
-- Não altera a marcação: fica numa tabela própria. Só gestores leem e gravam (o colaborador não vê).
-- Remover o marcador = marcar como revisado (resolvida = true), guardando quem e quando.
create table if not exists public.revisoes_marcacao (
  id uuid primary key default gen_random_uuid(),
  punch_id uuid not null references public.punches(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  dia date not null,
  nota text not null default '' check (length(nota) <= 300),
  criado_em timestamptz not null default now(),
  criado_por uuid default auth.uid(),
  resolvida boolean not null default false,
  resolvida_em timestamptz,
  resolvida_por uuid
);
-- No máximo um marcador em aberto por marcação
create unique index if not exists revisoes_marcacao_aberta on public.revisoes_marcacao(punch_id) where not resolvida;
create index if not exists revisoes_marcacao_user_dia on public.revisoes_marcacao(user_id, dia);
alter table public.revisoes_marcacao enable row level security;
create policy revisoes_marcacao_read on public.revisoes_marcacao for select to authenticated using ((select public.is_gestor()));
create policy revisoes_marcacao_ins on public.revisoes_marcacao for insert to authenticated with check ((select public.is_gestor()));
create policy revisoes_marcacao_upd on public.revisoes_marcacao for update to authenticated using ((select public.is_gestor())) with check ((select public.is_gestor()));
