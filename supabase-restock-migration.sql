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
