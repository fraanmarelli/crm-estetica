-- =====================================================================
-- 1. Tratamientos de una sede: treatments.branch_id (null = de la marca, para toda la red). Los crea y edita
--    el franquiciado si la marca le dio el permiso «catalog» (branches.franchisee_can); la marca, siempre.
--    Cada sede ve los de la red y los suyos, nunca los de otra sede.
-- 2. Precio sugerido: treatments.default_price (el de la marca, o el del tratamiento propio de la sede) y
--    branch_treatment_prices (el que la sede pone a un tratamiento de la marca). Se propone al cargar el turno;
--    el precio de cada ítem sigue siendo editable (promos, descuentos).
-- 3. Historial de costos de insumos (solo la marca): cada cambio del costo de la marca o de una sede.
-- 4. Córdoba: «Verificar transferencias de Mercado Pago» apagado por ahora.
-- =====================================================================

alter table public.branches drop constraint if exists branches_franchisee_can_check;
alter table public.branches add constraint branches_franchisee_can_check
  check (franchisee_can <@ array['supply_costs', 'catalog']::text[]);

-- La usan las políticas de abajo (que corren como el usuario): no revela nada más que el permiso
grant execute on function public.branch_allows(uuid, text) to authenticated;

-- ---------------------------------------------------------------------
-- 1. Tratamientos de una sede
-- ---------------------------------------------------------------------
alter table public.treatments add column if not exists branch_id uuid;
alter table public.treatments drop constraint if exists treatments_branch_fk;
alter table public.treatments
  add constraint treatments_branch_fk
  foreign key (branch_id, organization_id) references public.branches(id, organization_id) on delete cascade;
create index if not exists treatments_branch_idx on public.treatments (branch_id) where branch_id is not null;

drop policy if exists treatments_select on public.treatments;
drop policy if exists treatments_write on public.treatments;
create policy treatments_select on public.treatments for select to authenticated
  using (
    public.is_org_member(organization_id)
    and (branch_id is null or public.has_network_access(organization_id) or public.can_access_branch(branch_id))
  );
create policy treatments_write on public.treatments for all to authenticated
  using (
    public.has_network_access(organization_id)
    or (branch_id is not null and public.is_branch_admin(branch_id) and public.branch_allows(branch_id, 'catalog'))
  )
  with check (
    public.has_network_access(organization_id)
    or (branch_id is not null and public.is_branch_admin(branch_id) and public.branch_allows(branch_id, 'catalog'))
  );

-- ---------------------------------------------------------------------
-- 2. Precio sugerido de la sede para un tratamiento de la marca
-- ---------------------------------------------------------------------
create table public.branch_treatment_prices (
  organization_id uuid not null references public.organizations(id) on delete cascade,
  branch_id uuid not null,
  treatment_id uuid not null references public.treatments(id) on delete cascade,
  price numeric(12,2) not null check (price >= 0),
  updated_by uuid default auth.uid(),
  updated_at timestamptz not null default now(),
  primary key (branch_id, treatment_id),
  foreign key (branch_id, organization_id) references public.branches(id, organization_id) on delete cascade
);
alter table public.branch_treatment_prices enable row level security;
-- El precio de venta no es secreto: recepción lo necesita para cargar el turno
create policy branch_treatment_prices_select on public.branch_treatment_prices
  for select to authenticated using (public.can_access_branch(branch_id));
create policy branch_treatment_prices_write on public.branch_treatment_prices
  for all to authenticated
  using (public.is_branch_admin(branch_id)
         and (public.has_network_access(organization_id) or public.branch_allows(branch_id, 'catalog')))
  with check (public.is_branch_admin(branch_id)
              and (public.has_network_access(organization_id) or public.branch_allows(branch_id, 'catalog')));
grant select, insert, update, delete on public.branch_treatment_prices to authenticated;

