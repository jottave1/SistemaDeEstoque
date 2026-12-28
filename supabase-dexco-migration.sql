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
