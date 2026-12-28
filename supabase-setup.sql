-- Grupo Real: estoque central com acesso anonimo e movimentos atomicos.
-- Execute no SQL Editor do projeto Supabase; pode ser executado novamente para atualizar as funcoes.

create extension if not exists pgcrypto;

create table if not exists public.items (
  id uuid primary key default gen_random_uuid(),
  inventory text not null default 'real' check(inventory in ('real','dexco')),
  category text not null check (category in ('Camiseta curta', 'Camiseta longa', 'Calças', 'Luva branca', 'Luva colorida', 'Capa de chuva', 'Botas PVC', 'Botas comuns', 'Capacete branco', 'Capacete amarelo', 'Capacete branco completo', 'Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Camisas', 'Botas', 'Capacetes', 'Óculos', 'Luvas')),
  size text not null default '',
  quantity integer not null default 0 check (quantity >= 0),
  "initialQuantity" integer not null default 0 check ("initialQuantity" >= 0),
  "startDate" date not null default current_date,
  minimum integer not null default 0 check (minimum >= 0),
  "createdAt" timestamptz not null default now(),
  "archivedOn" date
);

alter table public.items add column if not exists inventory text not null default 'real' check(inventory in ('real','dexco'));

create table if not exists public.movements (
  id uuid primary key default gen_random_uuid(),
  "itemId" uuid not null references public.items(id),
  type text not null check (type in ('entrada', 'saida')),
  quantity integer not null check (quantity > 0),
  date date not null,
  note text not null default '' check (char_length(note) <= 120),
  "recordedAt" timestamptz not null default now()
);

create index if not exists movements_item_date_idx on public.movements ("itemId", date, "recordedAt");
create index if not exists movements_date_idx on public.movements (date);
create unique index if not exists active_category_size_unique_idx
  on public.items (inventory, category, (lower(trim(size))))
  where "archivedOn" is null;

create table if not exists public.stock_meta (
  singleton boolean primary key default true check (singleton),
  revision bigint not null default 0
);
insert into public.stock_meta (singleton, revision) values (true, 0) on conflict (singleton) do nothing;

create or replace function public.business_date()
returns date
language sql
stable
set search_path = ''
as $$ select (now() at time zone 'America/Sao_Paulo')::date $$;

alter table public.items enable row level security;
alter table public.movements enable row level security;
alter table public.stock_meta enable row level security;
revoke all on table public.items, public.movements, public.stock_meta from anon, authenticated;
grant usage on schema public to anon, authenticated;

create or replace function public.stock_state()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_items jsonb;
  v_movements jsonb;
  v_revision bigint;
begin
  select coalesce(jsonb_agg(to_jsonb(i) order by i."createdAt" desc, i.id), '[]'::jsonb)
    into v_items from public.items i;
  select coalesce(jsonb_agg(to_jsonb(m) order by m.date, m."recordedAt", m.id), '[]'::jsonb)
    into v_movements from public.movements m;
  select revision into v_revision from public.stock_meta where singleton;

  return jsonb_build_object(
    'items', v_items,
    'movements', v_movements,
    'revision', coalesce(v_revision, 0),
    'serverDate', public.business_date()::text
  );
end;
$$;

