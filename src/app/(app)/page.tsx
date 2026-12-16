import Link from "next/link";
import { AutoRefresh } from "@/components/auto-refresh";
import { SubmitButton } from "@/components/submit-button";
import { dismissTransferCheck } from "./actions";
import { DayList, shortDate, type DayRow } from "@/components/day-list";
import { createClient } from "@/lib/supabase/server";
import { getContext } from "@/lib/context";
import {
  TZ,
  dayRange,
  fillTemplate,
  fmtMoney,
  fullName,
  todayISO,
  whatsappLink,
} from "@/lib/format";
import { Kpi } from "@/components/kpi";
import { MonthCalendar, monthGrid, type DayCount } from "@/components/month-calendar";
import { WeekCalendar, weekDays, type WeekAppt } from "@/components/week-calendar";

type Row = DayRow;

const ISO_DATE = /^\d{4}-\d{2}-\d{2}$/;
const DEFAULT_REMINDER =
  "Hola {nombre}! Te recordamos tu turno en {sucursal} el {dia} a las {hora}. ¿Nos confirmás si venís?";
const DEFAULT_BIRTHDAY = "¡Feliz cumpleaños, {nombre}! Te saluda todo el equipo de {sucursal}.";

const localDay = (iso: string) => new Date(iso).toLocaleDateString("en-CA", { timeZone: TZ });

function longDate(isoDate: string, withYear = false) {
  const d = new Date(`${isoDate}T12:00:00-03:00`);
  const text = d.toLocaleDateString("es-AR", {
    timeZone: TZ,
    weekday: "long",
    day: "numeric",
    month: "long",
    ...(withYear ? { year: "numeric" } : {}),
  });
  return text.charAt(0).toUpperCase() + text.slice(1);
}

