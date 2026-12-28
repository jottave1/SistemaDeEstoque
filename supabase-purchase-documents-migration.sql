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
  select r.*, m."itemId" as item_id, m.quantity as movement_quantity, m.date as movement_date, m.note as movement_note
    into v_existing from public.purchase_receipts r join public.movements m on m.id = r.movement_id where r.id = p_request_id;
  if found then
    if v_existing.item_id is not distinct from p_item_id and v_existing.movement_quantity is not distinct from p_quantity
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
