-- =====================================================================
-- Recall desde una fecha (Ajustes → Recall): la sede que recién empieza a usar el CRM tiene años de historial
-- importado; sin esto, Recall muestra pacientes que no vienen hace años. branches.recall_from = desde qué día
-- de vencimiento se muestran (vacío = todos). Lo cambian el franquiciado y la marca.
-- =====================================================================

alter table public.branches add column if not exists recall_from date;

create or replace function public.set_recall_from(p_branch uuid, p_from date)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_branch_admin(p_branch) then
    raise exception 'Solo el franquiciado o la marca pueden cambiar el recall';
  end if;
  update branches set recall_from = p_from where id = p_branch;
end $$;
revoke execute on function public.set_recall_from(uuid, date) from public, anon;
grant execute on function public.set_recall_from(uuid, date) to authenticated;

create or replace view public.recall_queue with (security_invoker = true) as
with last_done as (
  select distinct on (a.patient_id, ai.treatment_id)
         a.organization_id,
         a.patient_id,
         ai.treatment_id,
         a.branch_id   as last_branch_id,
         a.id          as last_appointment_id,
         a.completed_at as last_done_at
    from public.appointments a
    join public.appointment_items ai on ai.appointment_id = a.id
   where a.status = 'completed'
   order by a.patient_id, ai.treatment_id, a.completed_at desc
),
days as (
  select ld.*, t.name as treatment_name,
         case when br.treatment_id is not null then br.recall_days else t.recall_days end as recall_days
    from last_done ld
    join public.treatments t on t.id = ld.treatment_id and t.is_active
    left join public.branch_recall_days br on br.branch_id = ld.last_branch_id and br.treatment_id = ld.treatment_id
)
select
  ld.organization_id,
  ld.last_branch_id as branch_id,
  ld.patient_id,
  ld.treatment_id,
  ld.last_appointment_id,
  ld.last_done_at,
  (ld.last_done_at at time zone o.timezone)::date + ld.recall_days as due_date,
  ld.treatment_name,
  ld.recall_days,
  p.first_name,
  p.last_name,
  p.phone,
  p.consent_marketing_at,
  lc.contacted_at as last_contacted_at,
  lc.outcome      as last_outcome
from days ld
join public.organizations o on o.id = ld.organization_id
join public.branches b on b.id = ld.last_branch_id
join public.patients p on p.id = ld.patient_id
left join lateral (
  select rc.contacted_at, rc.outcome
    from public.recall_contacts rc
   where rc.patient_id = ld.patient_id
     and rc.treatment_id = ld.treatment_id
     and rc.contacted_at >= ld.last_done_at
   order by rc.contacted_at desc
   limit 1
) lc on true
where ld.recall_days is not null
  and (b.recall_from is null or (ld.last_done_at at time zone o.timezone)::date + ld.recall_days >= b.recall_from)
  and p.marketing_opt_out_at is null
  and p.phone is not null
  and not exists (
    select 1
      from public.appointments a2
      join public.appointment_items ai2 on ai2.appointment_id = a2.id
     where a2.patient_id = ld.patient_id
       and ai2.treatment_id = ld.treatment_id
       and a2.status = 'scheduled'
       and a2.scheduled_at >= now()
  );

grant select on public.recall_queue to authenticated;
