-- Grupo Real: permite remover um item e suas movimentacoes em uma unica operacao.
-- Execute no SQL Editor do mesmo projeto Supabase antes de usar o novo aplicativo.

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

revoke all on function public.delete_stock_item(uuid) from public, anon;
grant usage on schema public to anon, authenticated;
grant execute on function public.delete_stock_item(uuid) to anon, authenticated;

notify pgrst, 'reload schema';
