import Link from "next/link";
import { SubmitButton } from "@/components/submit-button";
import { createClient } from "@/lib/supabase/server";
import { SectionTabs } from "@/components/section-tabs";
import { requireManagerContext } from "@/lib/context";
import { fmtDate } from "@/lib/format";
import type { Supply } from "@/lib/types";
import { SupplyCostsForm } from "./supply-costs-form";
import { NewSupplyForm } from "./new-supply-form";
import { BranchCostsForm, type BranchSupply } from "./branch-costs-form";
import { setTreatmentSupply } from "./actions";

type TreatmentRow = { id: string; name: string; category: string | null; supply_id: string | null };

type LotRow = {
  appointment_id: string;
  scheduled_at: string;
  branch_name: string;
  patient_id: string;
  patient_name: string;
  patient_phone: string | null;
  treatment: string;
  professional_name: string | null;
  lot_code: string;
};

export default async function SuppliesPage({
  searchParams,
}: {
  searchParams: Promise<{ lote?: string; red?: string }>;
}) {
  const ctx = await requireManagerContext();
  const supabase = await createClient();
  const canEdit = ctx.isNetwork;
  const sp = await searchParams;
  const lot = (sp.lote ?? "").trim().slice(0, 60);
  const wholeNetwork = ctx.isNetwork && sp.red === "1";
  const { data: lotData, error: lotError } = lot
    ? await supabase.rpc("lot_trace", {
        p_org: ctx.org.id,
        p_branch: wholeNetwork ? null : ctx.currentBranch.id,
        p_lot: lot,
      })
    : { data: null, error: null };
  const lotRows = (lotData ?? []) as LotRow[];

  // La marca ve y edita el costo de la red; el franquiciado ve el de su sede (y lo carga si la marca lo habilitó)
  const [{ data: supplyData }, { data: treatmentData }] = await Promise.all([
    ctx.isNetwork
      ? supabase.rpc("supply_list", { p_org: ctx.org.id })
      : supabase.rpc("branch_supply_list", { p_branch: ctx.currentBranch.id }),
    supabase
      .from("treatments")
      .select("id, name, category, supply_id")
      .eq("organization_id", ctx.org.id)
      .eq("is_active", true)
      .is("branch_id", null)
      .order("sort_order"),
  ]);
  const supplies = ((supplyData ?? []) as Supply[]).filter((s) => s.is_active);

  // Historial de costos (solo la marca): cuánto sube cada insumo cada vez que se compra
  type HistRow = {
    id: string;
    supply_id: string;
    unit_cost: number | null;
    previous_cost: number | null;
    changed_at: string;
    branch: { name: string } | null;
  };
  const { data: histData } = ctx.isNetwork
    ? await supabase
        .from("supply_cost_history")
        .select("id, supply_id, unit_cost, previous_cost, changed_at, branch:branches(name)")
        .eq("organization_id", ctx.org.id)
        .order("changed_at", { ascending: false })
        .limit(400)
    : { data: null };
  const history = (histData ?? []) as unknown as HistRow[];
  const historyBySupply = supplies
    .map((s) => ({ s, rows: history.filter((h) => h.supply_id === s.id) }))
    .filter((x) => x.rows.length > 0);
  const branchEdit = !ctx.isNetwork && ctx.canEditBranchCosts;
  const treatments = (treatmentData ?? []) as TreatmentRow[];

  return (
    <div className="space-y-8">
      <SectionTabs section="numeros" />
      <div className="page-head">
        <div>
          <h1>Insumos</h1>
          <p className="page-sub">
            {canEdit
              ? "El costo de cada insumo para las franquicias. Con esto se calcula el margen de cada turno."
              : branchEdit
                ? `Lo que le cuesta cada insumo a ${ctx.currentBranch.name}. Con esto se calcula cuánto deja cada turno.`
                : "Lo que cuesta cada insumo para tu franquicia. Lo define la marca."}
          </p>
        </div>
      </div>

      {/* Trazabilidad (ANMAT): a qué pacientes se les aplicó un lote */}
      <section className="space-y-3" id="lote">
        <h2>Buscar lote</h2>
        <form className="card flex flex-wrap items-end gap-3" action="/insumos#lote">
          <div className="min-w-0 flex-1">
            <label className="label" htmlFor="lot-search">Código de lote</label>
            <input
              id="lot-search"
              name="lote"
              defaultValue={lot}
              placeholder="Ej. el de una alerta de ANMAT"
              autoComplete="off"
              className="input num uppercase"
            />
          </div>
          {ctx.isNetwork && (
            <label className="flex items-center gap-2 text-sm">
              <input type="checkbox" name="red" value="1" defaultChecked={wholeNetwork} />
              En toda la red
            </label>
          )}
          <button className="btn btn-primary">Buscar</button>
        </form>
        {lotError && <p className="alert-error">No se pudo buscar el lote: {lotError.message}</p>}
        {lot && !lotError && (
          <div className="card overflow-x-auto p-0">
            {lotRows.length === 0 ? (
              <p className="p-4 text-sm text-muted">
                Ningún tratamiento atendido con un lote que contenga «{lot.toUpperCase()}»
                {wholeNetwork ? " en la red" : ` en ${ctx.currentBranch.name}`}.
              </p>
            ) : (
              <table className="table">
                <thead>
                  <tr>
                    <th>Fecha</th>
                    <th>Paciente</th>
                    <th>Tratamiento</th>
                    <th>Lote</th>
                    {wholeNetwork && <th>Sucursal</th>}
                    <th>Profesional</th>
                  </tr>
                </thead>
                <tbody>
                  {lotRows.map((r) => (
                    <tr key={`${r.appointment_id}-${r.treatment}-${r.lot_code}`}>
                      <td className="whitespace-nowrap">{fmtDate(r.scheduled_at)}</td>
                      <td>
                        <Link href={`/pacientes/${r.patient_id}`} className="font-medium hover:text-brand">
                          {r.patient_name}
                        </Link>
                        {r.patient_phone && <span className="num block text-xs text-muted">+{r.patient_phone}</span>}
                      </td>
                      <td>{r.treatment}</td>
                      <td className="num">{r.lot_code}</td>
                      {wholeNetwork && <td className="text-muted">{r.branch_name}</td>}
                      <td className="text-muted">{r.professional_name ?? "—"}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            )}
          </div>
        )}
      </section>

      {branchEdit ? (
        <BranchCostsForm supplies={supplies as unknown as BranchSupply[]} branchName={ctx.currentBranch.name} />
      ) : (
        <SupplyCostsForm supplies={supplies} canEdit={canEdit} />
      )}

      <section className="space-y-3">
        <div>
          <h2>Qué insumo usa cada tratamiento</h2>
          <p className="text-sm text-muted">
            Recepción carga la cantidad usada en cada turno (por ejemplo, 50 unidades) y el costo se calcula solo.
          </p>
        </div>
        <div className="card overflow-x-auto p-0">
          <table className="table">
            <thead>
              <tr>
                <th>Tratamiento</th>
                <th>Insumo</th>
              </tr>
            </thead>
            <tbody>
              {treatments.map((t) => {
                const current = supplies.find((s) => s.id === t.supply_id);
                return (
                  <tr key={t.id}>
                    <td>
                      <span className="font-medium">{t.name}</span>
                      {t.category && <span className="block text-xs text-muted">{t.category}</span>}
                    </td>
                    <td>
                      {canEdit ? (
                        <form action={setTreatmentSupply} className="flex gap-2">
                          <input type="hidden" name="treatment_id" value={t.id} />
                          <select
                            name="supply_id"
                            defaultValue={t.supply_id ?? ""}
                            aria-label={`Insumo de ${t.name}`}
                            className="input"
                          >
                            <option value="">Sin insumo (no suma costo)</option>
                            {supplies.map((s) => (
                              <option key={s.id} value={s.id}>
                                {s.name}
                              </option>
                            ))}
                          </select>
                          <SubmitButton className="btn btn-sm" doneText="Guardado">Guardar</SubmitButton>
                        </form>
                      ) : (
                        <span className={current ? "" : "text-muted"}>{current?.name ?? "Sin insumo"}</span>
                      )}
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      </section>

      {ctx.isNetwork && (
        <section className="space-y-3">
          <div>
            <h2>Historial de costos</h2>
            <p className="text-sm text-muted">Cada vez que cambia el costo de un insumo (de la marca o de una sede), cuánto subió.</p>
          </div>
          {historyBySupply.length === 0 ? (
            <p className="card text-sm text-muted">Todavía no hay cambios. Aparecen acá desde el primer costo que se cargue.</p>
          ) : (
            <div className="space-y-2">
              {historyBySupply.map(({ s, rows }) => {
                const last = rows[0];
                return (
                  <details key={s.id} className="card">
                    <summary className="flex cursor-pointer flex-wrap items-center justify-between gap-2">
                      <span className="font-semibold">{s.name}</span>
                      <span className="text-sm text-muted">
                        {rows.length} {rows.length === 1 ? "cambio" : "cambios"} · último {fmtDate(last.changed_at)}
                      </span>
                    </summary>
                    <div className="mt-3 overflow-x-auto">
                      <table className="table">
                        <thead>
                          <tr>
                            <th>Fecha</th>
                            <th>De</th>
                            <th className="text-right">Costo por {s.unit}</th>
                            <th className="text-right">Cambio</th>
                          </tr>
                        </thead>
                        <tbody>
                          {rows.map((h) => {
                            const pct =
                              h.unit_cost != null && h.previous_cost != null && Number(h.previous_cost) > 0
                                ? ((Number(h.unit_cost) - Number(h.previous_cost)) / Number(h.previous_cost)) * 100
                                : null;
                            return (
                              <tr key={h.id}>
                                <td className="num whitespace-nowrap">{fmtDate(h.changed_at)}</td>
                                <td>{h.branch?.name ?? "Marca"}</td>
                                <td className="num text-right">
                                  {h.unit_cost != null ? (
                                    Number(h.unit_cost).toLocaleString("es-AR", { style: "currency", currency: "ARS", maximumFractionDigits: 0 })
                                  ) : (
                                    <span className="text-muted">Usa el de la marca</span>
                                  )}
                                </td>
                                <td className={`num text-right ${pct != null && pct > 0 ? "text-bad" : pct != null && pct < 0 ? "text-ok" : "text-muted"}`}>
                                  {pct == null ? "—" : `${pct > 0 ? "+" : ""}${pct.toLocaleString("es-AR", { maximumFractionDigits: 1 })}%`}
                                </td>
                              </tr>
                            );
                          })}
                        </tbody>
                      </table>
                    </div>
                  </details>
                );
              })}
            </div>
          )}
        </section>
      )}

      {canEdit && (
        <section className="card space-y-3">
          <h2>Agregar un insumo</h2>
          <NewSupplyForm />
        </section>
      )}
    </div>
  );
}