-- ---------------------------------------------------------------------
-- 3. Historial de costos de insumos (solo la marca lo ve; lo escriben los triggers)
-- ---------------------------------------------------------------------
create table public.supply_cost_history (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  supply_id uuid not null,
  branch_id uuid,                       -- null = costo de la marca; si no, el de esa sede
  unit_cost numeric(12,2),              -- null = se borró (la sede vuelve a usar el de la marca)
  previous_cost numeric(12,2),
  changed_by uuid default auth.uid(),
  changed_at timestamptz not null default now(),
  foreign key (supply_id, organization_id) references public.supplies(id, organization_id) on delete cascade,
  foreign key (branch_id, organization_id) references public.branches(id, organization_id) on delete cascade
);
create index supply_cost_history_supply_idx on public.supply_cost_history (supply_id, changed_at desc);
alter table public.supply_cost_history enable row level security;
create policy supply_cost_history_select on public.supply_cost_history
  for select to authenticated using (public.has_network_access(organization_id));
revoke all on public.supply_cost_history from anon, authenticated;
grant select on public.supply_cost_history to authenticated;

create or replace function public.log_supply_cost()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    if new.unit_cost is not null then
      insert into supply_cost_history (organization_id, supply_id, branch_id, unit_cost, previous_cost)
      values (new.organization_id, new.id, null, new.unit_cost, null);
    end if;
  elsif new.unit_cost is distinct from old.unit_cost then
    insert into supply_cost_history (organization_id, supply_id, branch_id, unit_cost, previous_cost)
    values (new.organization_id, new.id, null, new.unit_cost, old.unit_cost);
  end if;
  return null;
end $$;
revoke execute on function public.log_supply_cost() from public, anon, authenticated;
drop trigger if exists supplies_cost_history on public.supplies;
create trigger supplies_cost_history after insert or update of unit_cost on public.supplies
  for each row execute function public.log_supply_cost();

create or replace function public.log_branch_supply_cost()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'DELETE' then
    insert into supply_cost_history (organization_id, supply_id, branch_id, unit_cost, previous_cost)
    values (old.organization_id, old.supply_id, old.branch_id, null, old.unit_cost);
    return null;
  end if;
  if tg_op = 'INSERT' or new.unit_cost is distinct from old.unit_cost then
    insert into supply_cost_history (organization_id, supply_id, branch_id, unit_cost, previous_cost)
    values (new.organization_id, new.supply_id, new.branch_id, new.unit_cost,
            case when tg_op = 'UPDATE' then old.unit_cost end);
  end if;
  return null;
end $$;
revoke execute on function public.log_branch_supply_cost() from public, anon, authenticated;
drop trigger if exists branch_supply_costs_history on public.branch_supply_costs;
create trigger branch_supply_costs_history after insert or update or delete on public.branch_supply_costs
  for each row execute function public.log_branch_supply_cost();

-- Punto de partida: los costos que ya estaban cargados
insert into supply_cost_history (organization_id, supply_id, branch_id, unit_cost, previous_cost, changed_by, changed_at)
select s.organization_id, s.id, null, s.unit_cost, null, s.updated_by, s.updated_at
  from supplies s where s.unit_cost is not null;
insert into supply_cost_history (organization_id, supply_id, branch_id, unit_cost, previous_cost, changed_by, changed_at)
select c.organization_id, c.supply_id, c.branch_id, c.unit_cost, null, c.updated_by, c.updated_at
  from branch_supply_costs c;

-- ---------------------------------------------------------------------
-- 4. Córdoba: sin verificación de Mercado Pago por ahora (y sin chequeos esperando)
-- ---------------------------------------------------------------------
update public.branches
   set disabled_features = array(select distinct unnest(disabled_features || array['mp']))
 where name = 'Córdoba';
delete from public.transfer_checks
 where status = 'pending' and branch_id in (select id from public.branches where name = 'Córdoba');
-- y su franquiciado crea tratamientos y pone precios
update public.branches
   set franchisee_can = array(select distinct unnest(franchisee_can || array['catalog']))
 where name = 'Córdoba';
