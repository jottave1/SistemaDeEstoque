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
create unique index active_category_size_unique_idx on public.items (category, (lower(trim(size))), ca, (coalesce(supplier_id, '00000000-0000-0000-0000-000000000000'::uuid))) where "archivedOn" is null;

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
