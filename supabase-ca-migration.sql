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
    execute 'create unique index active_category_size_unique_idx on public.items (category, (lower(trim(size))), ca, (coalesce(supplier_id, ''00000000-0000-0000-0000-000000000000''::uuid))) where "archivedOn" is null';
  else
    create unique index active_category_size_unique_idx on public.items (category, (lower(trim(size))), ca) where "archivedOn" is null;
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
