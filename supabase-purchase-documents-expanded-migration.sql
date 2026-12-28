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