export default async function AgendaPage({
  searchParams,
}: {
  searchParams: Promise<{ fecha?: string; vista?: string; ultimo?: string }>;
}) {
  const ctx = await getContext();
  if (!ctx?.currentBranch) {
    return <p className="text-sm text-muted">No tenés sucursales asignadas.</p>;
  }

  const { fecha, vista, ultimo } = await searchParams;
  const view: "mes" | "semana" = vista === "semana" ? "semana" : "mes";
  const today = todayISO();
  const day = fecha && ISO_DATE.test(fecha) ? fecha : today;
  const month = day.slice(0, 7);
  const grid = view === "semana" ? weekDays(day) : monthGrid(month);
  const gridStart = dayRange(grid[0]).start;
  const gridEnd = dayRange(grid[grid.length - 1]).end;
  const { start, end } = dayRange(day);
  const branchId = ctx.currentBranch.id;
  const supabase = await createClient();
  // La profesional ve solo sus turnos (sin ficha vinculada no ve ninguno)
  const onlyPro = ctx.isProfessionalOnly ? (ctx.professionalId ?? "00000000-0000-0000-0000-000000000000") : null;

  const [
    { data: monthAppts },
    { data: dayAppts },
    { data: due },
    { data: birthdays },
    { data: pastPending },
    { data: holderData },
    { count: newLeads },
    { count: followUpLeads },
    { data: alertData },
    { data: transferData },
    { data: arcaData },
    { count: pendingInvoices },
  ] = await Promise.all([
      // Mes: solo cuántos turnos hay por día. Semana: el detalle de cada turno.
      supabase
        .from("appointments")
        .select(
          view === "semana"
            ? "id, scheduled_at, duration_minutes, status, amount_paid, patient:patients(first_name, last_name), professional:professionals(full_name), items:appointment_items(treatment:treatments(name))"
            : "scheduled_at, status",
        )
        .eq("branch_id", branchId)
        .match(onlyPro ? { professional_id: onlyPro } : {})
        .gte("scheduled_at", gridStart)
        .lt("scheduled_at", gridEnd)
        .neq("status", "cancelled")
        .order("scheduled_at")
        .limit(3000),
      supabase
        .from("appointments")
        // En la misma consulta: la verificación de cada transferencia y si la paciente ya se atendió
        // antes en la sucursal (una vuelta a la base en vez de tres)
        .select(
          `id, scheduled_at, duration_minutes, status, amount_paid, amount_usd, patient:patients(id, first_name, last_name, phone, notes, consent_data_at, prior:appointments(id)), professional:professionals(full_name), items:appointment_items(zone, treatment:treatments(name)), checks:transfer_checks(status, amount, is_deposit, matched_by, transfer_at, note, account:payment_accounts(name))`,
        )
        .eq("branch_id", branchId)
        .match(onlyPro ? { professional_id: onlyPro } : {})
        .gte("scheduled_at", start)
        .lt("scheduled_at", end)
        .eq("patient.prior.branch_id", branchId)
        .eq("patient.prior.status", "completed")
        .lt("patient.prior.scheduled_at", start)
        .limit(1, { referencedTable: "patient.prior" })
        .order("scheduled_at"),
      supabase.from("recall_due_by_branch").select("due_count").eq("branch_id", branchId).maybeSingle(),
      supabase.rpc("birthdays_on", { p_branch: branchId, p_date: day }),
      supabase
        .from("appointments")
        .select("scheduled_at")
        .eq("branch_id", branchId)
        .eq("status", "scheduled")
        .lt("scheduled_at", dayRange(today).start)
        .order("scheduled_at", { ascending: false })
        .limit(200),
      // Topes del monotributo: solo franquiciado (y marca)
      ctx.canManageCurrentBranch
        ? supabase.rpc("holder_status", { p_branch: branchId })
        : Promise.resolve({ data: null }),
      // Si la tabla todavía no existe (falta la migración), devuelve error y count null: no rompe nada
      supabase.from("leads").select("id", { count: "exact", head: true }).eq("branch_id", branchId).eq("status", "new"),
      // Escritos hace 2 días o más que todavía no sacaron turno
      supabase
        .from("leads")
        .select("id", { count: "exact", head: true })
        .eq("branch_id", branchId)
        .eq("status", "contacted")
        .lt("contacted_at", new Date(Date.now() - 2 * 86_400_000).toISOString()),
      // Cambios de recepción sin revisar (solo franquiciado y marca; la base filtra igual)
      ctx.canManageCurrentBranch
        ? supabase
            .from("change_alerts")
            .select("kind, before, after")
            .eq("branch_id", branchId)
            .is("reviewed_at", null)
            .limit(100)
        : Promise.resolve({ data: [] }),
      // Transferencias que no llegaron o hay que revisar, de cualquier día (la profesional no cobra)
      ctx.isProfessionalOnly || !ctx.features.mp
        ? Promise.resolve({ data: [] })
        : supabase
            .from("transfer_checks")
            .select(
              "id, status, amount, is_deposit, appointment:appointments(id, scheduled_at, patient:patients(first_name, last_name)), account:payment_accounts(name)",
            )
            .eq("branch_id", branchId)
            .in("status", ["review", "not_found"])
            .is("dismissed_at", null)
            .order("created_at", { ascending: false })
            .limit(20),
      // Factura electrónica: certificados que vencen en 30 días o con error (solo quien configura)
      ctx.canManageCurrentBranch
        ? supabase
            .from("arca_connections")
            .select("business_name, status, cert_expires_at")
            .eq("branch_id", branchId)
            .or(`status.eq.error,cert_expires_at.lt.${new Date(Date.now() + 30 * 86_400_000).toISOString()}`)
        : Promise.resolve({ data: [] }),
      // Facturas «por confirmar» (se cortó ARCA mientras se emitían)
      !ctx.canManageCurrentBranch
        ? Promise.resolve({ count: 0 })
        : supabase.from("invoices").select("id", { count: "exact", head: true }).eq("branch_id", branchId).eq("status", "pending"),
    ]);

  // Turnos por día para el calendario
  const counts: Record<string, DayCount> = {};
  for (const a of (monthAppts ?? []) as unknown as { scheduled_at: string; status: string }[]) {
    const k = localDay(a.scheduled_at);
    const c = (counts[k] ??= { total: 0, done: 0, pending: 0, noShow: 0 });
    c.total++;
    if (a.status === "completed") c.done++;
    else if (a.status === "scheduled") c.pending++;
    else if (a.status === "no_show") c.noShow++;
  }

  const rows = (dayAppts ?? []) as unknown as (Row & { patient: (Row["patient"] & { prior?: unknown[] }) | null })[];
  // Mercado Pago apagado en la sede: no se muestra el estado de las transferencias
  for (const r of rows) r.checks = ctx.features.mp ? (r.checks ?? []) : [];
  const active = rows.filter((r) => r.status !== "cancelled");
  const done = rows.filter((r) => r.status === "completed");
  const pending = rows.filter((r) => r.status === "scheduled");
  const noShows = rows.filter((r) => r.status === "no_show");
  const revenue = done.reduce((s, r) => s + Number(r.amount_paid ?? 0), 0);
  const dueCount = due?.due_count ?? 0;

  // Primera visita a la sucursal: no tiene ningún turno atendido antes de hoy
  const returning = new Set(
    rows.filter((r) => r.patient && (r.patient.prior?.length ?? 0) > 0).map((r) => r.patient!.id),
  );
  // Solo las que todavía no se atendieron (y con ficha completa: las incompletas ya tienen su aviso)
  const firstVisits = pending.filter((r) => r.patient && r.patient.consent_data_at && !returning.has(r.patient.id));

  const pastDays = [...new Set((pastPending ?? []).map((a) => localDay(a.scheduled_at)))];
  const pastCount = pastPending?.length ?? 0;
  const bdays = (birthdays ?? []) as { id: string; first_name: string; last_name: string | null; phone: string | null; age: number }[];

  const branchLabel = `${ctx.org.name} ${ctx.currentBranch.name}`;
  const reminderTpl = (ctx.org.settings.reminder_message as string | undefined) || DEFAULT_REMINDER;
  const birthdayTpl = (ctx.org.settings.birthday_message as string | undefined) || DEFAULT_BIRTHDAY;
  const canRemind = day >= today;
  const viewParam = view === "semana" ? "&vista=semana" : "";

  const billingAlerts = ((holderData ?? []) as {
    holder_id: string;
    name: string;
    annual_limit: number | null;
    last12_total: number;
    level: string;
  }[]).filter((h) => h.level === "warn" || h.level === "over");

  const waitingTransfer = rows.some((r) => r.checks?.some((c) => c.status === "pending"));

  const notices: React.ReactNode[] = [];
  if (bdays.length) {
    notices.push(
      <li key="bday" className="space-y-1">
        <p className="font-semibold">
          {bdays.length === 1 ? "Cumple años una paciente" : `Cumplen años ${bdays.length} pacientes`}
        </p>
        <ul className="flex flex-wrap gap-2">
          {bdays.map((b) => (
            <li key={b.id} className="flex items-center gap-1.5 rounded-full bg-surface py-0.5 pl-3 pr-1 text-sm">
              <Link href={`/pacientes/${b.id}`} className="hover:text-brand">
                {fullName(b)} <span className="text-muted">({b.age})</span>
              </Link>
              {b.phone && day === today && (
                <a
                  href={whatsappLink(b.phone, fillTemplate(birthdayTpl, { nombre: b.first_name, sucursal: branchLabel }))}
                  target="_blank"
                  rel="noopener noreferrer"
                  className="btn btn-sm"
                >
                  Saludar
                </a>
              )}
            </li>
          ))}
        </ul>
      </li>,
    );
  }
  if (newLeads && day === today && ctx.canContactCurrentBranch && ctx.features.ads) {
    notices.push(
      <li key="leads">
        <Link href="/leads" className="font-semibold hover:text-brand">
          {newLeads === 1 ? "1 lead de los anuncios sin contactar" : `${newLeads} leads de los anuncios sin contactar`}
        </Link>
        <span className="text-muted">: cuanto antes se le escribe, más chances de que saque turno.</span>
      </li>,
    );
  }
  // Un cobro guardado sin cambios no cuenta (mismo criterio que Números → Cambios)
  const changes = ((alertData ?? []) as { kind: string; before: unknown; after: unknown }[]).filter(
    (a) => a.kind !== "payment_edited" || JSON.stringify(a.before) !== JSON.stringify(a.after),
  ).length;
  if (changes && day === today) {
    notices.push(
      <li key="changes">
        <Link href="/cambios" className="font-semibold hover:text-brand">
          {changes === 1 ? "1 cambio de recepción para revisar" : `${changes} cambios de recepción para revisar`}
        </Link>
        <span className="text-muted">: cobros editados después de atender o millas cargadas a mano.</span>
      </li>,
    );
  }
  if (followUpLeads && day === today && ctx.canContactCurrentBranch && ctx.features.ads) {
    notices.push(
      <li key="leads-follow">
        <Link href="/leads" className="font-semibold hover:text-brand">
          {followUpLeads === 1 ? "1 lead para volver a escribirle" : `${followUpLeads} leads para volver a escribirles`}
        </Link>
        <span className="text-muted">: les escribieron hace 2 días o más y todavía no sacaron turno.</span>
      </li>,
    );
  }
  if (firstVisits.length) {
    notices.push(
      <li key="first">
        <span className="font-semibold">
          {firstVisits.length === 1 ? "1 paciente viene por primera vez" : `${firstVisits.length} pacientes vienen por primera vez`}
        </span>
        <span className="text-muted">: conviene confirmar datos y consentimiento.</span>
      </li>,
    );
  }
  if (pastCount && day === today && !ctx.isProfessionalOnly) {
    notices.push(
      <li key="past">
        <span className="font-semibold">
          {pastCount === 1 ? "Hay 1 turno de días anteriores sin registrar" : `Hay ${pastCount} turnos de días anteriores sin registrar`}
        </span>
        <span className="text-muted">. Cobralos o marcalos «No vino»: </span>
        {pastDays.slice(0, 4).map((d, i) => (
          <span key={d}>
            {i > 0 && ", "}
            <Link href={`/?fecha=${d}${viewParam}`} className="link" scroll={false}>
              {shortDate(d)}
            </Link>
          </span>
        ))}
      </li>,
    );
  }

  // Transferencias que no llegaron o hay que revisar: arriba de todo, es plata que puede faltar
  const badTransfers = (transferData ?? []) as unknown as {
    id: string;
    status: "review" | "not_found";
    amount: number;
    is_deposit: boolean;
    appointment: {
      id: string;
      scheduled_at: string;
      patient: { first_name: string; last_name: string | null } | null;
    } | null;
    account: { name: string } | null;
  }[];
  if (badTransfers.length && day === today) {
    notices.push(
      <li key="transfers" className="space-y-1.5">
        <p className="font-semibold text-bad">
          {badTransfers.length === 1
            ? "1 transferencia que no llegó o hay que revisar"
            : `${badTransfers.length} transferencias que no llegaron o hay que revisar`}
        </p>
        <ul className="space-y-1.5">
          {badTransfers.map((t) => (
            <li key={t.id} className="flex flex-wrap items-center justify-between gap-x-3 gap-y-1">
              <Link
                href={t.appointment ? `/turnos/${t.appointment.id}` : "/"}
                className="min-w-0 hover:text-brand"
              >
                <span className="font-semibold">{t.appointment?.patient ? fullName(t.appointment.patient) : "Paciente"}</span>
                {t.appointment && <span className="text-muted"> · {shortDate(localDay(t.appointment.scheduled_at))}</span>}
                <span className="text-muted">
                  {" "}
                  · {t.is_deposit ? "seña " : ""}
                  {t.account?.name ?? "Mercado Pago"} {fmtMoney(t.amount)}:{" "}
                  {t.status === "not_found"
                    ? "no llegó ninguna transferencia por ese monto"
                    : "revisar en Mercado Pago (hay más de una parecida o no coincide el DNI)"}
                </span>
              </Link>
              {ctx.canManageCurrentBranch && (
                <form action={dismissTransferCheck}>
                  <input type="hidden" name="id" value={t.id} />
                  <SubmitButton className="btn btn-sm" pendingText="Guardando...">Ya lo revisé</SubmitButton>
                </form>
              )}
            </li>
          ))}
        </ul>
        {!ctx.canManageCurrentBranch && (
          <p className="text-xs text-muted">Pedile el comprobante a la paciente y avisale al franquiciado.</p>
        )}
      </li>,
    );
  }

  const arcaIssues = (arcaData ?? []) as { business_name: string; status: string; cert_expires_at: string | null }[];
  if ((arcaIssues.length || pendingInvoices) && day === today && ctx.features.arca) {
    notices.push(
      <li key="arca">
        <Link href={pendingInvoices ? "/facturacion" : "/ajustes#factura-electronica"} className="font-semibold hover:text-brand">
          {pendingInvoices
            ? pendingInvoices === 1
              ? "1 factura por confirmar en ARCA"
              : `${pendingInvoices} facturas por confirmar en ARCA`
            : "Factura electrónica: revisar la conexión con ARCA"}
        </Link>
        <span className="text-muted">
          {pendingInvoices
            ? ": se cortó la conexión mientras se emitían. Entrá y tocá «Revisar en ARCA»."
            : `: ${arcaIssues
                .map((c) =>
                  c.status === "error"
                    ? `${c.business_name} tiene un error`
                    : `el certificado de ${c.business_name} vence el ${shortDate(localDay(c.cert_expires_at!))}`,
                )
                .join(" · ")}.`}
        </span>
      </li>,
    );
  }

  // Pendientes: del más urgente al menos (docs/MAPA.md); a la vista los primeros, el resto plegado
  const PRIORITY = ["transfers", "arca", "past", "changes", "leads", "leads-follow", "first", "bday"];
  notices.sort(
    (a, b) =>
      PRIORITY.indexOf(String((a as React.ReactElement).key)) - PRIORITY.indexOf(String((b as React.ReactElement).key)),
  );
  const VISIBLE_NOTICES = 4;

  // Un turno: hora grande y legible, paciente y qué se hace, y a la derecha el estado o las acciones
  return (
    <div className="space-y-6">
      {waitingTransfer && <AutoRefresh />}
      <div className="page-head">
        <div>
          <h1>Agenda</h1>
          <p className="page-sub">{ctx.currentBranch.name}</p>
        </div>
        {!ctx.isProfessionalOnly && (
          <Link href={`/turnos/nuevo?fecha=${day}${viewParam}`} className="btn btn-primary">Nuevo turno</Link>
        )}
      </div>

      {billingAlerts.length > 0 && (
        <div className="space-y-2">
          {billingAlerts.map((h) => {
            const total = Number(h.last12_total);
            const limit = Number(h.annual_limit);
            const over = h.level === "over";
            return (
              <Link
                key={h.holder_id}
                href="/facturacion"
                className={`block rounded-xl border px-4 py-3 text-sm ${
                  over ? "border-bad-line bg-bad-soft text-bad" : "border-warn-line bg-warn-soft text-warn"
                }`}
              >
                <b>{h.name}</b>{" "}
                {over
                  ? `llegó al tope del monotributo: ${fmtMoney(total)} de ${fmtMoney(limit)} en los últimos 12 meses. Revisalo con tu contador.`
                  : `ya facturó el ${Math.floor((total / limit) * 100)}% de su tope: ${fmtMoney(total)} de ${fmtMoney(limit)} en 12 meses (le quedan ${fmtMoney(limit - total)}).`}{" "}
                <span className="underline underline-offset-2">Ver facturación</span>
              </Link>
            );
          })}
        </div>
      )}

      {view === "semana" ? (
        <WeekCalendar
          day={day}
          today={today}
          appts={(monthAppts ?? []) as unknown as WeekAppt[]}
          currency={ctx.org.currency}
        />
      ) : (
        <MonthCalendar month={month} selected={day} today={today} counts={counts} />
      )}

      <section className="space-y-4" aria-label="Turnos del día">
        <div className="flex flex-wrap items-baseline gap-x-3 gap-y-1">
          <h2 className="font-display text-2xl font-normal">{longDate(day, day.slice(0, 4) !== today.slice(0, 4))}</h2>
          {day === today && <span className="badge badge-amber">Hoy</span>}
        </div>

        <div className="kpi-row grid grid-cols-3 gap-2 sm:gap-3">
          <Kpi
            label="Turnos"
            value={String(active.length)}
            hint={
              active.length === 0
                ? "Sin turnos"
                : [
                    pending.length && `${pending.length} por atender`,
                    done.length && `${done.length} atendidas`,
                    noShows.length && `${noShows.length} no vinieron`,
                  ]
                    .filter(Boolean)
                    .join(" · ")
            }
          />
          {!ctx.isProfessionalOnly && (
            <Kpi label="Cobrado" value={fmtMoney(revenue, ctx.org.currency)} hint={done.length === 1 ? "1 atendida" : `${done.length} atendidas`} />
          )}
          <Kpi
            label="Para recontactar"
            value={String(dueCount)}
            hint={dueCount ? "Pacientes a las que les toca volver" : "Recall al día"}
            accent={dueCount > 0}
            href={ctx.canContactCurrentBranch ? "/recall" : undefined}
          />
        </div>

        {notices.length > 0 && (
          <div className="card border-warn-line bg-warn-soft">
            <h3 className="mb-2 text-sm font-semibold text-warn">Pendientes</h3>
            <ul className="space-y-3 text-sm">{notices.slice(0, VISIBLE_NOTICES)}</ul>
            {notices.length > VISIBLE_NOTICES && (
              <details className="mt-3">
                <summary className="cursor-pointer text-sm font-semibold text-warn">
                  {notices.length - VISIBLE_NOTICES === 1 ? "1 más" : `${notices.length - VISIBLE_NOTICES} más`}
                </summary>
                <ul className="mt-3 space-y-3 text-sm">{notices.slice(VISIBLE_NOTICES)}</ul>
              </details>
            )}
          </div>
        )}

        {rows.length === 0 ? (
          <div className="card text-sm text-muted">
            No hay turnos este día.{" "}
            {!ctx.isProfessionalOnly && (
              <Link href={`/turnos/nuevo?fecha=${day}${viewParam}`} className="link">Agendar un turno</Link>
            )}
          </div>
        ) : (
          <DayList
            rows={rows}
            returningIds={[...returning]}
            day={day}
            today={today}
            viewParam={viewParam}
            canRemind={canRemind}
            reminderTpl={reminderTpl}
            branchLabel={branchLabel}
            currency={ctx.org.currency}
            highlightId={ultimo ?? null}
            readOnly={ctx.isProfessionalOnly}
          />
        )}
      </section>
    </div>
  );
}