create or replace function public.create_stock_item(
  p_category text,
  p_size text,
  p_quantity integer,
  p_minimum integer
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_size text := coalesce(trim(p_size), '');
begin
  if p_category not in ('Camiseta curta', 'Camiseta longa', 'Calças', 'Luva branca', 'Luva colorida', 'Capa de chuva', 'Botas PVC', 'Botas comuns', 'Capacete branco', 'Capacete amarelo', 'Capacete branco completo', 'Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Camisas', 'Botas', 'Capacetes', 'Óculos', 'Luvas') then raise exception 'Categoria inválida.' using errcode = '22023'; end if;
  if p_category in ('Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Óculos') then v_size := ''; end if;
  if p_category not in ('Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Óculos') and v_size = '' then raise exception 'Informe o tamanho ou numeração.' using errcode = '22023'; end if;
  if char_length(v_size) > 20 then raise exception 'Tamanho ou numeração inválida.' using errcode = '22023'; end if;
  if p_quantity is null or p_quantity < 0 or p_minimum is null or p_minimum < 0 then raise exception 'As quantidades devem ser inteiros iguais ou maiores que zero.' using errcode = '22023'; end if;
  if exists (select 1 from public.items i where i.category = p_category and lower(trim(i.size)) = lower(v_size) and i."archivedOn" is null) then
    raise exception 'Já existe um item ativo nessa categoria e tamanho.' using errcode = '23505';
  end if;

  insert into public.items (category, size, quantity, "initialQuantity", "startDate", minimum)
  values (p_category, v_size, p_quantity, p_quantity, public.business_date(), p_minimum);
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;

create or replace function public.update_stock_item(
  p_item_id uuid,
  p_category text,
  p_size text,
  p_minimum integer
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_size text := coalesce(trim(p_size), '');
begin
  if p_category not in ('Camiseta curta', 'Camiseta longa', 'Calças', 'Luva branca', 'Luva colorida', 'Capa de chuva', 'Botas PVC', 'Botas comuns', 'Capacete branco', 'Capacete amarelo', 'Capacete branco completo', 'Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Camisas', 'Botas', 'Capacetes', 'Óculos', 'Luvas') then raise exception 'Categoria inválida.' using errcode = '22023'; end if;
  if p_category in ('Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Óculos') then v_size := ''; end if;
  if p_category not in ('Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Óculos') and v_size = '' then raise exception 'Informe o tamanho ou numeração.' using errcode = '22023'; end if;
  if char_length(v_size) > 20 or p_minimum is null or p_minimum < 0 then raise exception 'Tamanho ou estoque mínimo inválido.' using errcode = '22023'; end if;
  if not exists (select 1 from public.items i where i.id = p_item_id and i."archivedOn" is null) then raise exception 'Esse item não está mais ativo no estoque.' using errcode = 'P0002'; end if;
  if exists (select 1 from public.items i where i.id <> p_item_id and i.category = p_category and lower(trim(i.size)) = lower(v_size) and i."archivedOn" is null) then
    raise exception 'Já existe um item ativo nessa categoria e tamanho.' using errcode = '23505';
  end if;

  update public.items set category = p_category, size = v_size, minimum = p_minimum where id = p_item_id;
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;

create or replace function public.archive_stock_item(p_item_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quantity integer;
begin
  select quantity into v_quantity from public.items where id = p_item_id and "archivedOn" is null for update;
  if not found then raise exception 'Esse item não está mais ativo no estoque.' using errcode = 'P0002'; end if;
  if v_quantity <> 0 then raise exception 'Só é possível arquivar um item sem saldo.' using errcode = '23514'; end if;

  update public.items set "archivedOn" = public.business_date() where id = p_item_id;
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;

create or replace function public.delete_stock_item(p_item_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform 1 from public.items where id = p_item_id and "archivedOn" is null for update;
  if not found then raise exception 'Esse item não está mais ativo no estoque.' using errcode = 'P0002'; end if;

  delete from public.movements where "itemId" = p_item_id;
  delete from public.items where id = p_item_id;
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;

create or replace function public.create_stock_movement(
  p_item_id uuid,
  p_type text,
  p_quantity integer,
  p_date date,
  p_note text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_initial integer;
  v_start_date date;
  v_archived_on date;
  v_balance integer;
  v_check_date date;
begin
  if p_type is distinct from 'saida' then raise exception 'Este sistema permite registrar apenas saídas.' using errcode = '22023'; end if;
  if p_quantity is null or p_quantity < 1 then raise exception 'A quantidade deve ser maior que zero.' using errcode = '22023'; end if;
  if p_date is null or p_date > public.business_date() then raise exception 'A data da movimentação não pode ser futura.' using errcode = '22023'; end if;
  if char_length(coalesce(p_note, '')) > 120 then raise exception 'A observação deve ter no máximo 120 caracteres.' using errcode = '22023'; end if;

  select "initialQuantity", "startDate", "archivedOn"
    into v_initial, v_start_date, v_archived_on
    from public.items where id = p_item_id for update;
  if not found or v_archived_on is not null then raise exception 'Esse item não está mais ativo no estoque.' using errcode = 'P0002'; end if;
  if p_date < v_start_date then raise exception 'A data deve ser igual ou posterior ao cadastro do item.' using errcode = '22023'; end if;

  select v_initial + coalesce(sum(case when m.type = 'entrada' then m.quantity else -m.quantity end), 0)
    into v_balance from public.movements m where m."itemId" = p_item_id and m.date <= p_date;
  if p_type = 'saida' then v_balance := v_balance - p_quantity; else v_balance := v_balance + p_quantity; end if;
  if v_balance < 0 then raise exception 'Saldo insuficiente nessa data.' using errcode = '23514'; end if;

  insert into public.movements ("itemId", type, quantity, date, note)
  values (p_item_id, p_type, p_quantity, p_date, coalesce(trim(p_note), ''));

  for v_check_date in
    select distinct m.date from public.movements m where m."itemId" = p_item_id and m.date >= p_date order by m.date
  loop
    select v_initial + coalesce(sum(case when m.type = 'entrada' then m.quantity else -m.quantity end), 0)
      into v_balance from public.movements m where m."itemId" = p_item_id and m.date <= v_check_date;
    if v_balance < 0 then raise exception 'Essa movimentação deixaria o saldo negativo em %.', v_check_date using errcode = '23514'; end if;
  end loop;

  select v_initial + coalesce(sum(case when m.type = 'entrada' then m.quantity else -m.quantity end), 0)
    into v_balance from public.movements m where m."itemId" = p_item_id and m.date <= public.business_date();
  update public.items set quantity = v_balance where id = p_item_id;
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;

create or replace function public.seed_stock_backup(p_payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_item jsonb;
  v_movement jsonb;
  v_old_id text;
  v_item_id uuid;
  v_id_map jsonb := '{}'::jsonb;
  v_category text;
  v_size text;
  v_quantity integer;
  v_initial integer;
  v_minimum integer;
  v_start_date date;
  v_created_at timestamptz;
  v_archived_on date;
  v_balance integer;
begin
  if jsonb_typeof(p_payload->'items') is distinct from 'array' or jsonb_typeof(p_payload->'movements') is distinct from 'array' then raise exception 'O arquivo não parece ser um backup válido.' using errcode = '22023'; end if;
  perform 1 from public.stock_meta where singleton for update;
  if exists (select 1 from public.items) or exists (select 1 from public.movements) then
    raise exception 'A importação só funciona quando o estoque central está vazio.' using errcode = '23505';
  end if;

  for v_item in select value from jsonb_array_elements(p_payload->'items')
  loop
    v_old_id := coalesce(v_item->>'id', '');
    begin v_item_id := nullif(v_old_id, '')::uuid;
    exception when invalid_text_representation then v_item_id := gen_random_uuid(); end;
    if v_item_id is null then v_item_id := gen_random_uuid(); end if;
    v_category := coalesce(v_item->>'category', '');
    if v_category = 'Camisas' then v_category := 'Camiseta curta'; end if;
    if v_category not in ('Camiseta curta', 'Camiseta longa', 'Calças', 'Luva branca', 'Luva colorida', 'Capa de chuva', 'Botas PVC', 'Botas comuns', 'Capacete branco', 'Capacete amarelo', 'Capacete branco completo', 'Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Botas', 'Capacetes', 'Óculos', 'Luvas') then raise exception 'Backup contém uma categoria inválida.' using errcode = '22023'; end if;
    v_size := case when v_category in ('Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Óculos') then '' else left(trim(coalesce(v_item->>'size', '')), 20) end;
    v_quantity := greatest(coalesce(nullif(v_item->>'quantity', '')::integer, 0), 0);
    v_initial := greatest(coalesce(nullif(v_item->>'initialQuantity', '')::integer, v_quantity), 0);
    v_minimum := greatest(coalesce(nullif(v_item->>'minimum', '')::integer, 0), 0);
    v_start_date := coalesce(nullif(v_item->>'startDate', '')::date, public.business_date());
    v_created_at := coalesce(nullif(v_item->>'createdAt', '')::timestamptz, now());
    v_archived_on := nullif(v_item->>'archivedOn', '')::date;
    insert into public.items (id, category, size, quantity, "initialQuantity", "startDate", minimum, "createdAt", "archivedOn")
    values (v_item_id, v_category, v_size, v_quantity, v_initial, v_start_date, v_minimum, v_created_at, v_archived_on);
    if v_old_id <> '' then v_id_map := v_id_map || jsonb_build_object(v_old_id, v_item_id::text); end if;
  end loop;

  for v_movement in select value from jsonb_array_elements(p_payload->'movements')
  loop
    v_item_id := nullif(v_id_map->>(v_movement->>'itemId'), '')::uuid;
    if v_item_id is null then continue; end if;
    if v_movement->>'type' not in ('entrada', 'saida') then continue; end if;
    v_quantity := nullif(v_movement->>'quantity', '')::integer;
    if v_quantity is null or v_quantity < 1 then continue; end if;
    insert into public.movements (id, "itemId", type, quantity, date, note, "recordedAt")
    values (
      gen_random_uuid(),
      v_item_id,
      v_movement->>'type',
      v_quantity,
      coalesce(nullif(v_movement->>'date', '')::date, public.business_date()),
      left(coalesce(v_movement->>'note', ''), 120),
      coalesce(nullif(v_movement->>'recordedAt', '')::timestamptz, now())
    );
  end loop;

  update public.items i set quantity = i."initialQuantity" + coalesce((
    select sum(case when m.type = 'entrada' then m.quantity else -m.quantity end)
    from public.movements m where m."itemId" = i.id and m.date <= public.business_date()
  ), 0);
  if exists (select 1 from public.items where quantity < 0) then raise exception 'O backup contém um histórico que deixa o saldo negativo.' using errcode = '23514'; end if;

  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;

revoke all on function public.stock_state() from public, anon;
revoke all on function public.create_stock_item(text, text, integer, integer) from public, anon;
revoke all on function public.update_stock_item(uuid, text, text, integer) from public, anon;
revoke all on function public.archive_stock_item(uuid) from public, anon;
revoke all on function public.delete_stock_item(uuid) from public, anon;
revoke all on function public.create_stock_movement(uuid, text, integer, date, text) from public, anon;
revoke all on function public.seed_stock_backup(jsonb) from public, anon;
grant execute on function public.stock_state() to anon, authenticated;
grant execute on function public.create_stock_item(text, text, integer, integer) to anon, authenticated;
grant execute on function public.update_stock_item(uuid, text, text, integer) to anon, authenticated;
grant execute on function public.archive_stock_item(uuid) to anon, authenticated;
grant execute on function public.delete_stock_item(uuid) to anon, authenticated;
grant execute on function public.create_stock_movement(uuid, text, integer, date, text) to anon, authenticated;
grant execute on function public.seed_stock_backup(jsonb) to anon, authenticated;

notify pgrst, 'reload schema';


-- Grupo Real: CA por item. Execute no SQL Editor do Supabase.
-- Itens existentes recebem CA vazio e podem ser completados pela edição.
begin;
alter table public.items add column if not exists ca text not null default '';
alter table public.items drop constraint if exists items_ca_check;
alter table public.items add constraint items_ca_check check (ca = '' or ca ~ '^[0-9]{1,20}$');
drop index if exists public.active_category_size_unique_idx;
do $$
begin
  if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'items' and column_name = 'supplier_id') then
    execute 'create unique index active_category_size_unique_idx on public.items (inventory, category, (lower(trim(size))), ca, (coalesce(supplier_id, ''00000000-0000-0000-0000-000000000000''::uuid))) where "archivedOn" is null';
  else
    create unique index active_category_size_unique_idx on public.items (inventory, category, (lower(trim(size))), ca) where "archivedOn" is null;
  end if;
end;
$$;

create or replace function public.create_stock_item_with_ca(
  p_category text,
  p_size text,
  p_quantity integer,
  p_minimum integer,
  p_ca text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_size text := coalesce(trim(p_size), '');
  v_ca text := coalesce(trim(p_ca), '');
begin
  if v_ca !~ '^[0-9]{1,20}$' then raise exception 'Informe o CA usando apenas números.' using errcode = '22023'; end if;
  if p_category not in ('Camiseta curta', 'Camiseta longa', 'Calças', 'Luva branca', 'Luva colorida', 'Capa de chuva', 'Botas PVC', 'Botas comuns', 'Capacete branco', 'Capacete amarelo', 'Capacete branco completo', 'Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Camisas', 'Botas', 'Capacetes', 'Óculos', 'Luvas') then raise exception 'Categoria inválida.' using errcode = '22023'; end if;
  if p_category in ('Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Óculos') then v_size := ''; end if;
  if p_category not in ('Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Óculos') and v_size = '' then raise exception 'Informe o tamanho ou numeração.' using errcode = '22023'; end if;
  if char_length(v_size) > 20 then raise exception 'Tamanho ou numeração inválida.' using errcode = '22023'; end if;
  if p_quantity is null or p_quantity < 0 or p_minimum is null or p_minimum < 0 then raise exception 'As quantidades devem ser inteiros iguais ou maiores que zero.' using errcode = '22023'; end if;
  if exists (select 1 from public.items i where i.category = p_category and lower(trim(i.size)) = lower(v_size) and i.ca = v_ca and i."archivedOn" is null) then
    raise exception 'Já existe um item ativo nessa categoria, tamanho e CA.' using errcode = '23505';
  end if;

  insert into public.items (category, size, quantity, "initialQuantity", "startDate", minimum, ca)
  values (p_category, v_size, p_quantity, p_quantity, public.business_date(), p_minimum, v_ca);
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;

create or replace function public.update_stock_item_with_ca(
  p_item_id uuid,
  p_category text,
  p_size text,
  p_minimum integer,
  p_ca text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_size text := coalesce(trim(p_size), '');
  v_ca text := coalesce(trim(p_ca), '');
begin
  if v_ca !~ '^[0-9]{1,20}$' then raise exception 'Informe o CA usando apenas números.' using errcode = '22023'; end if;
  if p_category not in ('Camiseta curta', 'Camiseta longa', 'Calças', 'Luva branca', 'Luva colorida', 'Capa de chuva', 'Botas PVC', 'Botas comuns', 'Capacete branco', 'Capacete amarelo', 'Capacete branco completo', 'Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Camisas', 'Botas', 'Capacetes', 'Óculos', 'Luvas') then raise exception 'Categoria inválida.' using errcode = '22023'; end if;
  if p_category in ('Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Óculos') then v_size := ''; end if;
  if p_category not in ('Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Óculos') and v_size = '' then raise exception 'Informe o tamanho ou numeração.' using errcode = '22023'; end if;
  if char_length(v_size) > 20 or p_minimum is null or p_minimum < 0 then raise exception 'Tamanho ou estoque mínimo inválido.' using errcode = '22023'; end if;
  if not exists (select 1 from public.items i where i.id = p_item_id and i."archivedOn" is null) then raise exception 'Esse item não está mais ativo no estoque.' using errcode = 'P0002'; end if;
  if exists (select 1 from public.items i where i.id <> p_item_id and i.category = p_category and lower(trim(i.size)) = lower(v_size) and i.ca = v_ca and i."archivedOn" is null) then
    raise exception 'Já existe um item ativo nessa categoria, tamanho e CA.' using errcode = '23505';
  end if;

  update public.items set category = p_category, size = v_size, minimum = p_minimum, ca = v_ca where id = p_item_id;
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;

create or replace function public.seed_stock_backup(p_payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_item jsonb;
  v_movement jsonb;
  v_old_id text;
  v_item_id uuid;
  v_id_map jsonb := '{}'::jsonb;
  v_category text;
  v_size text;
  v_quantity integer;
  v_initial integer;
  v_minimum integer;
  v_start_date date;
  v_created_at timestamptz;
  v_archived_on date;
  v_balance integer;
begin
  if jsonb_typeof(p_payload->'items') is distinct from 'array' or jsonb_typeof(p_payload->'movements') is distinct from 'array' then raise exception 'O arquivo não parece ser um backup válido.' using errcode = '22023'; end if;
  perform 1 from public.stock_meta where singleton for update;
  if exists (select 1 from public.items) or exists (select 1 from public.movements) then
    raise exception 'A importação só funciona quando o estoque central está vazio.' using errcode = '23505';
  end if;

  for v_item in select value from jsonb_array_elements(p_payload->'items')
  loop
    v_old_id := coalesce(v_item->>'id', '');
    begin v_item_id := nullif(v_old_id, '')::uuid;
    exception when invalid_text_representation then v_item_id := gen_random_uuid(); end;
    if v_item_id is null then v_item_id := gen_random_uuid(); end if;
    v_category := coalesce(v_item->>'category', '');
    if v_category = 'Camisas' then v_category := 'Camiseta curta'; end if;
    if v_category not in ('Camiseta curta', 'Camiseta longa', 'Calças', 'Luva branca', 'Luva colorida', 'Capa de chuva', 'Botas PVC', 'Botas comuns', 'Capacete branco', 'Capacete amarelo', 'Capacete branco completo', 'Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Botas', 'Capacetes', 'Óculos', 'Luvas') then raise exception 'Backup contém uma categoria inválida.' using errcode = '22023'; end if;
    v_size := case when v_category in ('Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Óculos') then '' else left(trim(coalesce(v_item->>'size', '')), 20) end;
    v_quantity := greatest(coalesce(nullif(v_item->>'quantity', '')::integer, 0), 0);
    v_initial := greatest(coalesce(nullif(v_item->>'initialQuantity', '')::integer, v_quantity), 0);
    v_minimum := greatest(coalesce(nullif(v_item->>'minimum', '')::integer, 0), 0);
    v_start_date := coalesce(nullif(v_item->>'startDate', '')::date, public.business_date());
    v_created_at := coalesce(nullif(v_item->>'createdAt', '')::timestamptz, now());
    v_archived_on := nullif(v_item->>'archivedOn', '')::date;
    insert into public.items (id, category, size, quantity, "initialQuantity", "startDate", minimum, "createdAt", "archivedOn", ca)
    values (v_item_id, v_category, v_size, v_quantity, v_initial, v_start_date, v_minimum, v_created_at, v_archived_on, coalesce(v_item->>'ca', ''));
    if v_old_id <> '' then v_id_map := v_id_map || jsonb_build_object(v_old_id, v_item_id::text); end if;
  end loop;

  for v_movement in select value from jsonb_array_elements(p_payload->'movements')
  loop
    v_item_id := nullif(v_id_map->>(v_movement->>'itemId'), '')::uuid;
    if v_item_id is null then continue; end if;
    if v_movement->>'type' not in ('entrada', 'saida') then continue; end if;
    v_quantity := nullif(v_movement->>'quantity', '')::integer;
    if v_quantity is null or v_quantity < 1 then continue; end if;
    insert into public.movements (id, "itemId", type, quantity, date, note, "recordedAt")
    values (
      gen_random_uuid(),
      v_item_id,
      v_movement->>'type',
      v_quantity,
      coalesce(nullif(v_movement->>'date', '')::date, public.business_date()),
      left(coalesce(v_movement->>'note', ''), 120),
      coalesce(nullif(v_movement->>'recordedAt', '')::timestamptz, now())
    );
  end loop;

  update public.items i set quantity = i."initialQuantity" + coalesce((
    select sum(case when m.type = 'entrada' then m.quantity else -m.quantity end)
    from public.movements m where m."itemId" = i.id and m.date <= public.business_date()
  ), 0);
  if exists (select 1 from public.items where quantity < 0) then raise exception 'O backup contém um histórico que deixa o saldo negativo.' using errcode = '23514'; end if;

  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;

revoke all on function public.create_stock_item_with_ca(text, text, integer, integer, text) from public;
revoke all on function public.update_stock_item_with_ca(uuid, text, text, integer, text) from public;
grant execute on function public.create_stock_item_with_ca(text, text, integer, integer, text) to anon, authenticated;
grant execute on function public.update_stock_item_with_ca(uuid, text, text, integer, text) to anon, authenticated;
update public.stock_meta set revision = revision + 1 where singleton;
notify pgrst, 'reload schema';
commit;


-- Grupo Real: fornecedores por item. Execute após a migração do CA.
begin;
create table if not exists public.suppliers (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(trim(name)) between 1 and 100),
  created_at timestamptz not null default now()
);
create unique index if not exists suppliers_name_unique_idx on public.suppliers (lower(trim(name)));
alter table public.suppliers enable row level security;
revoke all on public.suppliers from anon, authenticated;
alter table public.items add column if not exists supplier_id uuid references public.suppliers(id) on delete restrict;
drop index if exists public.active_category_size_unique_idx;
create unique index active_category_size_unique_idx on public.items (inventory, category, (lower(trim(size))), ca, (coalesce(supplier_id, '00000000-0000-0000-0000-000000000000'::uuid))) where "archivedOn" is null;

create or replace function public.stock_state()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_items jsonb;
  v_movements jsonb;
  v_revision bigint;
begin
  select coalesce(jsonb_agg(to_jsonb(i) order by i."createdAt" desc, i.id), '[]'::jsonb)
    into v_items from public.items i;
  select coalesce(jsonb_agg(to_jsonb(m) order by m.date, m."recordedAt", m.id), '[]'::jsonb)
    into v_movements from public.movements m;
  select revision into v_revision from public.stock_meta where singleton;

  return jsonb_build_object(
    'suppliers', coalesce((select jsonb_agg(to_jsonb(s) order by s.name) from public.suppliers s), '[]'::jsonb),
    'items', v_items,
    'movements', v_movements,
    'revision', coalesce(v_revision, 0),
    'serverDate', public.business_date()::text
  );
end;
$$;

create or replace function public.create_stock_supplier(p_name text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if p_name is null or char_length(trim(p_name)) not between 1 and 100 then raise exception 'Informe um nome com até 100 caracteres.'; end if;
  insert into public.suppliers (name) values (trim(p_name));
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
exception when unique_violation then raise exception 'Já existe um fornecedor com esse nome.';
end;
$$;

create or replace function public.update_stock_supplier(p_id uuid, p_name text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if p_name is null or char_length(trim(p_name)) not between 1 and 100 then raise exception 'Informe um nome com até 100 caracteres.'; end if;
  update public.suppliers set name = trim(p_name) where id = p_id;
  if not found then raise exception 'Fornecedor não encontrado.'; end if;
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
exception when unique_violation then raise exception 'Já existe um fornecedor com esse nome.';
end;
$$;

create or replace function public.delete_stock_supplier(p_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from public.items where supplier_id = p_id) then raise exception 'Este fornecedor possui itens vinculados e não pode ser excluído.'; end if;
  delete from public.suppliers where id = p_id;
  if not found then raise exception 'Fornecedor não encontrado.'; end if;
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
exception when foreign_key_violation then raise exception 'Este fornecedor está vinculado a itens. Edite os itens e remova o vínculo antes de excluir.';
end;
$$;

create or replace function public.create_stock_item_with_supplier(
  p_category text,
  p_size text,
  p_quantity integer,
  p_minimum integer,
  p_ca text,
  p_supplier_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_size text := coalesce(trim(p_size), '');
  v_ca text := coalesce(trim(p_ca), '');
begin
  if p_supplier_id is not null and not exists (select 1 from public.suppliers where id = p_supplier_id) then raise exception 'Fornecedor não encontrado.'; end if;
  if v_ca !~ '^[0-9]{1,20}$' then raise exception 'Informe o CA usando apenas números.' using errcode = '22023'; end if;
  if p_category not in ('Camiseta curta', 'Camiseta longa', 'Calças', 'Luva branca', 'Luva colorida', 'Capa de chuva', 'Botas PVC', 'Botas comuns', 'Capacete branco', 'Capacete amarelo', 'Capacete branco completo', 'Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Camisas', 'Botas', 'Capacetes', 'Óculos', 'Luvas') then raise exception 'Categoria inválida.' using errcode = '22023'; end if;
  if p_category in ('Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Óculos') then v_size := ''; end if;
  if p_category not in ('Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Óculos') and v_size = '' then raise exception 'Informe o tamanho ou numeração.' using errcode = '22023'; end if;
  if char_length(v_size) > 20 then raise exception 'Tamanho ou numeração inválida.' using errcode = '22023'; end if;
  if p_quantity is null or p_quantity < 0 or p_minimum is null or p_minimum < 0 then raise exception 'As quantidades devem ser inteiros iguais ou maiores que zero.' using errcode = '22023'; end if;
  if exists (select 1 from public.items i where i.category = p_category and lower(trim(i.size)) = lower(v_size) and i.ca = v_ca and i.supplier_id is not distinct from p_supplier_id and i."archivedOn" is null) then
    raise exception 'Já existe um item ativo nessa categoria, tamanho e CA.' using errcode = '23505';
  end if;

  insert into public.items (category, size, quantity, "initialQuantity", "startDate", minimum, ca, supplier_id)
  values (p_category, v_size, p_quantity, p_quantity, public.business_date(), p_minimum, v_ca, p_supplier_id);
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;

create or replace function public.update_stock_item_with_supplier(
  p_item_id uuid,
  p_category text,
  p_size text,
  p_minimum integer,
  p_ca text,
  p_supplier_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_size text := coalesce(trim(p_size), '');
  v_ca text := coalesce(trim(p_ca), '');
begin
  if p_supplier_id is not null and not exists (select 1 from public.suppliers where id = p_supplier_id) then raise exception 'Fornecedor não encontrado.'; end if;
  if v_ca !~ '^[0-9]{1,20}$' then raise exception 'Informe o CA usando apenas números.' using errcode = '22023'; end if;
  if p_category not in ('Camiseta curta', 'Camiseta longa', 'Calças', 'Luva branca', 'Luva colorida', 'Capa de chuva', 'Botas PVC', 'Botas comuns', 'Capacete branco', 'Capacete amarelo', 'Capacete branco completo', 'Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Camisas', 'Botas', 'Capacetes', 'Óculos', 'Luvas') then raise exception 'Categoria inválida.' using errcode = '22023'; end if;
  if p_category in ('Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Óculos') then v_size := ''; end if;
  if p_category not in ('Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Óculos') and v_size = '' then raise exception 'Informe o tamanho ou numeração.' using errcode = '22023'; end if;
  if char_length(v_size) > 20 or p_minimum is null or p_minimum < 0 then raise exception 'Tamanho ou estoque mínimo inválido.' using errcode = '22023'; end if;
  if not exists (select 1 from public.items i where i.id = p_item_id and i."archivedOn" is null) then raise exception 'Esse item não está mais ativo no estoque.' using errcode = 'P0002'; end if;
  if exists (select 1 from public.items i where i.id <> p_item_id and i.category = p_category and lower(trim(i.size)) = lower(v_size) and i.ca = v_ca and i.supplier_id is not distinct from p_supplier_id and i."archivedOn" is null) then
    raise exception 'Já existe um item ativo nessa categoria, tamanho e CA.' using errcode = '23505';
  end if;

  update public.items set category = p_category, size = v_size, minimum = p_minimum, ca = v_ca, supplier_id = p_supplier_id where id = p_item_id;
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;

revoke all on function public.create_stock_supplier(text) from public;
revoke all on function public.update_stock_supplier(uuid, text) from public;
revoke all on function public.delete_stock_supplier(uuid) from public;
revoke all on function public.create_stock_item_with_supplier(text, text, integer, integer, text, uuid) from public;
revoke all on function public.update_stock_item_with_supplier(uuid, text, text, integer, text, uuid) from public;
grant execute on function public.create_stock_supplier(text), public.update_stock_supplier(uuid,text), public.delete_stock_supplier(uuid) to anon, authenticated;
grant execute on function public.create_stock_item_with_supplier(text,text,integer,integer,text,uuid), public.update_stock_item_with_supplier(uuid,text,text,integer,text,uuid) to anon, authenticated;
update public.stock_meta set revision = revision + 1 where singleton;
notify pgrst, 'reload schema';
commit;


-- Grupo Real: reposição de estoque como entrada, preservando a saída separada.
-- Execute no SQL Editor do Supabase antes de usar Repor estoque.
begin;
create or replace function public.replenish_stock_item(
  p_item_id uuid,
  p_quantity integer,
  p_date date,
  p_note text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_initial integer;
  v_start_date date;
  v_archived_on date;
  v_balance integer;
  v_check_date date;
begin
  if p_quantity is null or p_quantity < 1 then raise exception 'A quantidade deve ser maior que zero.' using errcode = '22023'; end if;
  if p_date is null or p_date > public.business_date() then raise exception 'A data da movimentação não pode ser futura.' using errcode = '22023'; end if;
  if char_length(coalesce(p_note, '')) > 120 then raise exception 'A observação deve ter no máximo 120 caracteres.' using errcode = '22023'; end if;

  select "initialQuantity", "startDate", "archivedOn"
    into v_initial, v_start_date, v_archived_on
    from public.items where id = p_item_id for update;
  if not found or v_archived_on is not null then raise exception 'Esse item não está mais ativo no estoque.' using errcode = 'P0002'; end if;
  if p_date < v_start_date then raise exception 'A data deve ser igual ou posterior ao cadastro do item.' using errcode = '22023'; end if;

  select v_initial + coalesce(sum(case when m.type = 'entrada' then m.quantity else -m.quantity end), 0)
    into v_balance from public.movements m where m."itemId" = p_item_id and m.date <= p_date;
  v_balance := v_balance + p_quantity;
  if v_balance < 0 then raise exception 'Saldo insuficiente nessa data.' using errcode = '23514'; end if;

  insert into public.movements ("itemId", type, quantity, date, note)
  values (p_item_id, 'entrada', p_quantity, p_date, coalesce(trim(p_note), ''));

  for v_check_date in
    select distinct m.date from public.movements m where m."itemId" = p_item_id and m.date >= p_date order by m.date
  loop
    select v_initial + coalesce(sum(case when m.type = 'entrada' then m.quantity else -m.quantity end), 0)
      into v_balance from public.movements m where m."itemId" = p_item_id and m.date <= v_check_date;
    if v_balance < 0 then raise exception 'Essa movimentação deixaria o saldo negativo em %.', v_check_date using errcode = '23514'; end if;
  end loop;

  select v_initial + coalesce(sum(case when m.type = 'entrada' then m.quantity else -m.quantity end), 0)
    into v_balance from public.movements m where m."itemId" = p_item_id and m.date <= public.business_date();
  update public.items set quantity = v_balance where id = p_item_id;
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;

revoke all on function public.replenish_stock_item(uuid, integer, date, text) from public;
grant execute on function public.replenish_stock_item(uuid, integer, date, text) to anon, authenticated;
notify pgrst, 'reload schema';
commit;


-- Grupo Real: notas fiscais em reposições. Execute após as migrações anteriores.
-- Usa Supabase Storage com links temporários e o mesmo acesso compartilhado do estoque.
begin;
create table if not exists public.purchase_receipts (
  id uuid primary key,
  movement_id uuid not null unique references public.movements(id) on delete cascade,
  object_path text unique,
  file_name text,
  mime_type text,
  file_size bigint,
  created_at timestamptz not null default now(),
  constraint purchase_receipts_file_check check (
    (object_path is null and file_name is null and mime_type is null and file_size is null)
    or (object_path is not null and file_name is not null and mime_type is not null and file_size is not null
        and char_length(trim(file_name)) between 1 and 200
        and mime_type in ('application/pdf','image/jpeg','image/png','image/webp') and file_size between 1 and 10485760)
  )
);
alter table public.purchase_receipts enable row level security;
revoke all on public.purchase_receipts from anon, authenticated;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('stock-purchase-documents', 'stock-purchase-documents', false, 10485760, array['application/pdf','image/jpeg','image/png','image/webp'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

create or replace function public.receipt_object_is_unattached(p_path text)
returns boolean language sql stable security definer set search_path = '' as $$
  select not exists (select 1 from public.purchase_receipts where object_path = p_path)
$$;
revoke all on function public.receipt_object_is_unattached(text) from public;
grant execute on function public.receipt_object_is_unattached(text) to anon, authenticated;

drop policy if exists grupo_real_receipts_read on storage.objects;
create policy grupo_real_receipts_read on storage.objects for select to anon, authenticated
  using (bucket_id = 'stock-purchase-documents' and name like 'receipts/%');
drop policy if exists grupo_real_receipts_upload on storage.objects;
create policy grupo_real_receipts_upload on storage.objects for insert to anon, authenticated
  with check (bucket_id = 'stock-purchase-documents' and name ~ '^receipts/[0-9a-f-]{36}\.(pdf|jpg|jpeg|png|webp)$');
drop policy if exists grupo_real_receipts_cleanup on storage.objects;
create policy grupo_real_receipts_cleanup on storage.objects for delete to anon, authenticated
  using (bucket_id = 'stock-purchase-documents' and name like 'receipts/%' and public.receipt_object_is_unattached(name));

create or replace function public.stock_state()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_items jsonb;
  v_movements jsonb;
  v_revision bigint;
begin
  select coalesce(jsonb_agg(to_jsonb(i) order by i."createdAt" desc, i.id), '[]'::jsonb)
    into v_items from public.items i;
  select coalesce(jsonb_agg(to_jsonb(m) order by m.date, m."recordedAt", m.id), '[]'::jsonb)
    into v_movements from public.movements m;
  select revision into v_revision from public.stock_meta where singleton;

  return jsonb_build_object(
    'purchaseDocuments', coalesce((select jsonb_agg(to_jsonb(r) order by r.created_at) from public.purchase_receipts r where r.object_path is not null), '[]'::jsonb),
    'suppliers', coalesce((select jsonb_agg(to_jsonb(s) order by s.name) from public.suppliers s), '[]'::jsonb),
    'items', v_items,
    'movements', v_movements,
    'revision', coalesce(v_revision, 0),
    'serverDate', public.business_date()::text
  );
end;
$$;

create or replace function public.replenish_stock_item_with_document(
  p_request_id uuid,
  p_item_id uuid,
  p_quantity integer,
  p_date date,
  p_note text default '',
  p_object_path text default null,
  p_file_name text default null,
  p_mime_type text default null,
  p_file_size bigint default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_movement_id uuid;
  v_existing record;
  v_initial integer;
  v_start_date date;
  v_archived_on date;
  v_balance integer;
  v_check_date date;
begin
  if p_request_id is null then raise exception 'Identificador da reposição obrigatório.' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_request_id::text, 0));
  select r.*, m."itemId" as movement_item_id, m.quantity as movement_quantity, m.date as movement_date, m.note as movement_note
    into v_existing from public.purchase_receipts r join public.movements m on m.id = r.movement_id where r.id = p_request_id;
  if found then
    if v_existing.movement_item_id is not distinct from p_item_id and v_existing.movement_quantity is not distinct from p_quantity
       and v_existing.movement_date is not distinct from p_date and v_existing.movement_note is not distinct from coalesce(trim(p_note), '')
       and v_existing.object_path is not distinct from p_object_path and v_existing.file_name is not distinct from p_file_name
       and v_existing.mime_type is not distinct from p_mime_type and v_existing.file_size is not distinct from p_file_size then
      return public.stock_state();
    end if;
    raise exception 'Esta reposição já foi registrada com outros dados. Consulte o histórico antes de iniciar uma nova.' using errcode = '22023';
  end if;
  if p_object_path is null then
    if p_file_name is not null or p_mime_type is not null or p_file_size is not null then raise exception 'Dados do anexo incompletos.' using errcode = '22023'; end if;
  else
    if p_object_path !~ '^receipts/[0-9a-f-]{36}\.(pdf|jpg|jpeg|png|webp)$'
       or p_file_name is null or char_length(trim(p_file_name)) not between 1 and 200
       or p_mime_type is null or p_mime_type not in ('application/pdf','image/jpeg','image/png','image/webp')
       or p_file_size is null or p_file_size not between 1 and 10485760 then
      raise exception 'Escolha um PDF ou foto válida de até 10 MB.' using errcode = '22023';
    end if;
    if not exists (select 1 from storage.objects o where o.bucket_id = 'stock-purchase-documents' and o.name = p_object_path
                   and o.metadata->>'mimetype' = p_mime_type and (o.metadata->>'size')::bigint = p_file_size) then
      raise exception 'A nota fiscal ainda não foi enviada ou os dados do arquivo não conferem.' using errcode = '22023';
    end if;
  end if;
  if p_quantity is null or p_quantity < 1 then raise exception 'A quantidade deve ser maior que zero.' using errcode = '22023'; end if;
  if p_date is null or p_date > public.business_date() then raise exception 'A data da movimentação não pode ser futura.' using errcode = '22023'; end if;
  if char_length(coalesce(p_note, '')) > 120 then raise exception 'A observação deve ter no máximo 120 caracteres.' using errcode = '22023'; end if;

  select "initialQuantity", "startDate", "archivedOn"
    into v_initial, v_start_date, v_archived_on
    from public.items where id = p_item_id for update;
  if not found or v_archived_on is not null then raise exception 'Esse item não está mais ativo no estoque.' using errcode = 'P0002'; end if;
  if p_date < v_start_date then raise exception 'A data deve ser igual ou posterior ao cadastro do item.' using errcode = '22023'; end if;

  select v_initial + coalesce(sum(case when m.type = 'entrada' then m.quantity else -m.quantity end), 0)
    into v_balance from public.movements m where m."itemId" = p_item_id and m.date <= p_date;
  v_balance := v_balance + p_quantity;
  if v_balance < 0 then raise exception 'Saldo insuficiente nessa data.' using errcode = '23514'; end if;

  insert into public.movements ("itemId", type, quantity, date, note)
  values (p_item_id, 'entrada', p_quantity, p_date, coalesce(trim(p_note), '')) returning id into v_movement_id;

  insert into public.purchase_receipts (id, movement_id, object_path, file_name, mime_type, file_size)
  values (p_request_id, v_movement_id, p_object_path, p_file_name, p_mime_type, p_file_size);

  for v_check_date in
    select distinct m.date from public.movements m where m."itemId" = p_item_id and m.date >= p_date order by m.date
  loop
    select v_initial + coalesce(sum(case when m.type = 'entrada' then m.quantity else -m.quantity end), 0)
      into v_balance from public.movements m where m."itemId" = p_item_id and m.date <= v_check_date;
    if v_balance < 0 then raise exception 'Essa movimentação deixaria o saldo negativo em %.', v_check_date using errcode = '23514'; end if;
  end loop;

  select v_initial + coalesce(sum(case when m.type = 'entrada' then m.quantity else -m.quantity end), 0)
    into v_balance from public.movements m where m."itemId" = p_item_id and m.date <= public.business_date();
  update public.items set quantity = v_balance where id = p_item_id;
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;

revoke all on function public.replenish_stock_item_with_document(uuid, uuid, integer, date, text, text, text, text, bigint) from public;
grant execute on function public.replenish_stock_item_with_document(uuid, uuid, integer, date, text, text, text, text, bigint) to anon, authenticated;
update public.stock_meta set revision = revision + 1 where singleton;
notify pgrst, 'reload schema';
commit;


-- Grupo Real: notas no cadastro inicial e anexos posteriores pelo histórico.
-- Execute após supabase-purchase-documents-migration.sql. Não modifica os saldos.
begin;
alter table public.purchase_receipts alter column movement_id drop not null;
alter table public.purchase_receipts add column if not exists item_id uuid references public.items(id) on delete cascade;
alter table public.purchase_receipts drop constraint if exists purchase_receipts_source_check;
alter table public.purchase_receipts add constraint purchase_receipts_source_check check ((movement_id is null) <> (item_id is null));
create unique index if not exists purchase_receipts_initial_item_idx on public.purchase_receipts(item_id) where item_id is not null;

create or replace function public.validate_stock_purchase_file(p_object_path text, p_file_name text, p_mime_type text, p_file_size bigint)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if p_object_path is null then
    if p_file_name is not null or p_mime_type is not null or p_file_size is not null then raise exception 'Dados do anexo incompletos.' using errcode = '22023'; end if;
    return;
  end if;
  if p_object_path !~ '^receipts/[0-9a-f-]{36}\.(pdf|jpg|jpeg|png|webp)$'
     or p_file_name is null or char_length(trim(p_file_name)) not between 1 and 200
     or p_mime_type is null or p_mime_type not in ('application/pdf','image/jpeg','image/png','image/webp')
     or p_file_size is null or p_file_size not between 1 and 10485760 then raise exception 'Escolha um PDF ou foto válida de até 10 MB.' using errcode = '22023'; end if;
  if not exists (select 1 from storage.objects o where o.bucket_id = 'stock-purchase-documents' and o.name = p_object_path and o.metadata->>'mimetype' = p_mime_type and (o.metadata->>'size')::bigint = p_file_size) then
    raise exception 'A nota fiscal ainda não foi enviada ou os dados do arquivo não conferem.' using errcode = '22023';
  end if;
end;
$$;
revoke all on function public.validate_stock_purchase_file(text,text,text,bigint) from public, anon, authenticated;

create or replace function public.create_stock_item_with_document(
  p_request_id uuid,
  p_category text,
  p_size text,
  p_quantity integer,
  p_minimum integer,
  p_ca text,
  p_supplier_id uuid,
  p_object_path text default null,
  p_file_name text default null,
  p_mime_type text default null,
  p_file_size bigint default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_new_item_id uuid;
  v_existing record;
  v_size text := coalesce(trim(p_size), '');
  v_ca text := coalesce(trim(p_ca), '');
begin
  if p_request_id is null then raise exception 'Identificador do cadastro obrigatório.' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_request_id::text, 0));
  perform public.validate_stock_purchase_file(p_object_path, p_file_name, p_mime_type, p_file_size);
  if p_supplier_id is not null and not exists (select 1 from public.suppliers where id = p_supplier_id) then raise exception 'Fornecedor não encontrado.'; end if;
  if v_ca !~ '^[0-9]{1,20}$' then raise exception 'Informe o CA usando apenas números.' using errcode = '22023'; end if;
  if p_category not in ('Camiseta curta', 'Camiseta longa', 'Calças', 'Luva branca', 'Luva colorida', 'Capa de chuva', 'Botas PVC', 'Botas comuns', 'Capacete branco', 'Capacete amarelo', 'Capacete branco completo', 'Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Camisas', 'Botas', 'Capacetes', 'Óculos', 'Luvas') then raise exception 'Categoria inválida.' using errcode = '22023'; end if;
  if p_category in ('Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Óculos') then v_size := ''; end if;
  if p_category not in ('Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Óculos') and v_size = '' then raise exception 'Informe o tamanho ou numeração.' using errcode = '22023'; end if;
  if char_length(v_size) > 20 then raise exception 'Tamanho ou numeração inválida.' using errcode = '22023'; end if;
  if p_quantity is null or p_quantity < 0 or p_minimum is null or p_minimum < 0 then raise exception 'As quantidades devem ser inteiros iguais ou maiores que zero.' using errcode = '22023'; end if;
  select r.*, i.category as item_category, i.size as item_size, i.ca as item_ca, i."initialQuantity" as item_quantity, i.minimum as item_minimum, i.supplier_id as item_supplier
    into v_existing from public.purchase_receipts r left join public.items i on i.id = r.item_id where r.id = p_request_id;
  if found then
    if v_existing.item_category is not distinct from p_category and v_existing.item_size is not distinct from v_size
       and v_existing.item_ca is not distinct from v_ca and v_existing.item_quantity is not distinct from p_quantity
       and v_existing.item_minimum is not distinct from p_minimum and v_existing.item_supplier is not distinct from p_supplier_id
       and v_existing.object_path is not distinct from p_object_path and v_existing.file_name is not distinct from p_file_name
       and v_existing.mime_type is not distinct from p_mime_type and v_existing.file_size is not distinct from p_file_size then return public.stock_state(); end if;
    raise exception 'Este cadastro já foi registrado com outros dados. Consulte o estoque antes de iniciar um novo.' using errcode = '22023';
  end if;
  if exists (select 1 from public.items i where i.category = p_category and lower(trim(i.size)) = lower(v_size) and i.ca = v_ca and i.supplier_id is not distinct from p_supplier_id and i."archivedOn" is null) then
    raise exception 'Já existe um item ativo nessa categoria, tamanho e CA.' using errcode = '23505';
  end if;

  insert into public.items (category, size, quantity, "initialQuantity", "startDate", minimum, ca, supplier_id)
  values (p_category, v_size, p_quantity, p_quantity, public.business_date(), p_minimum, v_ca, p_supplier_id) returning id into v_new_item_id;
  insert into public.purchase_receipts (id, item_id, object_path, file_name, mime_type, file_size)
  values (p_request_id, v_new_item_id, p_object_path, p_file_name, p_mime_type, p_file_size);
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;

create or replace function public.attach_stock_purchase_document(
  p_request_id uuid, p_target_type text, p_target_id uuid,
  p_object_path text, p_file_name text, p_mime_type text, p_file_size bigint
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_existing public.purchase_receipts%rowtype;
begin
  if p_request_id is null or p_target_id is null or p_target_type is null or p_target_type not in ('initial','movement') then raise exception 'Recebimento inválido.' using errcode = '22023'; end if;
  if p_object_path is null then raise exception 'Selecione a nota fiscal.' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_target_type || ':' || p_target_id::text, 1));
  if p_target_type = 'initial' then
    perform 1 from public.items where id = p_target_id for update;
    if not found then raise exception 'Item não encontrado.' using errcode = 'P0002'; end if;
    select * into v_existing from public.purchase_receipts where item_id = p_target_id for update;
  else
    perform 1 from public.movements where id = p_target_id and type = 'entrada' for update;
    if not found then raise exception 'Só é possível anexar uma nota a um recebimento de estoque.' using errcode = 'P0002'; end if;
    select * into v_existing from public.purchase_receipts where movement_id = p_target_id for update;
  end if;
  if v_existing.object_path is not null then
    if v_existing.object_path = p_object_path and v_existing.file_name = p_file_name and v_existing.mime_type = p_mime_type and v_existing.file_size = p_file_size then return public.stock_state(); end if;
    raise exception 'Este recebimento já possui uma nota fiscal. Abra a nota existente pelo histórico.' using errcode = '23505';
  end if;
  perform public.validate_stock_purchase_file(p_object_path, p_file_name, p_mime_type, p_file_size);
  if v_existing.id is not null then
    update public.purchase_receipts set object_path = p_object_path, file_name = p_file_name, mime_type = p_mime_type, file_size = p_file_size where id = v_existing.id;
  else
    insert into public.purchase_receipts (id, movement_id, item_id, object_path, file_name, mime_type, file_size)
    values (p_request_id, case when p_target_type = 'movement' then p_target_id end, case when p_target_type = 'initial' then p_target_id end, p_object_path, p_file_name, p_mime_type, p_file_size);
  end if;
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;

revoke all on function public.create_stock_item_with_document(uuid,text,text,integer,integer,text,uuid,text,text,text,bigint) from public;
revoke all on function public.attach_stock_purchase_document(uuid,text,uuid,text,text,text,bigint) from public;
grant execute on function public.create_stock_item_with_document(uuid,text,text,integer,integer,text,uuid,text,text,text,bigint) to anon, authenticated;
grant execute on function public.attach_stock_purchase_document(uuid,text,uuid,text,text,text,bigint) to anon, authenticated;
update public.stock_meta set revision = revision + 1 where singleton;
notify pgrst, 'reload schema';
commit;

-- Grupo Real: categorias personalizadas, fornecedores completos e CA por categoria.
-- Execute uma vez no SQL Editor antes de instalar a nova versão. Pode ser reexecutado.
begin;
create table if not exists public.stock_categories (
 name text primary key check (char_length(trim(name)) between 1 and 100),
 sizes text[] not null default '{}', requires_ca boolean not null default true, legacy boolean not null default false
);
create unique index if not exists stock_categories_name_unique on public.stock_categories(lower(trim(name)));
alter table public.stock_categories enable row level security;
revoke all on public.stock_categories from public, anon, authenticated;
insert into public.stock_categories(name,sizes,requires_ca,legacy) values ('Camiseta curta',array['P','M','G','GG','XG','EXG']::text[],false,false) on conflict(name) do nothing;
insert into public.stock_categories(name,sizes,requires_ca,legacy) values ('Camiseta longa',array['P','M','G','GG','XG','EXG']::text[],false,false) on conflict(name) do nothing;
insert into public.stock_categories(name,sizes,requires_ca,legacy) values ('Calças',array['P','M','G','GG','XG','EXG']::text[],false,false) on conflict(name) do nothing;
insert into public.stock_categories(name,sizes,requires_ca,legacy) values ('Luva branca',array['P','M','G','GG','XG']::text[],true,false) on conflict(name) do nothing;
insert into public.stock_categories(name,sizes,requires_ca,legacy) values ('Luva colorida',array['P','M','G','GG','XG']::text[],true,false) on conflict(name) do nothing;
insert into public.stock_categories(name,sizes,requires_ca,legacy) values ('Capa de chuva',array['P','M','G','GG','XG']::text[],true,false) on conflict(name) do nothing;
insert into public.stock_categories(name,sizes,requires_ca,legacy) values ('Botas PVC',array['34','35','36','37','38','39','40','41','42','43','44','45','46','47','48']::text[],true,false) on conflict(name) do nothing;
insert into public.stock_categories(name,sizes,requires_ca,legacy) values ('Botas comuns',array['34','35','36','37','38','39','40','41','42','43','44','45','46','47','48']::text[],true,false) on conflict(name) do nothing;
insert into public.stock_categories(name,sizes,requires_ca,legacy) values ('Capacete branco',array['54','56','58','60','62','64']::text[],true,false) on conflict(name) do nothing;
insert into public.stock_categories(name,sizes,requires_ca,legacy) values ('Capacete amarelo',array['54','56','58','60','62','64']::text[],true,false) on conflict(name) do nothing;
insert into public.stock_categories(name,sizes,requires_ca,legacy) values ('Capacete branco completo',array['54','56','58','60','62','64']::text[],true,false) on conflict(name) do nothing;
insert into public.stock_categories(name,sizes,requires_ca,legacy) values ('Protetor lombar',array['P','M','G','GG','XG']::text[],true,false) on conflict(name) do nothing;
insert into public.stock_categories(name,sizes,requires_ca,legacy) values ('Protetor facial',array[]::text[],true,false) on conflict(name) do nothing;
insert into public.stock_categories(name,sizes,requires_ca,legacy) values ('Cinturão paraquedista',array[]::text[],true,false) on conflict(name) do nothing;
insert into public.stock_categories(name,sizes,requires_ca,legacy) values ('Protetor ocular',array[]::text[],true,false) on conflict(name) do nothing;
insert into public.stock_categories(name,sizes,requires_ca,legacy) values ('Óculos de grau',array[]::text[],true,false) on conflict(name) do nothing;
insert into public.stock_categories(name,sizes,requires_ca,legacy) values ('Óculos escuro',array[]::text[],true,false) on conflict(name) do nothing;
insert into public.stock_categories(name,sizes,requires_ca,legacy) values ('Óculos transparente',array[]::text[],true,false) on conflict(name) do nothing;
insert into public.stock_categories(name,sizes,requires_ca,legacy) values ('Camisas',array['P','M','G','GG']::text[],false,true) on conflict(name) do nothing;
insert into public.stock_categories(name,sizes,requires_ca,legacy) values ('Botas',array['34','35','36','37','38','39','40','41','42','43','44','45','46','47','48']::text[],true,true) on conflict(name) do nothing;
insert into public.stock_categories(name,sizes,requires_ca,legacy) values ('Capacetes',array['54','56','58','60','62','64']::text[],true,true) on conflict(name) do nothing;
insert into public.stock_categories(name,sizes,requires_ca,legacy) values ('Óculos',array[]::text[],true,true) on conflict(name) do nothing;
insert into public.stock_categories(name,sizes,requires_ca,legacy) values ('Luvas',array['P','M','G','GG','XG']::text[],true,true) on conflict(name) do nothing;
insert into public.stock_categories(name, legacy) select distinct category, true from public.items on conflict do nothing;
alter table public.items drop constraint if exists items_category_check;
alter table public.items drop constraint if exists items_category_fkey;
alter table public.items add constraint items_category_fkey foreign key(category) references public.stock_categories(name);
alter table public.suppliers add column if not exists address text not null default '' check(char_length(address)<=300);
alter table public.suppliers add column if not exists contact_name text not null default '' check(char_length(contact_name)<=100);
alter table public.suppliers add column if not exists contact text not null default '' check(char_length(contact)<=150);
create or replace function public.create_stock_category(p_name text,p_sizes text[],p_requires_ca boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_sizes text[];
begin
 if p_name is null or char_length(trim(p_name)) not between 1 and 100 or p_requires_ca is null then raise exception 'Informe o nome da categoria e a regra de CA.'; end if;
 if coalesce(cardinality(p_sizes),0)>30 or exists(select 1 from unnest(p_sizes) s where s is null or char_length(trim(s)) not between 1 and 20) then raise exception 'Informe até 30 tamanhos, com até 20 caracteres cada.'; end if;
 select coalesce(array_agg(s order by first_pos),'{}') into v_sizes from (select trim(s) s,min(pos) first_pos from unnest(p_sizes) with ordinality t(s,pos) group by trim(s)) q;
 insert into public.stock_categories(name,sizes,requires_ca) values(trim(p_name),v_sizes,p_requires_ca);
 update public.stock_meta set revision=revision+1 where singleton;
 return public.stock_state();
exception when unique_violation then raise exception 'Já existe uma categoria com esse nome.';
end; $$;
revoke all on function public.create_stock_category(text,text[],boolean) from public;
grant execute on function public.create_stock_category(text,text[],boolean) to anon,authenticated;
create or replace function public.validate_stock_category(p_category text,p_size text,p_ca text)
returns void language plpgsql security definer set search_path='' as $$
declare v_category public.stock_categories%rowtype;
begin
 select * into v_category from public.stock_categories where name=p_category;
 if not found then raise exception 'Categoria inválida.' using errcode='22023'; end if;
 if v_category.requires_ca and coalesce(trim(p_ca),'') !~ '^[0-9]{1,20}$' then raise exception 'Informe o CA usando apenas números.' using errcode='22023'; end if;
 if not v_category.requires_ca and coalesce(trim(p_ca),'') <> '' and trim(p_ca) !~ '^[0-9]{1,20}$' then raise exception 'CA inválido.'; end if;
 if cardinality(v_category.sizes)>0 and coalesce(trim(p_size),'')='' then raise exception 'Informe o tamanho ou numeração.' using errcode='22023'; end if;
 if char_length(coalesce(p_size,''))>20 then raise exception 'Tamanho inválido.'; end if;
end; $$;
revoke all on function public.validate_stock_category(text,text,text) from public,anon,authenticated;
drop function if exists public.create_stock_supplier(text);
create or replace function public.create_stock_supplier(p_name text, p_address text default '', p_contact_name text default '', p_contact text default '')
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if char_length(coalesce(p_address,''))>300 or char_length(coalesce(p_contact_name,''))>100 or char_length(coalesce(p_contact,''))>150 then raise exception 'Endereço ou contato muito longo.'; end if;
  if p_name is null or char_length(trim(p_name)) not between 1 and 100 then raise exception 'Informe um nome com até 100 caracteres.'; end if;
  insert into public.suppliers (name,address,contact_name,contact) values (trim(p_name),trim(coalesce(p_address,'')),trim(coalesce(p_contact_name,'')),trim(coalesce(p_contact,'')));
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
exception when unique_violation then raise exception 'Já existe um fornecedor com esse nome.';
end;
$$;
revoke all on function public.create_stock_supplier(text,text,text,text) from public;
grant execute on function public.create_stock_supplier(text,text,text,text) to anon,authenticated;
drop function if exists public.update_stock_supplier(uuid,text);
create or replace function public.update_stock_supplier(p_id uuid, p_name text, p_address text default '', p_contact_name text default '', p_contact text default '')
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if char_length(coalesce(p_address,''))>300 or char_length(coalesce(p_contact_name,''))>100 or char_length(coalesce(p_contact,''))>150 then raise exception 'Endereço ou contato muito longo.'; end if;
  if p_name is null or char_length(trim(p_name)) not between 1 and 100 then raise exception 'Informe um nome com até 100 caracteres.'; end if;
  update public.suppliers set name = trim(p_name),address=trim(coalesce(p_address,'')),contact_name=trim(coalesce(p_contact_name,'')),contact=trim(coalesce(p_contact,'')) where id = p_id;
  if not found then raise exception 'Fornecedor não encontrado.'; end if;
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
exception when unique_violation then raise exception 'Já existe um fornecedor com esse nome.';
end;
$$;
revoke all on function public.update_stock_supplier(uuid,text,text,text,text) from public;
grant execute on function public.update_stock_supplier(uuid,text,text,text,text) to anon,authenticated;
create or replace function public.stock_state()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_items jsonb;
  v_movements jsonb;
  v_revision bigint;
begin
  select coalesce(jsonb_agg(to_jsonb(i) order by i."createdAt" desc, i.id), '[]'::jsonb)
    into v_items from public.items i;
  select coalesce(jsonb_agg(to_jsonb(m) order by m.date, m."recordedAt", m.id), '[]'::jsonb)
    into v_movements from public.movements m;
  select revision into v_revision from public.stock_meta where singleton;

  return jsonb_build_object(
    'categories', coalesce((select jsonb_agg(to_jsonb(c) order by c.legacy,c.name) from public.stock_categories c),'[]'::jsonb),
    'purchaseDocuments', coalesce((select jsonb_agg(to_jsonb(r) order by r.created_at) from public.purchase_receipts r where r.object_path is not null), '[]'::jsonb),
    'suppliers', coalesce((select jsonb_agg(to_jsonb(s) order by s.name) from public.suppliers s), '[]'::jsonb),
    'items', v_items,
    'movements', v_movements,
    'revision', coalesce(v_revision, 0),
    'serverDate', public.business_date()::text
  );
end;
$$;
create or replace function public.create_stock_item_with_supplier(
  p_category text,
  p_size text,
  p_quantity integer,
  p_minimum integer,
  p_ca text,
  p_supplier_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_size text := coalesce(trim(p_size), '');
  v_ca text := coalesce(trim(p_ca), '');
begin
  if p_supplier_id is not null and not exists (select 1 from public.suppliers where id = p_supplier_id) then raise exception 'Fornecedor não encontrado.'; end if;
  perform public.validate_stock_category(p_category,v_size,v_ca);
  if not exists(select 1 from public.stock_categories where name=p_category and cardinality(sizes)>0) then v_size := ''; end if;
  if char_length(v_size) > 20 then raise exception 'Tamanho ou numeração inválida.' using errcode = '22023'; end if;
  if p_quantity is null or p_quantity < 0 or p_minimum is null or p_minimum < 0 then raise exception 'As quantidades devem ser inteiros iguais ou maiores que zero.' using errcode = '22023'; end if;
  if exists (select 1 from public.items i where i.category = p_category and lower(trim(i.size)) = lower(v_size) and i.ca = v_ca and i.supplier_id is not distinct from p_supplier_id and i."archivedOn" is null) then
    raise exception 'Já existe um item ativo nessa categoria, tamanho e CA.' using errcode = '23505';
  end if;

  insert into public.items (category, size, quantity, "initialQuantity", "startDate", minimum, ca, supplier_id)
  values (p_category, v_size, p_quantity, p_quantity, public.business_date(), p_minimum, v_ca, p_supplier_id);
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;
create or replace function public.update_stock_item_with_supplier(
  p_item_id uuid,
  p_category text,
  p_size text,
  p_minimum integer,
  p_ca text,
  p_supplier_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_size text := coalesce(trim(p_size), '');
  v_ca text := coalesce(trim(p_ca), '');
begin
  if p_supplier_id is not null and not exists (select 1 from public.suppliers where id = p_supplier_id) then raise exception 'Fornecedor não encontrado.'; end if;
  perform public.validate_stock_category(p_category,v_size,v_ca);
  if not exists(select 1 from public.stock_categories where name=p_category and cardinality(sizes)>0) then v_size := ''; end if;
  if char_length(v_size) > 20 or p_minimum is null or p_minimum < 0 then raise exception 'Tamanho ou estoque mínimo inválido.' using errcode = '22023'; end if;
  if not exists (select 1 from public.items i where i.id = p_item_id and i."archivedOn" is null) then raise exception 'Esse item não está mais ativo no estoque.' using errcode = 'P0002'; end if;
  if exists (select 1 from public.items i where i.id <> p_item_id and i.category = p_category and lower(trim(i.size)) = lower(v_size) and i.ca = v_ca and i.supplier_id is not distinct from p_supplier_id and i."archivedOn" is null) then
    raise exception 'Já existe um item ativo nessa categoria, tamanho e CA.' using errcode = '23505';
  end if;

  update public.items set category = p_category, size = v_size, minimum = p_minimum, ca = v_ca, supplier_id = p_supplier_id where id = p_item_id;
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;
create or replace function public.create_stock_item_with_document(
  p_request_id uuid,
  p_category text,
  p_size text,
  p_quantity integer,
  p_minimum integer,
  p_ca text,
  p_supplier_id uuid,
  p_object_path text default null,
  p_file_name text default null,
  p_mime_type text default null,
  p_file_size bigint default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_new_item_id uuid;
  v_existing record;
  v_size text := coalesce(trim(p_size), '');
  v_ca text := coalesce(trim(p_ca), '');
begin
  if p_request_id is null then raise exception 'Identificador do cadastro obrigatório.' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_request_id::text, 0));
  perform public.validate_stock_purchase_file(p_object_path, p_file_name, p_mime_type, p_file_size);
  if p_supplier_id is not null and not exists (select 1 from public.suppliers where id = p_supplier_id) then raise exception 'Fornecedor não encontrado.'; end if;
  perform public.validate_stock_category(p_category,v_size,v_ca);
  if not exists(select 1 from public.stock_categories where name=p_category and cardinality(sizes)>0) then v_size := ''; end if;
  if char_length(v_size) > 20 then raise exception 'Tamanho ou numeração inválida.' using errcode = '22023'; end if;
  if p_quantity is null or p_quantity < 0 or p_minimum is null or p_minimum < 0 then raise exception 'As quantidades devem ser inteiros iguais ou maiores que zero.' using errcode = '22023'; end if;
  select r.*, i.category as item_category, i.size as item_size, i.ca as item_ca, i."initialQuantity" as item_quantity, i.minimum as item_minimum, i.supplier_id as item_supplier
    into v_existing from public.purchase_receipts r left join public.items i on i.id = r.item_id where r.id = p_request_id;
  if found then
    if v_existing.item_category is not distinct from p_category and v_existing.item_size is not distinct from v_size
       and v_existing.item_ca is not distinct from v_ca and v_existing.item_quantity is not distinct from p_quantity
       and v_existing.item_minimum is not distinct from p_minimum and v_existing.item_supplier is not distinct from p_supplier_id
       and v_existing.object_path is not distinct from p_object_path and v_existing.file_name is not distinct from p_file_name
       and v_existing.mime_type is not distinct from p_mime_type and v_existing.file_size is not distinct from p_file_size then return public.stock_state(); end if;
    raise exception 'Este cadastro já foi registrado com outros dados. Consulte o estoque antes de iniciar um novo.' using errcode = '22023';
  end if;
  if exists (select 1 from public.items i where i.category = p_category and lower(trim(i.size)) = lower(v_size) and i.ca = v_ca and i.supplier_id is not distinct from p_supplier_id and i."archivedOn" is null) then
    raise exception 'Já existe um item ativo nessa categoria, tamanho e CA.' using errcode = '23505';
  end if;

  insert into public.items (category, size, quantity, "initialQuantity", "startDate", minimum, ca, supplier_id)
  values (p_category, v_size, p_quantity, p_quantity, public.business_date(), p_minimum, v_ca, p_supplier_id) returning id into v_new_item_id;
  insert into public.purchase_receipts (id, item_id, object_path, file_name, mime_type, file_size)
  values (p_request_id, v_new_item_id, p_object_path, p_file_name, p_mime_type, p_file_size);
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;
update public.stock_meta set revision=revision+1 where singleton;
notify pgrst,'reload schema';
commit;

-- Grupo Real e Dexco: estoques independentes, mantendo todos os registros atuais no Grupo Real.
-- Execute após supabase-custom-catalog-migration.sql. Pode ser reexecutado.
begin;
create or replace function public.stock_inventory()
returns text language sql stable set search_path='' as $$
 select case when current_setting('grupo_real.inventory',true)='dexco' then 'dexco' else 'real' end
$$;
revoke all on function public.stock_inventory() from public,anon,authenticated;
alter table public.items add column if not exists inventory text not null default 'real' check(inventory in ('real','dexco'));
alter table public.items alter column inventory set default public.stock_inventory();
drop index if exists public.active_category_size_unique_idx;
create unique index active_category_size_unique_idx on public.items(inventory,category,(lower(trim(size))),ca,(coalesce(supplier_id,'00000000-0000-0000-0000-000000000000'::uuid))) where "archivedOn" is null;
create index if not exists items_inventory_idx on public.items(inventory);
create or replace function public.assert_stock_inventory_item(p_id uuid)
returns void language plpgsql security definer set search_path='' as $$
begin
 if not exists(select 1 from public.items where id=p_id and inventory=public.stock_inventory()) then raise exception 'Item não encontrado neste estoque.' using errcode='P0002'; end if;
end; $$;
revoke all on function public.assert_stock_inventory_item(uuid) from public,anon,authenticated;
create or replace function public.stock_state()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_items jsonb;
  v_movements jsonb;
  v_revision bigint;
begin
  select coalesce(jsonb_agg(to_jsonb(i) order by i."createdAt" desc, i.id), '[]'::jsonb)
    into v_items from public.items i where i.inventory=public.stock_inventory();
  select coalesce(jsonb_agg(to_jsonb(m) order by m.date, m."recordedAt", m.id), '[]'::jsonb)
    into v_movements from public.movements m join public.items i on i.id=m."itemId" where i.inventory=public.stock_inventory();
  select revision into v_revision from public.stock_meta where singleton;

  return jsonb_build_object(
    'inventory', public.stock_inventory(),
    'categories', coalesce((select jsonb_agg(to_jsonb(c) order by c.legacy,c.name) from public.stock_categories c),'[]'::jsonb),
    'purchaseDocuments', coalesce((select jsonb_agg(to_jsonb(r) order by r.created_at) from public.purchase_receipts r where r.object_path is not null and exists(select 1 from public.items i where i.inventory=public.stock_inventory() and (i.id=r.item_id or exists(select 1 from public.movements m where m.id=r.movement_id and m."itemId"=i.id)))), '[]'::jsonb),
    'suppliers', coalesce((select jsonb_agg(to_jsonb(s) order by s.name) from public.suppliers s), '[]'::jsonb),
    'items', v_items,
    'movements', v_movements,
    'revision', coalesce(v_revision, 0),
    'serverDate', public.business_date()::text
  );
end;
$$;
create or replace function public.create_stock_item(
  p_category text,
  p_size text,
  p_quantity integer,
  p_minimum integer
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_size text := coalesce(trim(p_size), '');
begin
  if p_category not in ('Camiseta curta', 'Camiseta longa', 'Calças', 'Luva branca', 'Luva colorida', 'Capa de chuva', 'Botas PVC', 'Botas comuns', 'Capacete branco', 'Capacete amarelo', 'Capacete branco completo', 'Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Camisas', 'Botas', 'Capacetes', 'Óculos', 'Luvas') then raise exception 'Categoria inválida.' using errcode = '22023'; end if;
  if p_category in ('Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Óculos') then v_size := ''; end if;
  if p_category not in ('Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Óculos') and v_size = '' then raise exception 'Informe o tamanho ou numeração.' using errcode = '22023'; end if;
  if char_length(v_size) > 20 then raise exception 'Tamanho ou numeração inválida.' using errcode = '22023'; end if;
  if p_quantity is null or p_quantity < 0 or p_minimum is null or p_minimum < 0 then raise exception 'As quantidades devem ser inteiros iguais ou maiores que zero.' using errcode = '22023'; end if;
  if exists (select 1 from public.items i where i.inventory = public.stock_inventory() and i.category = p_category and lower(trim(i.size)) = lower(v_size) and i."archivedOn" is null) then
    raise exception 'Já existe um item ativo nessa categoria e tamanho.' using errcode = '23505';
  end if;

  insert into public.items (category, size, quantity, "initialQuantity", "startDate", minimum)
  values (p_category, v_size, p_quantity, p_quantity, public.business_date(), p_minimum);
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;
create or replace function public.update_stock_item(
  p_item_id uuid,
  p_category text,
  p_size text,
  p_minimum integer
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_size text := coalesce(trim(p_size), '');
begin
  perform public.assert_stock_inventory_item(p_item_id);
  if p_category not in ('Camiseta curta', 'Camiseta longa', 'Calças', 'Luva branca', 'Luva colorida', 'Capa de chuva', 'Botas PVC', 'Botas comuns', 'Capacete branco', 'Capacete amarelo', 'Capacete branco completo', 'Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Camisas', 'Botas', 'Capacetes', 'Óculos', 'Luvas') then raise exception 'Categoria inválida.' using errcode = '22023'; end if;
  if p_category in ('Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Óculos') then v_size := ''; end if;
  if p_category not in ('Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Óculos') and v_size = '' then raise exception 'Informe o tamanho ou numeração.' using errcode = '22023'; end if;
  if char_length(v_size) > 20 or p_minimum is null or p_minimum < 0 then raise exception 'Tamanho ou estoque mínimo inválido.' using errcode = '22023'; end if;
  if not exists (select 1 from public.items i where i.id = p_item_id and i."archivedOn" is null) then raise exception 'Esse item não está mais ativo no estoque.' using errcode = 'P0002'; end if;
  if exists (select 1 from public.items i where i.id <> p_item_id and i.inventory = public.stock_inventory() and i.category = p_category and lower(trim(i.size)) = lower(v_size) and i."archivedOn" is null) then
    raise exception 'Já existe um item ativo nessa categoria e tamanho.' using errcode = '23505';
  end if;

  update public.items set category = p_category, size = v_size, minimum = p_minimum where id = p_item_id;
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;
create or replace function public.create_stock_item_with_ca(
  p_category text,
  p_size text,
  p_quantity integer,
  p_minimum integer,
  p_ca text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_size text := coalesce(trim(p_size), '');
  v_ca text := coalesce(trim(p_ca), '');
begin
  if v_ca !~ '^[0-9]{1,20}$' then raise exception 'Informe o CA usando apenas números.' using errcode = '22023'; end if;
  if p_category not in ('Camiseta curta', 'Camiseta longa', 'Calças', 'Luva branca', 'Luva colorida', 'Capa de chuva', 'Botas PVC', 'Botas comuns', 'Capacete branco', 'Capacete amarelo', 'Capacete branco completo', 'Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Camisas', 'Botas', 'Capacetes', 'Óculos', 'Luvas') then raise exception 'Categoria inválida.' using errcode = '22023'; end if;
  if p_category in ('Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Óculos') then v_size := ''; end if;
  if p_category not in ('Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Óculos') and v_size = '' then raise exception 'Informe o tamanho ou numeração.' using errcode = '22023'; end if;
  if char_length(v_size) > 20 then raise exception 'Tamanho ou numeração inválida.' using errcode = '22023'; end if;
  if p_quantity is null or p_quantity < 0 or p_minimum is null or p_minimum < 0 then raise exception 'As quantidades devem ser inteiros iguais ou maiores que zero.' using errcode = '22023'; end if;
  if exists (select 1 from public.items i where i.inventory = public.stock_inventory() and i.category = p_category and lower(trim(i.size)) = lower(v_size) and i.ca = v_ca and i."archivedOn" is null) then
    raise exception 'Já existe um item ativo nessa categoria, tamanho e CA.' using errcode = '23505';
  end if;

  insert into public.items (category, size, quantity, "initialQuantity", "startDate", minimum, ca)
  values (p_category, v_size, p_quantity, p_quantity, public.business_date(), p_minimum, v_ca);
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;
create or replace function public.update_stock_item_with_ca(
  p_item_id uuid,
  p_category text,
  p_size text,
  p_minimum integer,
  p_ca text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_size text := coalesce(trim(p_size), '');
  v_ca text := coalesce(trim(p_ca), '');
begin
  perform public.assert_stock_inventory_item(p_item_id);
  if v_ca !~ '^[0-9]{1,20}$' then raise exception 'Informe o CA usando apenas números.' using errcode = '22023'; end if;
  if p_category not in ('Camiseta curta', 'Camiseta longa', 'Calças', 'Luva branca', 'Luva colorida', 'Capa de chuva', 'Botas PVC', 'Botas comuns', 'Capacete branco', 'Capacete amarelo', 'Capacete branco completo', 'Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Camisas', 'Botas', 'Capacetes', 'Óculos', 'Luvas') then raise exception 'Categoria inválida.' using errcode = '22023'; end if;
  if p_category in ('Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Óculos') then v_size := ''; end if;
  if p_category not in ('Protetor facial', 'Cinturão paraquedista', 'Protetor ocular', 'Óculos de grau', 'Óculos escuro', 'Óculos transparente', 'Óculos') and v_size = '' then raise exception 'Informe o tamanho ou numeração.' using errcode = '22023'; end if;
  if char_length(v_size) > 20 or p_minimum is null or p_minimum < 0 then raise exception 'Tamanho ou estoque mínimo inválido.' using errcode = '22023'; end if;
  if not exists (select 1 from public.items i where i.id = p_item_id and i."archivedOn" is null) then raise exception 'Esse item não está mais ativo no estoque.' using errcode = 'P0002'; end if;
  if exists (select 1 from public.items i where i.id <> p_item_id and i.inventory = public.stock_inventory() and i.category = p_category and lower(trim(i.size)) = lower(v_size) and i.ca = v_ca and i."archivedOn" is null) then
    raise exception 'Já existe um item ativo nessa categoria, tamanho e CA.' using errcode = '23505';
  end if;

  update public.items set category = p_category, size = v_size, minimum = p_minimum, ca = v_ca where id = p_item_id;
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;
create or replace function public.create_stock_item_with_supplier(
  p_category text,
  p_size text,
  p_quantity integer,
  p_minimum integer,
  p_ca text,
  p_supplier_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_size text := coalesce(trim(p_size), '');
  v_ca text := coalesce(trim(p_ca), '');
begin
  if p_supplier_id is not null and not exists (select 1 from public.suppliers where id = p_supplier_id) then raise exception 'Fornecedor não encontrado.'; end if;
  perform public.validate_stock_category(p_category,v_size,v_ca);
  if not exists(select 1 from public.stock_categories where name=p_category and cardinality(sizes)>0) then v_size := ''; end if;
  if char_length(v_size) > 20 then raise exception 'Tamanho ou numeração inválida.' using errcode = '22023'; end if;
  if p_quantity is null or p_quantity < 0 or p_minimum is null or p_minimum < 0 then raise exception 'As quantidades devem ser inteiros iguais ou maiores que zero.' using errcode = '22023'; end if;
  if exists (select 1 from public.items i where i.inventory = public.stock_inventory() and i.category = p_category and lower(trim(i.size)) = lower(v_size) and i.ca = v_ca and i.supplier_id is not distinct from p_supplier_id and i."archivedOn" is null) then
    raise exception 'Já existe um item ativo nessa categoria, tamanho e CA.' using errcode = '23505';
  end if;

  insert into public.items (category, size, quantity, "initialQuantity", "startDate", minimum, ca, supplier_id)
  values (p_category, v_size, p_quantity, p_quantity, public.business_date(), p_minimum, v_ca, p_supplier_id);
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;
create or replace function public.update_stock_item_with_supplier(
  p_item_id uuid,
  p_category text,
  p_size text,
  p_minimum integer,
  p_ca text,
  p_supplier_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_size text := coalesce(trim(p_size), '');
  v_ca text := coalesce(trim(p_ca), '');
begin
  perform public.assert_stock_inventory_item(p_item_id);
  if p_supplier_id is not null and not exists (select 1 from public.suppliers where id = p_supplier_id) then raise exception 'Fornecedor não encontrado.'; end if;
  perform public.validate_stock_category(p_category,v_size,v_ca);
  if not exists(select 1 from public.stock_categories where name=p_category and cardinality(sizes)>0) then v_size := ''; end if;
  if char_length(v_size) > 20 or p_minimum is null or p_minimum < 0 then raise exception 'Tamanho ou estoque mínimo inválido.' using errcode = '22023'; end if;
  if not exists (select 1 from public.items i where i.id = p_item_id and i."archivedOn" is null) then raise exception 'Esse item não está mais ativo no estoque.' using errcode = 'P0002'; end if;
  if exists (select 1 from public.items i where i.id <> p_item_id and i.inventory = public.stock_inventory() and i.category = p_category and lower(trim(i.size)) = lower(v_size) and i.ca = v_ca and i.supplier_id is not distinct from p_supplier_id and i."archivedOn" is null) then
    raise exception 'Já existe um item ativo nessa categoria, tamanho e CA.' using errcode = '23505';
  end if;

  update public.items set category = p_category, size = v_size, minimum = p_minimum, ca = v_ca, supplier_id = p_supplier_id where id = p_item_id;
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;
create or replace function public.create_stock_item_with_document(
  p_request_id uuid,
  p_category text,
  p_size text,
  p_quantity integer,
  p_minimum integer,
  p_ca text,
  p_supplier_id uuid,
  p_object_path text default null,
  p_file_name text default null,
  p_mime_type text default null,
  p_file_size bigint default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_new_item_id uuid;
  v_existing record;
  v_size text := coalesce(trim(p_size), '');
  v_ca text := coalesce(trim(p_ca), '');
begin
  if exists(select 1 from public.purchase_receipts r join public.items i on i.id=r.item_id where r.id=p_request_id and i.inventory<>public.stock_inventory()) then raise exception 'Identificador já usado em outro estoque.' using errcode='22023'; end if;
  if p_request_id is null then raise exception 'Identificador do cadastro obrigatório.' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_request_id::text, 0));
  perform public.validate_stock_purchase_file(p_object_path, p_file_name, p_mime_type, p_file_size);
  if p_supplier_id is not null and not exists (select 1 from public.suppliers where id = p_supplier_id) then raise exception 'Fornecedor não encontrado.'; end if;
  perform public.validate_stock_category(p_category,v_size,v_ca);
  if not exists(select 1 from public.stock_categories where name=p_category and cardinality(sizes)>0) then v_size := ''; end if;
  if char_length(v_size) > 20 then raise exception 'Tamanho ou numeração inválida.' using errcode = '22023'; end if;
  if p_quantity is null or p_quantity < 0 or p_minimum is null or p_minimum < 0 then raise exception 'As quantidades devem ser inteiros iguais ou maiores que zero.' using errcode = '22023'; end if;
  select r.*, i.category as item_category, i.size as item_size, i.ca as item_ca, i."initialQuantity" as item_quantity, i.minimum as item_minimum, i.supplier_id as item_supplier
    into v_existing from public.purchase_receipts r left join public.items i on i.id = r.item_id where r.id = p_request_id;
  if found then
    if v_existing.item_category is not distinct from p_category and v_existing.item_size is not distinct from v_size
       and v_existing.item_ca is not distinct from v_ca and v_existing.item_quantity is not distinct from p_quantity
       and v_existing.item_minimum is not distinct from p_minimum and v_existing.item_supplier is not distinct from p_supplier_id
       and v_existing.object_path is not distinct from p_object_path and v_existing.file_name is not distinct from p_file_name
       and v_existing.mime_type is not distinct from p_mime_type and v_existing.file_size is not distinct from p_file_size then return public.stock_state(); end if;
    raise exception 'Este cadastro já foi registrado com outros dados. Consulte o estoque antes de iniciar um novo.' using errcode = '22023';
  end if;
  if exists (select 1 from public.items i where i.inventory = public.stock_inventory() and i.category = p_category and lower(trim(i.size)) = lower(v_size) and i.ca = v_ca and i.supplier_id is not distinct from p_supplier_id and i."archivedOn" is null) then
    raise exception 'Já existe um item ativo nessa categoria, tamanho e CA.' using errcode = '23505';
  end if;

  insert into public.items (category, size, quantity, "initialQuantity", "startDate", minimum, ca, supplier_id)
  values (p_category, v_size, p_quantity, p_quantity, public.business_date(), p_minimum, v_ca, p_supplier_id) returning id into v_new_item_id;
  insert into public.purchase_receipts (id, item_id, object_path, file_name, mime_type, file_size)
  values (p_request_id, v_new_item_id, p_object_path, p_file_name, p_mime_type, p_file_size);
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;
create or replace function public.create_stock_movement(
  p_item_id uuid,
  p_type text,
  p_quantity integer,
  p_date date,
  p_note text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_initial integer;
  v_start_date date;
  v_archived_on date;
  v_balance integer;
  v_check_date date;
begin
  perform public.assert_stock_inventory_item(p_item_id);
  if p_type is distinct from 'saida' then raise exception 'Este sistema permite registrar apenas saídas.' using errcode = '22023'; end if;
  if p_quantity is null or p_quantity < 1 then raise exception 'A quantidade deve ser maior que zero.' using errcode = '22023'; end if;
  if p_date is null or p_date > public.business_date() then raise exception 'A data da movimentação não pode ser futura.' using errcode = '22023'; end if;
  if char_length(coalesce(p_note, '')) > 120 then raise exception 'A observação deve ter no máximo 120 caracteres.' using errcode = '22023'; end if;

  select "initialQuantity", "startDate", "archivedOn"
    into v_initial, v_start_date, v_archived_on
    from public.items where id = p_item_id for update;
  if not found or v_archived_on is not null then raise exception 'Esse item não está mais ativo no estoque.' using errcode = 'P0002'; end if;
  if p_date < v_start_date then raise exception 'A data deve ser igual ou posterior ao cadastro do item.' using errcode = '22023'; end if;

  select v_initial + coalesce(sum(case when m.type = 'entrada' then m.quantity else -m.quantity end), 0)
    into v_balance from public.movements m where m."itemId" = p_item_id and m.date <= p_date;
  if p_type = 'saida' then v_balance := v_balance - p_quantity; else v_balance := v_balance + p_quantity; end if;
  if v_balance < 0 then raise exception 'Saldo insuficiente nessa data.' using errcode = '23514'; end if;

  insert into public.movements ("itemId", type, quantity, date, note)
  values (p_item_id, p_type, p_quantity, p_date, coalesce(trim(p_note), ''));

  for v_check_date in
    select distinct m.date from public.movements m where m."itemId" = p_item_id and m.date >= p_date order by m.date
  loop
    select v_initial + coalesce(sum(case when m.type = 'entrada' then m.quantity else -m.quantity end), 0)
      into v_balance from public.movements m where m."itemId" = p_item_id and m.date <= v_check_date;
    if v_balance < 0 then raise exception 'Essa movimentação deixaria o saldo negativo em %.', v_check_date using errcode = '23514'; end if;
  end loop;

  select v_initial + coalesce(sum(case when m.type = 'entrada' then m.quantity else -m.quantity end), 0)
    into v_balance from public.movements m where m."itemId" = p_item_id and m.date <= public.business_date();
  update public.items set quantity = v_balance where id = p_item_id;
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;
create or replace function public.replenish_stock_item(
  p_item_id uuid,
  p_quantity integer,
  p_date date,
  p_note text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_initial integer;
  v_start_date date;
  v_archived_on date;
  v_balance integer;
  v_check_date date;
begin
  perform public.assert_stock_inventory_item(p_item_id);
  if p_quantity is null or p_quantity < 1 then raise exception 'A quantidade deve ser maior que zero.' using errcode = '22023'; end if;
  if p_date is null or p_date > public.business_date() then raise exception 'A data da movimentação não pode ser futura.' using errcode = '22023'; end if;
  if char_length(coalesce(p_note, '')) > 120 then raise exception 'A observação deve ter no máximo 120 caracteres.' using errcode = '22023'; end if;

  select "initialQuantity", "startDate", "archivedOn"
    into v_initial, v_start_date, v_archived_on
    from public.items where id = p_item_id for update;
  if not found or v_archived_on is not null then raise exception 'Esse item não está mais ativo no estoque.' using errcode = 'P0002'; end if;
  if p_date < v_start_date then raise exception 'A data deve ser igual ou posterior ao cadastro do item.' using errcode = '22023'; end if;

  select v_initial + coalesce(sum(case when m.type = 'entrada' then m.quantity else -m.quantity end), 0)
    into v_balance from public.movements m where m."itemId" = p_item_id and m.date <= p_date;
  v_balance := v_balance + p_quantity;
  if v_balance < 0 then raise exception 'Saldo insuficiente nessa data.' using errcode = '23514'; end if;

  insert into public.movements ("itemId", type, quantity, date, note)
  values (p_item_id, 'entrada', p_quantity, p_date, coalesce(trim(p_note), ''));

  for v_check_date in
    select distinct m.date from public.movements m where m."itemId" = p_item_id and m.date >= p_date order by m.date
  loop
    select v_initial + coalesce(sum(case when m.type = 'entrada' then m.quantity else -m.quantity end), 0)
      into v_balance from public.movements m where m."itemId" = p_item_id and m.date <= v_check_date;
    if v_balance < 0 then raise exception 'Essa movimentação deixaria o saldo negativo em %.', v_check_date using errcode = '23514'; end if;
  end loop;

  select v_initial + coalesce(sum(case when m.type = 'entrada' then m.quantity else -m.quantity end), 0)
    into v_balance from public.movements m where m."itemId" = p_item_id and m.date <= public.business_date();
  update public.items set quantity = v_balance where id = p_item_id;
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;
create or replace function public.replenish_stock_item_with_document(
  p_request_id uuid,
  p_item_id uuid,
  p_quantity integer,
  p_date date,
  p_note text default '',
  p_object_path text default null,
  p_file_name text default null,
  p_mime_type text default null,
  p_file_size bigint default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_movement_id uuid;
  v_existing record;
  v_initial integer;
  v_start_date date;
  v_archived_on date;
  v_balance integer;
  v_check_date date;
begin
  perform public.assert_stock_inventory_item(p_item_id);
  if p_request_id is null then raise exception 'Identificador da reposição obrigatório.' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_request_id::text, 0));
  select r.*, m."itemId" as movement_item_id, m.quantity as movement_quantity, m.date as movement_date, m.note as movement_note
    into v_existing from public.purchase_receipts r join public.movements m on m.id = r.movement_id where r.id = p_request_id;
  if found then
    if v_existing.movement_item_id is not distinct from p_item_id and v_existing.movement_quantity is not distinct from p_quantity
       and v_existing.movement_date is not distinct from p_date and v_existing.movement_note is not distinct from coalesce(trim(p_note), '')
       and v_existing.object_path is not distinct from p_object_path and v_existing.file_name is not distinct from p_file_name
       and v_existing.mime_type is not distinct from p_mime_type and v_existing.file_size is not distinct from p_file_size then
      return public.stock_state();
    end if;
    raise exception 'Esta reposição já foi registrada com outros dados. Consulte o histórico antes de iniciar uma nova.' using errcode = '22023';
  end if;
  if p_object_path is null then
    if p_file_name is not null or p_mime_type is not null or p_file_size is not null then raise exception 'Dados do anexo incompletos.' using errcode = '22023'; end if;
  else
    if p_object_path !~ '^receipts/[0-9a-f-]{36}\.(pdf|jpg|jpeg|png|webp)$'
       or p_file_name is null or char_length(trim(p_file_name)) not between 1 and 200
       or p_mime_type is null or p_mime_type not in ('application/pdf','image/jpeg','image/png','image/webp')
       or p_file_size is null or p_file_size not between 1 and 10485760 then
      raise exception 'Escolha um PDF ou foto válida de até 10 MB.' using errcode = '22023';
    end if;
    if not exists (select 1 from storage.objects o where o.bucket_id = 'stock-purchase-documents' and o.name = p_object_path
                   and o.metadata->>'mimetype' = p_mime_type and (o.metadata->>'size')::bigint = p_file_size) then
      raise exception 'A nota fiscal ainda não foi enviada ou os dados do arquivo não conferem.' using errcode = '22023';
    end if;
  end if;
  if p_quantity is null or p_quantity < 1 then raise exception 'A quantidade deve ser maior que zero.' using errcode = '22023'; end if;
  if p_date is null or p_date > public.business_date() then raise exception 'A data da movimentação não pode ser futura.' using errcode = '22023'; end if;
  if char_length(coalesce(p_note, '')) > 120 then raise exception 'A observação deve ter no máximo 120 caracteres.' using errcode = '22023'; end if;

  select "initialQuantity", "startDate", "archivedOn"
    into v_initial, v_start_date, v_archived_on
    from public.items where id = p_item_id for update;
  if not found or v_archived_on is not null then raise exception 'Esse item não está mais ativo no estoque.' using errcode = 'P0002'; end if;
  if p_date < v_start_date then raise exception 'A data deve ser igual ou posterior ao cadastro do item.' using errcode = '22023'; end if;

  select v_initial + coalesce(sum(case when m.type = 'entrada' then m.quantity else -m.quantity end), 0)
    into v_balance from public.movements m where m."itemId" = p_item_id and m.date <= p_date;
  v_balance := v_balance + p_quantity;
  if v_balance < 0 then raise exception 'Saldo insuficiente nessa data.' using errcode = '23514'; end if;

  insert into public.movements ("itemId", type, quantity, date, note)
  values (p_item_id, 'entrada', p_quantity, p_date, coalesce(trim(p_note), '')) returning id into v_movement_id;

  insert into public.purchase_receipts (id, movement_id, object_path, file_name, mime_type, file_size)
  values (p_request_id, v_movement_id, p_object_path, p_file_name, p_mime_type, p_file_size);

  for v_check_date in
    select distinct m.date from public.movements m where m."itemId" = p_item_id and m.date >= p_date order by m.date
  loop
    select v_initial + coalesce(sum(case when m.type = 'entrada' then m.quantity else -m.quantity end), 0)
      into v_balance from public.movements m where m."itemId" = p_item_id and m.date <= v_check_date;
    if v_balance < 0 then raise exception 'Essa movimentação deixaria o saldo negativo em %.', v_check_date using errcode = '23514'; end if;
  end loop;

  select v_initial + coalesce(sum(case when m.type = 'entrada' then m.quantity else -m.quantity end), 0)
    into v_balance from public.movements m where m."itemId" = p_item_id and m.date <= public.business_date();
  update public.items set quantity = v_balance where id = p_item_id;
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;
create or replace function public.archive_stock_item(p_item_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quantity integer;
begin
  perform public.assert_stock_inventory_item(p_item_id);
  select quantity into v_quantity from public.items where id = p_item_id and "archivedOn" is null for update;
  if not found then raise exception 'Esse item não está mais ativo no estoque.' using errcode = 'P0002'; end if;
  if v_quantity <> 0 then raise exception 'Só é possível arquivar um item sem saldo.' using errcode = '23514'; end if;

  update public.items set "archivedOn" = public.business_date() where id = p_item_id;
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;
create or replace function public.delete_stock_item(p_item_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.assert_stock_inventory_item(p_item_id);
  perform 1 from public.items where id = p_item_id and "archivedOn" is null for update;
  if not found then raise exception 'Esse item não está mais ativo no estoque.' using errcode = 'P0002'; end if;

  delete from public.movements where "itemId" = p_item_id;
  delete from public.items where id = p_item_id;
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;
create or replace function public.attach_stock_purchase_document(
  p_request_id uuid, p_target_type text, p_target_id uuid,
  p_object_path text, p_file_name text, p_mime_type text, p_file_size bigint
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_existing public.purchase_receipts%rowtype;
begin
  if p_target_type='initial' then perform public.assert_stock_inventory_item(p_target_id);
  elsif p_target_type='movement' then
   if not exists(select 1 from public.movements m join public.items i on i.id=m."itemId" where m.id=p_target_id and i.inventory=public.stock_inventory()) then raise exception 'Recebimento não encontrado neste estoque.' using errcode='P0002'; end if;
  end if;
  if p_request_id is null or p_target_id is null or p_target_type is null or p_target_type not in ('initial','movement') then raise exception 'Recebimento inválido.' using errcode = '22023'; end if;
  if p_object_path is null then raise exception 'Selecione a nota fiscal.' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_target_type || ':' || p_target_id::text, 1));
  if p_target_type = 'initial' then
    perform 1 from public.items where id = p_target_id for update;
    if not found then raise exception 'Item não encontrado.' using errcode = 'P0002'; end if;
    select * into v_existing from public.purchase_receipts where item_id = p_target_id for update;
  else
    perform 1 from public.movements where id = p_target_id and type = 'entrada' for update;
    if not found then raise exception 'Só é possível anexar uma nota a um recebimento de estoque.' using errcode = 'P0002'; end if;
    select * into v_existing from public.purchase_receipts where movement_id = p_target_id for update;
  end if;
  if v_existing.object_path is not null then
    if v_existing.object_path = p_object_path and v_existing.file_name = p_file_name and v_existing.mime_type = p_mime_type and v_existing.file_size = p_file_size then return public.stock_state(); end if;
    raise exception 'Este recebimento já possui uma nota fiscal. Abra a nota existente pelo histórico.' using errcode = '23505';
  end if;
  perform public.validate_stock_purchase_file(p_object_path, p_file_name, p_mime_type, p_file_size);
  if v_existing.id is not null then
    update public.purchase_receipts set object_path = p_object_path, file_name = p_file_name, mime_type = p_mime_type, file_size = p_file_size where id = v_existing.id;
  else
    insert into public.purchase_receipts (id, movement_id, item_id, object_path, file_name, mime_type, file_size)
    values (p_request_id, case when p_target_type = 'movement' then p_target_id end, case when p_target_type = 'initial' then p_target_id end, p_object_path, p_file_name, p_mime_type, p_file_size);
  end if;
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;
create or replace function public.stock_inventory_rpc(p_inventory text,p_function text,p_args jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_previous text:=current_setting('grupo_real.inventory',true); v_result jsonb;
begin
 if p_inventory is null or p_inventory not in ('real','dexco') or jsonb_typeof(p_args) is distinct from 'object' then raise exception 'Estoque ou argumentos inválidos.' using errcode='22023'; end if;
 perform set_config('grupo_real.inventory',p_inventory,true);
 case p_function
 when 'stock_state' then v_result:=public.stock_state();
 when 'create_stock_item_with_document' then v_result:=public.create_stock_item_with_document((p_args->>'p_request_id')::uuid,(p_args->>'p_category')::text,(p_args->>'p_size')::text,(p_args->>'p_quantity')::integer,(p_args->>'p_minimum')::integer,(p_args->>'p_ca')::text,(p_args->>'p_supplier_id')::uuid,(p_args->>'p_object_path')::text,(p_args->>'p_file_name')::text,(p_args->>'p_mime_type')::text,(p_args->>'p_file_size')::bigint);
 when 'update_stock_item_with_supplier' then v_result:=public.update_stock_item_with_supplier((p_args->>'p_item_id')::uuid,(p_args->>'p_category')::text,(p_args->>'p_size')::text,(p_args->>'p_minimum')::integer,(p_args->>'p_ca')::text,(p_args->>'p_supplier_id')::uuid);
 when 'archive_stock_item' then v_result:=public.archive_stock_item((p_args->>'p_item_id')::uuid);
 when 'delete_stock_item' then v_result:=public.delete_stock_item((p_args->>'p_item_id')::uuid);
 when 'create_stock_movement' then v_result:=public.create_stock_movement((p_args->>'p_item_id')::uuid,(p_args->>'p_type')::text,(p_args->>'p_quantity')::integer,(p_args->>'p_date')::date,(p_args->>'p_note')::text);
 when 'replenish_stock_item_with_document' then v_result:=public.replenish_stock_item_with_document((p_args->>'p_request_id')::uuid,(p_args->>'p_item_id')::uuid,(p_args->>'p_quantity')::integer,(p_args->>'p_date')::date,(p_args->>'p_note')::text,(p_args->>'p_object_path')::text,(p_args->>'p_file_name')::text,(p_args->>'p_mime_type')::text,(p_args->>'p_file_size')::bigint);
 when 'attach_stock_purchase_document' then v_result:=public.attach_stock_purchase_document((p_args->>'p_request_id')::uuid,(p_args->>'p_target_type')::text,(p_args->>'p_target_id')::uuid,(p_args->>'p_object_path')::text,(p_args->>'p_file_name')::text,(p_args->>'p_mime_type')::text,(p_args->>'p_file_size')::bigint);
 when 'create_stock_category' then v_result:=public.create_stock_category((p_args->>'p_name')::text,array(select jsonb_array_elements_text(coalesce(p_args->'p_sizes','[]'::jsonb))),(p_args->>'p_requires_ca')::boolean);
 when 'create_stock_supplier' then v_result:=public.create_stock_supplier((p_args->>'p_name')::text,(p_args->>'p_address')::text,(p_args->>'p_contact_name')::text,(p_args->>'p_contact')::text);
 when 'update_stock_supplier' then v_result:=public.update_stock_supplier((p_args->>'p_id')::uuid,(p_args->>'p_name')::text,(p_args->>'p_address')::text,(p_args->>'p_contact_name')::text,(p_args->>'p_contact')::text);
 when 'delete_stock_supplier' then v_result:=public.delete_stock_supplier((p_args->>'p_id')::uuid);
 else raise exception 'Operação não permitida neste estoque.' using errcode='22023';
 end case;
 perform set_config('grupo_real.inventory',coalesce(v_previous,''),true);
 return v_result;
end; $$;
revoke all on function public.stock_inventory_rpc(text,text,jsonb) from public;
grant execute on function public.stock_inventory_rpc(text,text,jsonb) to anon,authenticated;
update public.stock_meta set revision=revision+1 where singleton;
notify pgrst,'reload schema';
commit;

-- Dexco simplificado: preserva os saldos e o histórico; bloqueia novas saídas somente da Dexco.
-- Execute após supabase-dexco-migration.sql. Pode ser reexecutado.
begin;
create or replace function public.create_stock_movement(
  p_item_id uuid,
  p_type text,
  p_quantity integer,
  p_date date,
  p_note text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_initial integer;
  v_start_date date;
  v_archived_on date;
  v_balance integer;
  v_check_date date;
begin
  if public.stock_inventory()='dexco' then raise exception 'O estoque Dexco permite apenas adicionar itens e consultar o saldo.' using errcode='22023'; end if;
  perform public.assert_stock_inventory_item(p_item_id);
  if p_type is distinct from 'saida' then raise exception 'Este sistema permite registrar apenas saídas.' using errcode = '22023'; end if;
  if p_quantity is null or p_quantity < 1 then raise exception 'A quantidade deve ser maior que zero.' using errcode = '22023'; end if;
  if p_date is null or p_date > public.business_date() then raise exception 'A data da movimentação não pode ser futura.' using errcode = '22023'; end if;
  if char_length(coalesce(p_note, '')) > 120 then raise exception 'A observação deve ter no máximo 120 caracteres.' using errcode = '22023'; end if;

  select "initialQuantity", "startDate", "archivedOn"
    into v_initial, v_start_date, v_archived_on
    from public.items where id = p_item_id for update;
  if not found or v_archived_on is not null then raise exception 'Esse item não está mais ativo no estoque.' using errcode = 'P0002'; end if;
  if p_date < v_start_date then raise exception 'A data deve ser igual ou posterior ao cadastro do item.' using errcode = '22023'; end if;

  select v_initial + coalesce(sum(case when m.type = 'entrada' then m.quantity else -m.quantity end), 0)
    into v_balance from public.movements m where m."itemId" = p_item_id and m.date <= p_date;
  if p_type = 'saida' then v_balance := v_balance - p_quantity; else v_balance := v_balance + p_quantity; end if;
  if v_balance < 0 then raise exception 'Saldo insuficiente nessa data.' using errcode = '23514'; end if;

  insert into public.movements ("itemId", type, quantity, date, note)
  values (p_item_id, p_type, p_quantity, p_date, coalesce(trim(p_note), ''));

  for v_check_date in
    select distinct m.date from public.movements m where m."itemId" = p_item_id and m.date >= p_date order by m.date
  loop
    select v_initial + coalesce(sum(case when m.type = 'entrada' then m.quantity else -m.quantity end), 0)
      into v_balance from public.movements m where m."itemId" = p_item_id and m.date <= v_check_date;
    if v_balance < 0 then raise exception 'Essa movimentação deixaria o saldo negativo em %.', v_check_date using errcode = '23514'; end if;
  end loop;

  select v_initial + coalesce(sum(case when m.type = 'entrada' then m.quantity else -m.quantity end), 0)
    into v_balance from public.movements m where m."itemId" = p_item_id and m.date <= public.business_date();
  update public.items set quantity = v_balance where id = p_item_id;
  update public.stock_meta set revision = revision + 1 where singleton;
  return public.stock_state();
end;
$$;
update public.stock_meta set revision=revision+1 where singleton;
notify pgrst,'reload schema';
commit;
