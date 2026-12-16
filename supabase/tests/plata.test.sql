-- =====================================================================
-- Pruebas de la plata: cobros (pesos, dólares, seña), insumos, comisión, neto, monotributo,
-- millas y quién ve qué. Cada caso guarda el turno como la app (primero «agendado», después
-- ítems y cobros, al final «atendido»). Corre con: bash supabase/tests/run.sh
-- =====================================================================
\set ON_ERROR_STOP on
\pset format unaligned
\pset tuples_only on
\set QUIET on
begin;

-- Compara con el tipo del dato (830000.00 = 830000) y guarda el texto para mostrarlo si falla
create temp table _r (n serial, label text, ok boolean, got text, expected text);
create function pg_temp.check(p_label text, p_got anyelement, p_expected anyelement) returns void
language sql as $$
  insert into _r (label, ok, got, expected)
  values (p_label, p_got is not distinct from p_expected, p_got::text, p_expected::text)
$$;
\o /dev/null
-- Actuar como un usuario (los permisos y los avisos dependen de quién es)
create function pg_temp.as_user(p_user uuid, p_email text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated', 'email', p_email)::text, true),
         set_config('request.jwt.claim.sub', p_user::text, true);
$$;

-- ---------------------------------------------------------------------
-- Datos: una red, una sucursal y su equipo
-- ---------------------------------------------------------------------
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-00000000aa01', 'marca@prueba.test'),
  ('00000000-0000-0000-0000-00000000aa02', 'franquiciado@prueba.test'),
  ('00000000-0000-0000-0000-00000000aa03', 'recepcion@prueba.test'),
  ('00000000-0000-0000-0000-00000000aa04', 'doctora@prueba.test');
insert into organizations (id, name, slug, loyalty_points_per_1000)
  values ('00000000-0000-0000-0000-0000000000a1', 'Red Prueba', 'red-prueba', 10);
insert into branches (id, organization_id, name)
  values ('00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000a1', 'Centro');
insert into memberships (user_id, organization_id, branch_id, role) values
  ('00000000-0000-0000-0000-00000000aa01', '00000000-0000-0000-0000-0000000000a1', null, 'network_owner'),
  ('00000000-0000-0000-0000-00000000aa02', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', 'branch_admin'),
  ('00000000-0000-0000-0000-00000000aa03', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', 'reception'),
  ('00000000-0000-0000-0000-00000000aa04', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', 'professional');
insert into professionals (id, organization_id, branch_id, user_id, full_name, commission_pct) values
  ('00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1',
   '00000000-0000-0000-0000-00000000aa04', 'Dra. Prueba', 30);
-- Insumos: jeringa de ácido a $50.000, toxina a $2.000 la unidad; la limpieza no usa insumo
insert into supplies (id, organization_id, name, unit, unit_cost) values
  ('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-0000000000a1', 'Jeringa AH', 'jeringa', 50000),
  ('00000000-0000-0000-0000-0000000000c2', '00000000-0000-0000-0000-0000000000a1', 'Toxina', 'unidad', 2000);
insert into treatments (id, organization_id, name, supply_id) values
  ('00000000-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000000a1', 'Ácido hialurónico', '00000000-0000-0000-0000-0000000000c1'),
  ('00000000-0000-0000-0000-0000000000e2', '00000000-0000-0000-0000-0000000000a1', 'Botox', '00000000-0000-0000-0000-0000000000c2'),
  ('00000000-0000-0000-0000-0000000000e3', '00000000-0000-0000-0000-0000000000a1', 'Limpieza', null);
insert into patients (id, organization_id, home_branch_id, first_name, last_name) values
  ('00000000-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', 'Ana', 'Prueba');

-- Cuentas de cobro: las genéricas que crea la sucursal nueva; «Mercado Pago» es de una titular con tope
insert into account_holders (id, organization_id, branch_id, name, annual_limit, alert_pct) values
  ('00000000-0000-0000-0000-0000000000a9', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1',
   'Titular MP', 1000000, 80)
  on conflict do nothing;
select pg_temp.check('la sucursal nueva arranca con sus cuentas de cobro',
  (select count(*) from payment_accounts where branch_id = '00000000-0000-0000-0000-0000000000b1')::int, 6);
update payment_accounts set holder_id = '00000000-0000-0000-0000-0000000000a9'
 where branch_id = '00000000-0000-0000-0000-0000000000b1' and name = 'Mercado Pago';
select id as efectivo from payment_accounts where branch_id = '00000000-0000-0000-0000-0000000000b1' and name = 'Efectivo' \gset
select id as mp from payment_accounts where branch_id = '00000000-0000-0000-0000-0000000000b1' and name = 'Mercado Pago' \gset
select id as usd from payment_accounts where branch_id = '00000000-0000-0000-0000-0000000000b1' and name = 'Dólares' \gset

-- Lo carga la marca (no genera avisos de cambios)
select pg_temp.as_user('00000000-0000-0000-0000-00000000aa01', 'marca@prueba.test');

-- ---------------------------------------------------------------------
-- 1. Turno en pesos con dos tratamientos y dos formas de pago
-- ---------------------------------------------------------------------
insert into appointments (id, organization_id, branch_id, patient_id, professional_id, scheduled_at) values
  ('00000000-0000-0000-0000-000000000101', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1',
   '00000000-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-0000000000d1', '2026-10-10 15:00-03');
insert into appointment_items (appointment_id, treatment_id, quantity, price) values
  ('00000000-0000-0000-0000-000000000101', '00000000-0000-0000-0000-0000000000e1', 1, 150000),
  ('00000000-0000-0000-0000-000000000101', '00000000-0000-0000-0000-0000000000e2', 20, 100000),
  ('00000000-0000-0000-0000-000000000101', '00000000-0000-0000-0000-0000000000e3', null, 0);
insert into appointment_payments (organization_id, branch_id, appointment_id, account_id, amount) values
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-000000000101', :'efectivo', 50000),
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-000000000101', :'mp', 200000);
select pg_temp.check('agendado: todavía no tiene comisión',
  (select commission from appointments where id = '00000000-0000-0000-0000-000000000101'), null::numeric);
update appointments set status = 'completed' where id = '00000000-0000-0000-0000-000000000101';

select pg_temp.check('1. cobrado = suma de las partes', (select amount_paid from appointments where id = '00000000-0000-0000-0000-000000000101'), 250000::numeric);
select pg_temp.check('1. sin dólares', (select amount_usd from appointments where id = '00000000-0000-0000-0000-000000000101'), null::numeric);
select pg_temp.check('1. forma de pago en el orden de las cuentas',
  (select payment_method from appointments where id = '00000000-0000-0000-0000-000000000101'), 'Efectivo + Mercado Pago');
select pg_temp.check('1. insumo del ácido = 1 jeringa × $50.000',
  (select cost from appointment_items where appointment_id = '00000000-0000-0000-0000-000000000101' and treatment_id = '00000000-0000-0000-0000-0000000000e1'), 50000::numeric);
select pg_temp.check('1. insumo del botox = 20 unidades × $2.000',
  (select cost from appointment_items where appointment_id = '00000000-0000-0000-0000-000000000101' and treatment_id = '00000000-0000-0000-0000-0000000000e2'), 40000::numeric);
select pg_temp.check('1. tratamiento sin insumo: costo vacío (no cero)',
  (select cost from appointment_items where appointment_id = '00000000-0000-0000-0000-000000000101' and treatment_id = '00000000-0000-0000-0000-0000000000e3'), null::numeric);
select pg_temp.check('1. comisión 30% de lo cobrado', (select commission from appointments where id = '00000000-0000-0000-0000-000000000101'), 75000::numeric);
select pg_temp.check('1. millas: 10 por cada $1.000',
  (select sum(points) from loyalty_transactions where appointment_id = '00000000-0000-0000-0000-000000000101')::int, 2500);

-- El insumo queda congelado: si la marca cambia el costo, los turnos ya cargados no cambian
update supplies set unit_cost = 99999 where id = '00000000-0000-0000-0000-0000000000c1';
update appointment_items set price = 160000
 where appointment_id = '00000000-0000-0000-0000-000000000101' and treatment_id = '00000000-0000-0000-0000-0000000000e1';
select pg_temp.check('1. costo congelado aunque cambie el precio de venta',
  (select cost from appointment_items where appointment_id = '00000000-0000-0000-0000-000000000101' and treatment_id = '00000000-0000-0000-0000-0000000000e1'), 50000::numeric);
update supplies set unit_cost = 50000 where id = '00000000-0000-0000-0000-0000000000c1';

-- Cobro corregido después de atender: se recalculan total y comisión
update appointment_payments set amount = 60000
 where appointment_id = '00000000-0000-0000-0000-000000000101' and account_id = :'efectivo';
select pg_temp.check('1. cobro corregido: nuevo total', (select amount_paid from appointments where id = '00000000-0000-0000-0000-000000000101'), 260000::numeric);
select pg_temp.check('1. cobro corregido: nueva comisión', (select commission from appointments where id = '00000000-0000-0000-0000-000000000101'), 78000::numeric);
select pg_temp.check('1. la marca corrige sin generar aviso de cambios',
  (select count(*) from change_alerts where appointment_id = '00000000-0000-0000-0000-000000000101')::int, 0);

-- ---------------------------------------------------------------------
-- 2. Seña al agendar + resto en pesos y dólares (con y sin cotización)
-- ---------------------------------------------------------------------
insert into appointments (id, organization_id, branch_id, patient_id, professional_id, scheduled_at) values
  ('00000000-0000-0000-0000-000000000102', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1',
   '00000000-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-0000000000d1', '2026-10-20 11:00-03');
insert into appointment_payments (organization_id, branch_id, appointment_id, account_id, amount, is_deposit) values
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-000000000102', :'mp', 30000, true);
select pg_temp.check('2. con la seña cargada, cobrado = seña', (select amount_paid from appointments where id = '00000000-0000-0000-0000-000000000102'), 30000::numeric);
select pg_temp.check('2. la seña no da comisión mientras está agendado', (select commission from appointments where id = '00000000-0000-0000-0000-000000000102'), null::numeric);
select pg_temp.check('2. la seña no da millas mientras está agendado',
  (select count(*) from loyalty_transactions where appointment_id = '00000000-0000-0000-0000-000000000102')::int, 0);

insert into appointment_items (appointment_id, treatment_id, quantity, price) values
  ('00000000-0000-0000-0000-000000000102', '00000000-0000-0000-0000-0000000000e1', 2, 210000);
insert into appointment_payments (organization_id, branch_id, appointment_id, account_id, amount, exchange_rate) values
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-000000000102', :'usd', 100, 1200),
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-000000000102', :'usd', 50, null);
update appointments set status = 'completed' where id = '00000000-0000-0000-0000-000000000102';

select pg_temp.check('2. cobrado = seña + dólares cotizados (los sin cotización no suman)',
  (select amount_paid from appointments where id = '00000000-0000-0000-0000-000000000102'), 150000::numeric);
select pg_temp.check('2. dólares = todos los dólares', (select amount_usd from appointments where id = '00000000-0000-0000-0000-000000000102'), 150::numeric);
select pg_temp.check('2. forma de pago: la seña primero',
  (select payment_method like 'Seña Mercado Pago + %' from appointments where id = '00000000-0000-0000-0000-000000000102'), true);
select pg_temp.check('2. forma de pago: los dólares con su cotización (o sin)',
  (select payment_method like '%Dólares (US$ 100 a $1200)%' and payment_method like '%Dólares (US$ 50 sin cotización)%'
     from appointments where id = '00000000-0000-0000-0000-000000000102'), true);
select pg_temp.check('2. comisión sobre lo cobrado en pesos', (select commission from appointments where id = '00000000-0000-0000-0000-000000000102'), 45000::numeric);
select pg_temp.check('2. insumo: 2 jeringas', (select sum(cost) from appointment_items where appointment_id = '00000000-0000-0000-0000-000000000102'), 100000::numeric);

-- Comisión a mano (marca/franquiciado): no la pisa una corrección del cobro; vacía vuelve a ser automática
do $$ begin perform set_commission('00000000-0000-0000-0000-000000000102', 10000); end $$;
update appointment_payments set exchange_rate = 1300
 where appointment_id = '00000000-0000-0000-0000-000000000102' and account_id = :'usd' and exchange_rate = 1200;
select pg_temp.check('2. comisión a mano se mantiene', (select commission from appointments where id = '00000000-0000-0000-0000-000000000102'), 10000::numeric);
do $$ begin perform set_commission('00000000-0000-0000-0000-000000000102', null); end $$;
update appointment_payments set exchange_rate = 1200
 where appointment_id = '00000000-0000-0000-0000-000000000102' and account_id = :'usd' and exchange_rate = 1300;
select pg_temp.check('2. comisión vuelve a ser automática', (select commission from appointments where id = '00000000-0000-0000-0000-000000000102'), 45000::numeric);

-- ---------------------------------------------------------------------
-- 3. Turno del 31 a la noche registrado al día siguiente: cuenta en octubre en todas las pantallas
--    (01:00 UTC del 1/11 = 22:00 del 31/10 en Argentina)
-- ---------------------------------------------------------------------
insert into appointments (id, organization_id, branch_id, patient_id, professional_id, scheduled_at) values
  ('00000000-0000-0000-0000-000000000103', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1',
   '00000000-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-0000000000d1', '2026-11-01 01:00+00');
insert into appointment_items (appointment_id, treatment_id, quantity, price) values
  ('00000000-0000-0000-0000-000000000103', '00000000-0000-0000-0000-0000000000e3', null, 600000);
insert into appointment_payments (organization_id, branch_id, appointment_id, account_id, amount) values
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-000000000103', :'mp', 600000);
update appointments set status = 'completed', completed_at = '2026-11-01 10:00-03'
 where id = '00000000-0000-0000-0000-000000000103';

-- Ventas de octubre (como la marca)
select branch_financials('00000000-0000-0000-0000-0000000000b1', '2026-10-01', '2026-10-31') as oct \gset
select branch_financials('00000000-0000-0000-0000-0000000000b1', '2026-11-01', '2026-11-30') as nov \gset
select pg_temp.check('Ventas octubre: turnos', (:'oct'::jsonb ->> 'turnos')::int, 3);
select pg_temp.check('Ventas octubre: facturado', (:'oct'::jsonb ->> 'facturado')::numeric, 1010000::numeric);
select pg_temp.check('Ventas octubre: insumos', (:'oct'::jsonb ->> 'costo')::numeric, 190000::numeric);
select pg_temp.check('Ventas octubre: comisión', (:'oct'::jsonb ->> 'comision')::numeric, 303000::numeric);
select pg_temp.check('Ventas octubre: neto = facturado − insumos − comisión', (:'oct'::jsonb ->> 'ingreso_neto')::numeric, 517000::numeric);
select pg_temp.check('Ventas octubre: dólares', (:'oct'::jsonb ->> 'dolares')::numeric, 150::numeric);
select pg_temp.check('Ventas octubre: dólares sin cotizar', (:'oct'::jsonb ->> 'dolares_sin_cotizar')::numeric, 50::numeric);
select pg_temp.check('Ventas octubre: ítems sin insumo', (:'oct'::jsonb ->> 'items_sin_costo')::int, 2);
select pg_temp.check('Ventas noviembre: el turno del 31 no aparece', (:'nov'::jsonb ->> 'turnos')::int, 0);
select pg_temp.check('Ventas octubre: por profesional suma lo mismo',
  (select sum((x ->> 'facturado')::numeric) from jsonb_array_elements(:'oct'::jsonb -> 'por_profesional') x), 1010000::numeric);
select pg_temp.check('Ventas octubre: por cuenta (Mercado Pago)',
  (select (x ->> 'monto')::numeric from jsonb_array_elements(:'oct'::jsonb -> 'por_cuenta') x where x ->> 'cuenta' = 'Mercado Pago'), 830000::numeric);

select pg_temp.check('Comisiones octubre: misma comisión que Ventas',
  (select sum(commission) from professional_commissions('00000000-0000-0000-0000-0000000000b1', null, '2026-10-01', '2026-10-31')),
  303000::numeric);
select pg_temp.check('Comisiones noviembre: vacío',
  (select count(*) from professional_commissions('00000000-0000-0000-0000-0000000000b1', null, '2026-11-01', '2026-11-30'))::int, 0);

select pg_temp.check('Facturación octubre: Mercado Pago',
  (select total_ars from billing_by_account('00000000-0000-0000-0000-0000000000b1', '2026-10-01', '2026-10-31') where account_name = 'Mercado Pago'),
  830000::numeric);
select pg_temp.check('Facturación octubre: dólares en pesos (solo los cotizados)',
  (select total_ars from billing_by_account('00000000-0000-0000-0000-0000000000b1', '2026-10-01', '2026-10-31') where account_name = 'Dólares'),
  120000::numeric);
select pg_temp.check('Facturación octubre: dólares en dólares (todos)',
  (select total_usd from billing_by_account('00000000-0000-0000-0000-0000000000b1', '2026-10-01', '2026-10-31') where account_name = 'Dólares'),
  150::numeric);
select pg_temp.check('Facturación noviembre: vacío',
  (select sum(total_ars) from billing_by_account('00000000-0000-0000-0000-0000000000b1', '2026-11-01', '2026-11-30')), 0::numeric);

-- Monotributo: solo cuentan las cuentas con titular; $830.000 de $1.000.000 con alerta al 80% = aviso
select pg_temp.check('Monotributo octubre: lo del mes',
  (select month_total from holder_status('00000000-0000-0000-0000-0000000000b1', '2026-10-01')), 830000::numeric);
select pg_temp.check('Monotributo octubre: últimos 12 meses',
  (select last12_total from holder_status('00000000-0000-0000-0000-0000000000b1', '2026-10-01')), 830000::numeric);
select pg_temp.check('Monotributo octubre: pasó el 80% del tope → aviso',
  (select level from holder_status('00000000-0000-0000-0000-0000000000b1', '2026-10-01')), 'warn');
select pg_temp.check('Monotributo noviembre: el mes arranca en cero',
  (select month_total from holder_status('00000000-0000-0000-0000-0000000000b1', '2026-11-01')), 0::numeric);
select pg_temp.check('Monotributo noviembre: los 12 meses siguen sumando octubre',
  (select last12_total from holder_status('00000000-0000-0000-0000-0000000000b1', '2026-11-01')), 830000::numeric);
insert into appointment_payments (organization_id, branch_id, appointment_id, account_id, amount) values
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-000000000103', :'mp', 170000);
select pg_temp.check('Monotributo: al llegar al tope pasa a «over»',
  (select level from holder_status('00000000-0000-0000-0000-0000000000b1', '2026-10-01')), 'over');
delete from appointment_payments
 where appointment_id = '00000000-0000-0000-0000-000000000103' and amount = 170000;
select pg_temp.check('Borrar una parte del cobro recalcula el total',
  (select amount_paid from appointments where id = '00000000-0000-0000-0000-000000000103'), 600000::numeric);

-- ---------------------------------------------------------------------
-- 4. Quién ve y quién corrige
-- ---------------------------------------------------------------------
-- Recepción corrige el cobro de un turno ya atendido: queda el aviso con antes y después
select pg_temp.as_user('00000000-0000-0000-0000-00000000aa03', 'recepcion@prueba.test');
set local role authenticated;
update appointment_payments set amount = 65000
 where appointment_id = '00000000-0000-0000-0000-000000000101' and account_id = :'efectivo';
reset role;
select pg_temp.check('Recepción corrige un cobro atendido: el total cambia',
  (select amount_paid from appointments where id = '00000000-0000-0000-0000-000000000101'), 265000::numeric);
select pg_temp.check('Recepción corrige un cobro atendido: queda un aviso',
  (select count(*) from change_alerts where appointment_id = '00000000-0000-0000-0000-000000000101' and kind = 'payment_edited')::int, 1);
select pg_temp.check('El aviso guarda el total de antes',
  (select (before ->> 'total')::numeric from change_alerts where appointment_id = '00000000-0000-0000-0000-000000000101'), 260000::numeric);
select pg_temp.check('El aviso guarda el total de después',
  (select (after ->> 'total')::numeric from change_alerts where appointment_id = '00000000-0000-0000-0000-000000000101'), 265000::numeric);

-- Recepción y profesional no ven costos ni comisiones (ni con la API)
do $$
begin
  perform set_config('t.costo', 'visible', true);
  set local role authenticated;
  begin
    perform cost from appointment_items limit 1;
  exception when insufficient_privilege then
    perform set_config('t.costo', 'oculto', true);
  end;
  reset role;
end $$;
select pg_temp.check('Recepción no puede leer el costo de los ítems', current_setting('t.costo'), 'oculto');
do $$
begin
  perform set_config('t.comision', 'visible', true);
  set local role authenticated;
  begin
    perform commission from appointments limit 1;
  exception when insufficient_privilege then
    perform set_config('t.comision', 'oculto', true);
  end;
  reset role;
end $$;
select pg_temp.check('Recepción no puede leer la comisión', current_setting('t.comision'), 'oculto');

do $$
begin
  perform set_config('t.ventas', 'visible', true);
  begin
    perform branch_financials('00000000-0000-0000-0000-0000000000b1', '2026-10-01', '2026-10-31');
  exception when others then
    perform set_config('t.ventas', 'bloqueado', true);
  end;
  perform set_config('t.carga', 'pudo', true);
  begin
    perform set_commission('00000000-0000-0000-0000-000000000101', 1);
  exception when others then
    perform set_config('t.carga', 'no pudo', true);
  end;
end $$;
select pg_temp.check('Recepción no ve Ventas', current_setting('t.ventas'), 'bloqueado');
select pg_temp.check('Recepción no carga comisiones a mano', current_setting('t.carga'), 'no pudo');

-- La profesional ve sus comisiones, no las de otras
select pg_temp.as_user('00000000-0000-0000-0000-00000000aa04', 'doctora@prueba.test');
select pg_temp.check('La profesional ve sus comisiones de octubre',
  (select sum(commission) from professional_commissions('00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000d1', '2026-10-01', '2026-10-31')),
  (select sum(commission) from appointments where professional_id = '00000000-0000-0000-0000-0000000000d1'
     and status = 'completed' and scheduled_at < '2026-11-01 00:00-03'));
do $$
begin
  perform set_config('t.todas', 'visible', true);
  begin
    perform professional_commissions('00000000-0000-0000-0000-0000000000b1', null, '2026-10-01', '2026-10-31');
  exception when others then
    perform set_config('t.todas', 'bloqueado', true);
  end;
end $$;
select pg_temp.check('La profesional no ve las comisiones de todas', current_setting('t.todas'), 'bloqueado');

-- ---------------------------------------------------------------------
-- 5. Guardar el turno en un solo paso (save_appointment): todo o nada
-- ---------------------------------------------------------------------
select set_config('t.mp', :'mp', true), set_config('t.efectivo', :'efectivo', true);
select pg_temp.as_user('00000000-0000-0000-0000-00000000aa03', 'recepcion@prueba.test');
set local role authenticated;
select save_appointment(null, '00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000f1',
  '00000000-0000-0000-0000-0000000000d1', '2026-10-25 10:00-03', 30, null, 'completed',
  '[{"treatment_id":"00000000-0000-0000-0000-0000000000e3","price":40000}]'::jsonb,
  jsonb_build_array(jsonb_build_object('account_id', current_setting('t.mp'), 'amount', 40000))) as nuevo \gset
reset role;
select set_config('t.nuevo', :'nuevo', true);
select pg_temp.check('5. turno guardado en un paso: queda atendido',
  (select status::text from appointments where id = :'nuevo'), 'completed');
select pg_temp.check('5. turno guardado en un paso: cobrado', (select amount_paid from appointments where id = :'nuevo'), 40000::numeric);
select pg_temp.check('5. turno guardado en un paso: comisión 30%', (select commission from appointments where id = :'nuevo'), 12000::numeric);

-- Una edición que falla a la mitad (un cobro de $0) no deja el turno a medias
do $$
begin
  perform set_config('t.fallo', 'guardó', true);
  set local role authenticated;
  begin
    perform save_appointment(current_setting('t.nuevo')::uuid, '00000000-0000-0000-0000-0000000000b1',
      '00000000-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-0000000000d1', '2026-10-25 10:00-03', 30, null,
      'completed', '[{"treatment_id":"00000000-0000-0000-0000-0000000000e1","quantity":1,"price":90000}]'::jsonb,
      jsonb_build_array(jsonb_build_object('account_id', current_setting('t.efectivo'), 'amount', 0)));
  exception when others then
    perform set_config('t.fallo', 'no guardó', true);
  end;
  reset role;
end $$;
select pg_temp.check('5. edición con un cobro inválido: no se guarda', current_setting('t.fallo'), 'no guardó');
select pg_temp.check('5. edición fallida: quedan los tratamientos de antes',
  (select string_agg(treatment_id::text, ',') from appointment_items where appointment_id = :'nuevo'),
  '00000000-0000-0000-0000-0000000000e3');
select pg_temp.check('5. edición fallida: queda el cobro de antes', (select amount_paid from appointments where id = :'nuevo'), 40000::numeric);

-- Un turno nuevo que falla no queda creado
select count(*) as antes from appointments \gset
do $$
begin
  set local role authenticated;
  begin
    perform save_appointment(null, '00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000f1',
      null, '2026-10-26 10:00-03', 30, null, 'completed',
      '[{"treatment_id":"00000000-0000-0000-0000-0000000000e3","price":1000}]'::jsonb,
      '[{"account_id":"00000000-0000-0000-0000-00000000dead","amount":1000}]'::jsonb);
  exception when others then
    null;
  end;
  reset role;
end $$;
select pg_temp.check('5. turno nuevo con un cobro inválido: no queda creado', (select count(*) from appointments), :antes::bigint);

-- Recepción no puede cargar una comisión a mano al guardar (y no se guarda nada)
do $$
begin
  perform set_config('t.com', 'guardó', true);
  set local role authenticated;
  begin
    perform save_appointment(current_setting('t.nuevo')::uuid, '00000000-0000-0000-0000-0000000000b1',
      '00000000-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-0000000000d1', '2026-10-25 10:00-03', 30, 'cambio',
      'completed', '[{"treatment_id":"00000000-0000-0000-0000-0000000000e3","price":40000}]'::jsonb,
      jsonb_build_array(jsonb_build_object('account_id', current_setting('t.mp'), 'amount', 40000)), true, 1);
  exception when others then
    perform set_config('t.com', 'no guardó', true);
  end;
  reset role;
end $$;
select pg_temp.check('5. recepción con comisión a mano: no se guarda', current_setting('t.com'), 'no guardó');
select pg_temp.check('5. … ni el comentario del turno', (select notes from appointments where id = :'nuevo'), null::text);

-- ---------------------------------------------------------------------
-- 6. Transferencia que no llegó: «Ya lo revisé» solo franquiciado o marca
-- ---------------------------------------------------------------------
reset role;
insert into transfer_checks (id, organization_id, branch_id, appointment_id, account_id, amount, status)
values ('00000000-0000-0000-0000-0000000000c9', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1',
        '00000000-0000-0000-0000-000000000101', :'mp', 777, 'not_found')
on conflict do nothing;
select pg_temp.as_user('00000000-0000-0000-0000-00000000aa03', 'recepcion@prueba.test');
do $$
begin
  perform set_config('t.dis', 'pudo', true);
  set local role authenticated;
  begin
    perform dismiss_transfer_check('00000000-0000-0000-0000-0000000000c9');
  exception when others then
    perform set_config('t.dis', 'no pudo', true);
  end;
  reset role;
end $$;
select pg_temp.check('6. recepción no puede sacar el aviso de una transferencia', current_setting('t.dis'), 'no pudo');
select pg_temp.as_user('00000000-0000-0000-0000-00000000aa02', 'franquiciado@prueba.test');
set local role authenticated;
select dismiss_transfer_check('00000000-0000-0000-0000-0000000000c9');
reset role;
select pg_temp.check('6. el franquiciado la marca revisada',
  (select dismissed_by_name from transfer_checks where id = '00000000-0000-0000-0000-0000000000c9'), 'franquiciado@prueba.test');

-- ---------------------------------------------------------------------
-- 7. Funciones por sede: la marca las apaga y la base deja de hacerlas
-- ---------------------------------------------------------------------
reset role;
insert into mp_connections (organization_id, branch_id, account_id, mp_user_id)
values ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', :'mp', 'mp-prueba');
insert into integrations (id, organization_id, branch_id, type, name, events)
values ('00000000-0000-0000-0000-0000000000ab', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1',
        'google_sheets', 'Planilla', array['appointment.saved']);

-- El franquiciado no puede prenderse ni apagarse funciones (solo la marca escribe sucursales)
select pg_temp.as_user('00000000-0000-0000-0000-00000000aa02', 'franquiciado@prueba.test');
set local role authenticated;
update branches set disabled_features = array['promos'] where id = '00000000-0000-0000-0000-0000000000b1';
reset role;
select pg_temp.check('7. el franquiciado no cambia las funciones de su sede',
  (select disabled_features from branches where id = '00000000-0000-0000-0000-0000000000b1'), '{}'::text[]);

-- Prendidas: el cobro en una cuenta conectada crea su chequeo y el turno se encola para la planilla
select pg_temp.as_user('00000000-0000-0000-0000-00000000aa01', 'marca@prueba.test');
set local role authenticated;
select save_appointment(null, '00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000f1',
  null, '2026-10-27 10:00-03', 30, null, 'completed',
  '[{"treatment_id":"00000000-0000-0000-0000-0000000000e3","price":5000}]'::jsonb,
  jsonb_build_array(jsonb_build_object('account_id', current_setting('t.mp'), 'amount', 5000))) as prendida \gset
reset role;
select pg_temp.check('7. prendida: se crea el chequeo de Mercado Pago',
  (select count(*) from transfer_checks where appointment_id = :'prendida')::int, 1);
select pg_temp.check('7. prendida: se encola para la planilla',
  (select count(*) from event_outbox where entity_id = :'prendida')::int > 0, true);

-- La marca apaga todo en la sede
set local role authenticated;
update branches set disabled_features = array['ads', 'mp', 'promos', 'integrations']
 where id = '00000000-0000-0000-0000-0000000000b1';
select save_appointment(null, '00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000f1',
  null, '2026-10-28 10:00-03', 30, null, 'completed',
  '[{"treatment_id":"00000000-0000-0000-0000-0000000000e3","price":6000}]'::jsonb,
  jsonb_build_array(jsonb_build_object('account_id', current_setting('t.mp'), 'amount', 6000))) as apagada \gset
reset role;
select pg_temp.check('7. apagada: el cobro se guarda igual', (select amount_paid from appointments where id = :'apagada'), 6000::numeric);
select pg_temp.check('7. apagada: no se crea chequeo de Mercado Pago',
  (select count(*) from transfer_checks where appointment_id = :'apagada')::int, 0);
select pg_temp.check('7. apagada: no se encola para la planilla',
  (select count(*) from event_outbox where entity_id = :'apagada')::int, 0);
insert into leads (organization_id, branch_id, external_id)
values ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', 'lead-prueba');
select pg_temp.check('7. apagada: no entran leads de Facebook',
  (select count(*) from leads where external_id = 'lead-prueba')::int, 0);

-- Promos propias apagadas: el franquiciado no crea; la marca sí
select pg_temp.as_user('00000000-0000-0000-0000-00000000aa02', 'franquiciado@prueba.test');
do $$
begin
  perform set_config('t.promo', 'creó', true);
  set local role authenticated;
  begin
    insert into promotions (organization_id, branch_id, name, price)
    values ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', 'Promo sede', 1000);
  exception when others then
    perform set_config('t.promo', 'no creó', true);
  end;
  reset role;
end $$;
select pg_temp.check('7. promos apagadas: el franquiciado no crea promos de la sede', current_setting('t.promo'), 'no creó');
select pg_temp.as_user('00000000-0000-0000-0000-00000000aa01', 'marca@prueba.test');
set local role authenticated;
insert into promotions (organization_id, branch_id, name, price)
values ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', 'Promo de la marca', 1000);
reset role;
select pg_temp.check('7. promos apagadas: la marca sí crea promos de la sede',
  (select count(*) from promotions where name = 'Promo de la marca')::int, 1);
select pg_temp.check('7. la marca ve al franquiciado en la información',
  (select count(*) from franchisee_overview('00000000-0000-0000-0000-0000000000a1'))::int, 1);

-- ---------------------------------------------------------------------
-- 8. Lo que dejó la paciente (ficha): facturado − insumos − comisión, solo para quien ve costos
-- ---------------------------------------------------------------------
reset role;
select pg_temp.as_user('00000000-0000-0000-0000-00000000aa02', 'franquiciado@prueba.test');
select pg_temp.check('8. ganancia de la paciente = facturado − insumos − comisión',
  (select net from patient_financials('00000000-0000-0000-0000-0000000000f1')),
  (select sum(a.amount_paid) - coalesce((select sum(i.cost) from appointment_items i join appointments x on x.id = i.appointment_id
                                         where x.patient_id = '00000000-0000-0000-0000-0000000000f1' and x.status = 'completed'), 0)
          - sum(coalesce(a.commission, 0))
     from appointments a where a.patient_id = '00000000-0000-0000-0000-0000000000f1' and a.status = 'completed'));
select pg_temp.as_user('00000000-0000-0000-0000-00000000aa03', 'recepcion@prueba.test');
select pg_temp.check('8. recepción no ve la ganancia de la paciente',
  (select count(*) from patient_financials('00000000-0000-0000-0000-0000000000f1'))::int, 0);

-- ---------------------------------------------------------------------
-- 9. Importar la planilla: entra una vez, sin millas ni Mercado Pago, con la comisión y el insumo de la planilla
-- ---------------------------------------------------------------------
reset role;
update branches set disabled_features = '{}' where id = '00000000-0000-0000-0000-0000000000b1';
select set_config('t.rows', jsonb_build_array(
  jsonb_build_object('ref', 'sheet:a1', 'date', '2024-03-05', 'first_name', 'Lucía', 'last_name', 'Planilla',
    'dni', '30.111.222', 'phone', '351 555-1234', 'email', 'lucia@prueba.test', 'patient_key', 'sheet-dni:30111222',
    'professional', 'Daniel Felix', 'raw', 'BTX + AH labios', 'comment', 'no fuma',
    'items', jsonb_build_array(
      jsonb_build_object('treatment', 'Botox', 'price', 60000, 'lot', 'L123'),
      jsonb_build_object('treatment', 'Ácido hialurónico', 'zone', 'Labios', 'quantity', 1, 'price', 40000)),
    'payments', jsonb_build_array(
      jsonb_build_object('account', 'Mercado Pago', 'amount', 70000),
      jsonb_build_object('account', 'efectivo', 'amount', 30000)),
    'commission', 20000, 'supplies', 15000),
  jsonb_build_object('ref', 'sheet:a2', 'date', '2024-03-20', 'first_name', 'Lucia', 'last_name', 'Planilla',
    'dni', '30111222', 'patient_key', 'sheet-dni:30111222', 'raw', 'control btx',
    'items', jsonb_build_array(jsonb_build_object('treatment', 'Control', 'zone', 'Botox', 'price', 0)),
    'payments', '[]'::jsonb)
)::text, true);
select pg_temp.as_user('00000000-0000-0000-0000-00000000aa02', 'franquiciado@prueba.test');
set local role authenticated;
select import_sheet_rows('00000000-0000-0000-0000-0000000000b1', current_setting('t.rows')::jsonb) as primera \gset
select import_sheet_rows('00000000-0000-0000-0000-0000000000b1', current_setting('t.rows')::jsonb) as segunda \gset
reset role;
select pg_temp.check('9. primera vez: entran las 2 visitas', (:'primera'::jsonb ->> 'imported')::int, 2);
select pg_temp.check('9. primera vez: 1 paciente nueva (DNI con puntos = sin puntos)', (:'primera'::jsonb ->> 'patients')::int, 1);
select pg_temp.check('9. segunda vez: no entra nada repetido', (:'segunda'::jsonb ->> 'imported')::int, 0);
select id as imp from appointments where external_ref = 'sheet:a1' \gset
select pg_temp.check('9. cobrado = suma de las cuentas', (select amount_paid from appointments where id = :'imp'), 100000::numeric);
select pg_temp.check('9. comisión de la planilla', (select commission from appointments where id = :'imp'), 20000::numeric);
select pg_temp.check('9. insumo de la planilla', (select sum(cost) from appointment_items where appointment_id = :'imp'), 15000::numeric);
select pg_temp.check('9. no da millas', (select count(*) from loyalty_transactions where appointment_id = :'imp')::int, 0);
select pg_temp.check('9. no crea chequeo de Mercado Pago', (select count(*) from transfer_checks where appointment_id = :'imp')::int, 0);
select pg_temp.check('9. no se manda a la planilla', (select count(*) from event_outbox where entity_id = :'imp')::int, 0);
select pg_temp.check('9. cuenta en el día de la planilla',
  ((select completed_at from appointments where id = :'imp') at time zone 'America/Argentina/Buenos_Aires')::date, '2024-03-05'::date);
select pg_temp.check('9. el comentario queda como nota clínica',
  (select author_name || ': ' || body from clinical_notes where appointment_id = :'imp'), 'Planilla: no fuma');
select pg_temp.check('9. paciente con ficha incompleta y sin consentimiento',
  (select consent_data_at is null and consent_marketing_at is null from patients where dni = '30111222'), true);
select pg_temp.check('9. el médico que no estaba se crea inactivo',
  (select is_active from professionals where full_name = 'Daniel Felix'), false);
select pg_temp.check('9. el control entra como tratamiento inactivo «Control»',
  (select is_active from treatments where name = 'Control' and organization_id = '00000000-0000-0000-0000-0000000000a1'), false);
select pg_temp.as_user('00000000-0000-0000-0000-00000000aa03', 'recepcion@prueba.test');
do $$
begin
  perform set_config('t.imp', 'pudo', true);
  set local role authenticated;
  begin
    perform import_sheet_rows('00000000-0000-0000-0000-0000000000b1', '[]'::jsonb);
  exception when others then
    perform set_config('t.imp', 'no pudo', true);
  end;
  reset role;
end $$;
select pg_temp.check('9. recepción no puede importar', current_setting('t.imp'), 'no pudo');

-- ---------------------------------------------------------------------
-- 10. Recall por sucursal: el catálogo de la marca vale hasta que la sucursal lo cambia
-- ---------------------------------------------------------------------
reset role;
update treatments set recall_days = 120 where id = '00000000-0000-0000-0000-0000000000e2';
select id as lucia from patients where dni = '30111222' \gset
create function pg_temp.due() returns date language sql as $$
  select due_date from recall_queue
   where patient_id = current_setting('t.lucia')::uuid and treatment_id = '00000000-0000-0000-0000-0000000000e2'
$$;
select set_config('t.lucia', :'lucia', true);
select pg_temp.check('10. sin cambios: los días del catálogo (Botox 120)', pg_temp.due(), '2024-03-05'::date + 120);

select pg_temp.as_user('00000000-0000-0000-0000-00000000aa02', 'franquiciado@prueba.test');
set local role authenticated;
select save_recall_settings('00000000-0000-0000-0000-0000000000b1', ' Hola {nombre} ',
  '[{"treatment_id": "00000000-0000-0000-0000-0000000000e2", "days": 90}]');
reset role;
select pg_temp.check('10. el franquiciado lo cambia para su sucursal (90)', pg_temp.due(), '2024-03-05'::date + 90);
select pg_temp.check('10. el mensaje de la sucursal se guarda sin espacios de más',
  (select recall_message from branches where id = '00000000-0000-0000-0000-0000000000b1'), 'Hola {nombre}');
select pg_temp.check('10. el catálogo de la marca no cambia',
  (select recall_days from treatments where id = '00000000-0000-0000-0000-0000000000e2'), 120);

select pg_temp.as_user('00000000-0000-0000-0000-00000000aa02', 'franquiciado@prueba.test');
set local role authenticated;
select save_recall_settings('00000000-0000-0000-0000-0000000000b1', '',
  '[{"treatment_id": "00000000-0000-0000-0000-0000000000e2", "days": null}]');
reset role;
select pg_temp.check('10. vacío = ese tratamiento sale de Recall', pg_temp.due(), null::date);
select pg_temp.check('10. mensaje vacío = el de siempre',
  (select recall_message from branches where id = '00000000-0000-0000-0000-0000000000b1'), null::text);

select pg_temp.as_user('00000000-0000-0000-0000-00000000aa02', 'franquiciado@prueba.test');
set local role authenticated;
select save_recall_settings('00000000-0000-0000-0000-0000000000b1', '',
  '[{"treatment_id": "00000000-0000-0000-0000-0000000000e2", "days": 120}]');
reset role;
select pg_temp.check('10. igual que el catálogo: no queda nada guardado (sigue a la marca)',
  (select count(*) from branch_recall_days where branch_id = '00000000-0000-0000-0000-0000000000b1')::int, 0);

select pg_temp.as_user('00000000-0000-0000-0000-00000000aa03', 'recepcion@prueba.test');
do $$
begin
  perform set_config('t.rec', 'pudo', true);
  set local role authenticated;
  begin
    perform save_recall_settings('00000000-0000-0000-0000-0000000000b1', 'otro',
      '[{"treatment_id": "00000000-0000-0000-0000-0000000000e2", "days": 30}]');
  exception when others then
    perform set_config('t.rec', 'no pudo', true);
  end;
  begin
    insert into branch_recall_days (organization_id, branch_id, treatment_id, recall_days)
    values ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1',
            '00000000-0000-0000-0000-0000000000e2', 30);
    perform set_config('t.rec', current_setting('t.rec') || ' / escribió la tabla', true);
  exception when others then
    null;
  end;
  reset role;
end $$;
select pg_temp.check('10. recepción no puede cambiar el recall', current_setting('t.rec'), 'no pudo');

-- ---------------------------------------------------------------------
-- 11. Factura electrónica: lo facturado por titular (las notas de crédito restan) y quién ve qué
-- ---------------------------------------------------------------------
reset role;
insert into arca_connections (id, organization_id, branch_id, holder_id, environment, cuit, business_name, address, point_of_sale, status)
values ('00000000-0000-0000-0000-0000000000c9', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1',
        '00000000-0000-0000-0000-0000000000a9', 'prod', '20273940589', 'Titular MP', 'Calle 1', 3, 'ready');
insert into arca_secrets (connection_id, private_key, csr) values ('00000000-0000-0000-0000-0000000000c9', 'CLAVE', 'CSR');
insert into invoices (id, organization_id, branch_id, holder_id, connection_id, environment, cuit, cbte_tipo, point_of_sale,
                      number, status, issue_date, concept, doc_type, iva_condition, total, cae)
values
  ('00000000-0000-0000-0000-0000000001f1', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1',
   '00000000-0000-0000-0000-0000000000a9', '00000000-0000-0000-0000-0000000000c9', 'prod', '20273940589', 11, 3, 1, 'issued',
   '2026-11-10', 1, 99, 5, 700000, '1'),
  ('00000000-0000-0000-0000-0000000001f2', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1',
   '00000000-0000-0000-0000-0000000000a9', '00000000-0000-0000-0000-0000000000c9', 'prod', '20273940589', 11, 3, 2, 'issued',
   '2026-11-11', 2, 96, 5, 100000, '2'),
  ('00000000-0000-0000-0000-0000000001f3', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1',
   '00000000-0000-0000-0000-0000000000a9', '00000000-0000-0000-0000-0000000000c9', 'prod', '20273940589', 13, 3, 1, 'issued',
   '2026-11-12', 2, 96, 5, 100000, '3'),
  -- rechazada por ARCA: no suma
  ('00000000-0000-0000-0000-0000000001f4', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1',
   '00000000-0000-0000-0000-0000000000a9', '00000000-0000-0000-0000-0000000000c9', 'prod', '20273940589', 11, 3, 3, 'failed',
   '2026-11-12', 1, 99, 5, 50000, null),
  -- de prueba (homologación): no suma
  ('00000000-0000-0000-0000-0000000001f5', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1',
   '00000000-0000-0000-0000-0000000000a9', '00000000-0000-0000-0000-0000000000c9', 'test', '20273940589', 11, 3, 1, 'issued',
   '2026-11-12', 1, 99, 5, 90000, '5');
update invoices set cancels_invoice_id = '00000000-0000-0000-0000-0000000001f2' where id = '00000000-0000-0000-0000-0000000001f3';

do $$
begin
  perform set_config('t.dup', 'entró', true);
  begin
    insert into invoices (organization_id, branch_id, holder_id, environment, cuit, cbte_tipo, point_of_sale, number, status,
                          issue_date, concept, doc_type, iva_condition, total)
    values ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000a9',
            'prod', '20273940589', 11, 3, 1, 'pending', '2026-11-13', 1, 99, 5, 1);
  exception when unique_violation then
    perform set_config('t.dup', 'no entró', true);
  end;
end $$;
select pg_temp.check('11. el mismo número de factura no se usa dos veces', current_setting('t.dup'), 'no entró');

select pg_temp.as_user('00000000-0000-0000-0000-00000000aa02', 'franquiciado@prueba.test');
set local role authenticated;
select set_config('t.fact', (select total from invoiced_by_holder('00000000-0000-0000-0000-0000000000b1', '2026-11-01', '2026-11-30'))::text, true);
reset role;
select pg_temp.check('11. facturado del titular: facturas menos notas de crédito (sin rechazadas ni de prueba)',
  current_setting('t.fact')::numeric, 700000.00::numeric);

select pg_temp.as_user('00000000-0000-0000-0000-00000000aa03', 'recepcion@prueba.test');
set local role authenticated;
select set_config('t.inv', (select count(*) from invoices)::text, true),
       set_config('t.con', (select count(*) from arca_connections)::text, true);
do $$
begin
  perform set_config('t.sec', 'leyó', true);
  begin
    perform 1 from arca_secrets;
  exception when insufficient_privilege then
    perform set_config('t.sec', 'no pudo', true);
  end;
  perform set_config('t.ins', 'escribió', true);
  begin
    update invoices set total = 1 where id = '00000000-0000-0000-0000-0000000001f1';
    if not found then perform set_config('t.ins', 'no pudo', true); end if;
  exception when others then
    perform set_config('t.ins', 'no pudo', true);
  end;
end $$;
reset role;
select pg_temp.check('11. recepción ve las facturas (factura desde el turno)', current_setting('t.inv')::int, 5);
select pg_temp.check('11. recepción ve qué titulares están conectados', current_setting('t.con')::int, 1);
select pg_temp.check('11. nadie del equipo lee la clave del certificado', current_setting('t.sec'), 'no pudo');
select pg_temp.check('11. una factura no se toca desde la app (solo el servidor)', current_setting('t.ins'), 'no pudo');
select pg_temp.as_user('00000000-0000-0000-0000-00000000aa03', 'recepcion@prueba.test');
set local role authenticated;
do $$
begin
  perform set_config('t.fac', 'vio', true);
  begin
    perform invoiced_by_holder('00000000-0000-0000-0000-0000000000b1', '2026-11-01', '2026-11-30');
  exception when others then
    perform set_config('t.fac', 'no pudo', true);
  end;
end $$;
reset role;
select pg_temp.check('11. recepción no ve el total facturado por titular', current_setting('t.fac'), 'no pudo');

select pg_temp.as_user('00000000-0000-0000-0000-00000000aa04', 'doctora@prueba.test');
set local role authenticated;
select set_config('t.doc', (select count(*) from invoices)::text, true);
reset role;
select pg_temp.check('11. la doctora no ve facturas', current_setting('t.doc')::int, 0);

-- ---------------------------------------------------------------------
-- 12. Costo de los insumos por sede (franquiciado con permiso de la marca)
-- ---------------------------------------------------------------------
reset role;
create function pg_temp.botox_cost(p_appt uuid) returns numeric language sql as $$
  select cost from appointment_items where appointment_id = p_appt and treatment_id = '00000000-0000-0000-0000-0000000000e2'
$$;

-- Sin permiso: el franquiciado no puede cargar costos de su sede
select pg_temp.as_user('00000000-0000-0000-0000-00000000aa02', 'franquiciado@prueba.test');
do $$
begin
  perform set_config('t.bc', 'pudo', true);
  set local role authenticated;
  begin
    perform save_branch_supply_costs('00000000-0000-0000-0000-0000000000b1',
      '[{"supply_id": "00000000-0000-0000-0000-0000000000c2", "cost": 1500}]');
  exception when others then
    perform set_config('t.bc', 'no pudo', true);
  end;
  reset role;
end $$;
select pg_temp.check('12. sin permiso de la marca, el franquiciado no carga costos', current_setting('t.bc'), 'no pudo');

-- La marca lo habilita: carga la toxina a $1.500 en su sede
reset role;
update branches set franchisee_can = array['supply_costs'] where id = '00000000-0000-0000-0000-0000000000b1';
select pg_temp.as_user('00000000-0000-0000-0000-00000000aa02', 'franquiciado@prueba.test');
set local role authenticated;
select save_branch_supply_costs('00000000-0000-0000-0000-0000000000b1',
  '[{"supply_id": "00000000-0000-0000-0000-0000000000c2", "cost": 1500}]');
select set_config('t.list', (select unit_cost from branch_supply_list('00000000-0000-0000-0000-0000000000b1')
                              where id = '00000000-0000-0000-0000-0000000000c2')::text, true);
reset role;
select pg_temp.check('12. la lista de la sede muestra su costo', current_setting('t.list')::numeric, 1500.00::numeric);
select pg_temp.check('12. el costo de la marca no cambia',
  (select unit_cost from supplies where id = '00000000-0000-0000-0000-0000000000c2'), 2000::numeric);

-- Turno nuevo con 10 unidades de toxina: usa el costo de la sede
insert into appointments (id, organization_id, branch_id, patient_id, professional_id, scheduled_at) values
  ('00000000-0000-0000-0000-000000000112', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1',
   '00000000-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-0000000000d1', '2026-12-10 11:00-03');
insert into appointment_items (appointment_id, treatment_id, quantity, price) values
  ('00000000-0000-0000-0000-000000000112', '00000000-0000-0000-0000-0000000000e2', 10, 80000);
select pg_temp.check('12. turno nuevo: 10 unidades × $1.500 de la sede',
  pg_temp.botox_cost('00000000-0000-0000-0000-000000000112'), 15000::numeric);

-- Vacía el costo de la sede: vuelve a usar el de la marca
select pg_temp.as_user('00000000-0000-0000-0000-00000000aa02', 'franquiciado@prueba.test');
set local role authenticated;
select save_branch_supply_costs('00000000-0000-0000-0000-0000000000b1',
  '[{"supply_id": "00000000-0000-0000-0000-0000000000c2", "cost": null}]');
reset role;
insert into appointments (id, organization_id, branch_id, patient_id, professional_id, scheduled_at) values
  ('00000000-0000-0000-0000-000000000113', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1',
   '00000000-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-0000000000d1', '2026-12-11 11:00-03');
insert into appointment_items (appointment_id, treatment_id, quantity, price) values
  ('00000000-0000-0000-0000-000000000113', '00000000-0000-0000-0000-0000000000e2', 10, 80000);
select pg_temp.check('12. sin costo de la sede: el de la marca (10 × $2.000)',
  pg_temp.botox_cost('00000000-0000-0000-0000-000000000113'), 20000::numeric);
select pg_temp.check('12. lo ya atendido no cambia', pg_temp.botox_cost('00000000-0000-0000-0000-000000000112'), 15000::numeric);

-- Recepción no ve ni carga costos
select pg_temp.as_user('00000000-0000-0000-0000-00000000aa03', 'recepcion@prueba.test');
do $$
begin
  perform set_config('t.rc', 'pudo', true);
  set local role authenticated;
  begin
    perform 1 from branch_supply_list('00000000-0000-0000-0000-0000000000b1');
  exception when others then
    perform set_config('t.rc', 'no pudo', true);
  end;
  reset role;
end $$;
select pg_temp.check('12. recepción no ve los costos', current_setting('t.rc'), 'no pudo');

-- ARCA se puede apagar por sede
reset role;
update branches set disabled_features = array['arca'] where id = '00000000-0000-0000-0000-0000000000b1';
select pg_temp.check('12. factura electrónica apagada en la sede',
  branch_feature_on('00000000-0000-0000-0000-0000000000b1', 'arca'), false);
update branches set disabled_features = '{}', franchisee_can = '{}' where id = '00000000-0000-0000-0000-0000000000b1';

-- ---------------------------------------------------------------------
-- 13. Recall desde una fecha: lo vencido antes no aparece
-- ---------------------------------------------------------------------
reset role;
update treatments set recall_days = 120 where id = '00000000-0000-0000-0000-0000000000e2';
select pg_temp.check('13. sin fecha: aparece el recall viejo de Lucía (Botox 2024)', pg_temp.due() is not null, true);
select pg_temp.as_user('00000000-0000-0000-0000-00000000aa02', 'franquiciado@prueba.test');
set local role authenticated;
select set_recall_from('00000000-0000-0000-0000-0000000000b1', '2026-12-01');
reset role;
select pg_temp.check('13. con fecha 1/12/2026: el de 2024 ya no aparece', pg_temp.due(), null::date);
select pg_temp.as_user('00000000-0000-0000-0000-00000000aa02', 'franquiciado@prueba.test');
set local role authenticated;
select set_recall_from('00000000-0000-0000-0000-0000000000b1', null);
reset role;
select pg_temp.check('13. fecha borrada: vuelve a aparecer', pg_temp.due() is not null, true);

-- ---------------------------------------------------------------------
-- Resultado
-- ---------------------------------------------------------------------
\o
select case when ok then '  ✓ ' || label
            else '  ✕ ' || label || '  (dio ' || coalesce(got, 'vacío') || ', se esperaba ' || coalesce(expected, 'vacío') || ')' end
  from _r order by n;
select format('%s de %s bien', count(*) filter (where ok), count(*)) from _r;
do $$
begin
  if exists (select 1 from _r where not ok) then
    raise exception 'Hay cuentas que no dan';
  end if;
end $$;
rollback;
