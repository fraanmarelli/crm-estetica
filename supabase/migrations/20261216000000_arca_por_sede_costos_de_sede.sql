-- =====================================================================
-- 1. Factura electrónica (ARCA) como función que la marca prende o apaga por sede («arca»).
-- 2. Permisos del franquiciado que la marca da por sede (branches.franchisee_can):
--    · supply_costs: carga el costo de los insumos de SU sede (no toca el de la marca ni el de otras sedes).
-- Los costos de la sede viven en branch_supply_costs; el costo de cada turno nuevo usa el de la sede y, si no
-- cargó uno, el de la marca. Lo ya atendido no cambia (el costo queda congelado en appointment_items.cost).
-- =====================================================================

alter table public.branches drop constraint if exists branches_disabled_features_check;
alter table public.branches add constraint branches_disabled_features_check
  check (disabled_features <@ array['ads', 'mp', 'promos', 'integrations', 'arca']::text[]);

alter table public.branches add column if not exists franchisee_can text[] not null default '{}';
alter table public.branches drop constraint if exists branches_franchisee_can_check;
alter table public.branches add constraint branches_franchisee_can_check
  check (franchisee_can <@ array['supply_costs']::text[]);

-- ¿El franquiciado de esa sede tiene ese permiso? (la marca siempre puede)
create or replace function public.branch_allows(p_branch uuid, p_key text)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select p_key = any (b.franchisee_can) from branches b where b.id = p_branch), false)
$$;

create table public.branch_supply_costs (
  organization_id uuid not null references public.organizations(id) on delete cascade,
  branch_id uuid not null,
  supply_id uuid not null,
  unit_cost numeric(12,2) not null check (unit_cost >= 0),
  updated_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  primary key (branch_id, supply_id),
  foreign key (branch_id, organization_id) references public.branches(id, organization_id) on delete cascade,
  foreign key (supply_id, organization_id) references public.supplies(id, organization_id) on delete cascade
);
alter table public.branch_supply_costs enable row level security;
-- El costo no se lee directo (igual que supplies.unit_cost): se lee con branch_supply_list()
create policy branch_supply_costs_select on public.branch_supply_costs
  for select to authenticated using (public.is_branch_admin(branch_id));
revoke all on public.branch_supply_costs from anon, authenticated;

-- Insumos con el costo de la marca y el de la sede (marca y franquiciado de esa sede)
create or replace function public.branch_supply_list(p_branch uuid)
returns table (id uuid, name text, unit text, network_cost numeric, branch_cost numeric, unit_cost numeric, is_active boolean)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_branch_admin(p_branch) then
    raise exception 'Sin acceso a los costos';
  end if;
  return query
    select s.id, s.name, s.unit, s.unit_cost, bc.unit_cost, coalesce(bc.unit_cost, s.unit_cost), s.is_active
      from supplies s
      join branches b on b.id = p_branch and b.organization_id = s.organization_id
      left join branch_supply_costs bc on bc.branch_id = p_branch and bc.supply_id = s.id
     order by s.is_active desc, s.name;
end $$;
revoke execute on function public.branch_supply_list(uuid) from public, anon;
grant execute on function public.branch_supply_list(uuid) to authenticated;

-- Guardar los costos de la sede. p_costs: [{ supply_id, cost }]; cost vacío/null = usar el de la marca.
create or replace function public.save_branch_supply_costs(p_branch uuid, p_costs jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_org uuid;
  c jsonb;
  v_cost numeric;
begin
  select organization_id into v_org from branches where id = p_branch;
  if not public.is_branch_admin(p_branch)
     or not (public.has_network_access(v_org) or public.branch_allows(p_branch, 'supply_costs')) then
    raise exception 'La marca no habilitó que esta sede cargue sus costos';
  end if;
  for c in select * from jsonb_array_elements(coalesce(p_costs, '[]'::jsonb)) loop
    v_cost := nullif(c ->> 'cost', '')::numeric;
    if v_cost is not null and v_cost < 0 then
      raise exception 'El costo no puede ser negativo';
    end if;
    if v_cost is null then
      delete from branch_supply_costs where branch_id = p_branch and supply_id = (c ->> 'supply_id')::uuid;
    else
      insert into branch_supply_costs (organization_id, branch_id, supply_id, unit_cost)
      values (v_org, p_branch, (c ->> 'supply_id')::uuid, round(v_cost, 2))
      on conflict (branch_id, supply_id)
      do update set unit_cost = excluded.unit_cost, updated_at = now(), updated_by = auth.uid();
    end if;
  end loop;
end $$;
revoke execute on function public.save_branch_supply_costs(uuid, jsonb) from public, anon;
grant execute on function public.save_branch_supply_costs(uuid, jsonb) to authenticated;

-- Costo de cada ítem: el de la sede del turno si lo cargó, si no el de la marca
create or replace function public.fill_item_cost()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_unit_cost numeric;
begin
  if current_setting('crm.import_cost', true) = 'on' then
    return new;
  end if;
  -- Al editar sin cambiar tratamiento ni cantidad, se mantiene el costo original
  if tg_op = 'UPDATE'
     and new.treatment_id is not distinct from old.treatment_id
     and new.quantity is not distinct from old.quantity then
    new.cost := old.cost;
    return new;
  end if;

  select coalesce(bc.unit_cost, s.unit_cost)
    into v_unit_cost
    from treatments t
    join supplies s on s.id = t.supply_id
    left join appointments a on a.id = new.appointment_id
    left join branch_supply_costs bc on bc.branch_id = a.branch_id and bc.supply_id = s.id
   where t.id = new.treatment_id;

  -- El costo lo calcula el sistema, nunca el usuario
  new.cost := case
    when v_unit_cost is null then null
    else round(v_unit_cost * coalesce(nullif(new.quantity, 0), 1), 2)
  end;
  return new;
end $$;
revoke execute on function public.branch_allows(uuid, text) from public, anon, authenticated;
