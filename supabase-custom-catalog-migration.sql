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
