import { createClient } from "@/lib/supabase/server";
import { SectionTabs } from "@/components/section-tabs";
import { requireManagerContext } from "@/lib/context";
import { fmtMoney } from "@/lib/format";
import { BranchPriceForm, TreatmentForm, type SupplyOption, type TreatmentRow } from "./forms";

// Ajustes → Tratamientos: el catálogo que se ofrece al cargar un turno en esta sede.
// Los de la marca (para toda la red) y los propios de la sede. El precio sugerido se propone en el turno.
export default async function TreatmentsPage() {
  const ctx = await requireManagerContext();
  const supabase = await createClient();
  const branch = ctx.currentBranch;

  const [{ data: tData }, { data: sData }, { data: pData }] = await Promise.all([
    supabase
      .from("treatments")
      .select("id, name, category, supply_id, unit_label, default_price, is_active, branch_id")
      .eq("organization_id", ctx.org.id)
      .or(`branch_id.is.null,branch_id.eq.${branch.id}`)
      .order("category", { nullsFirst: false })
      .order("name"),
    supabase.from("supplies").select("id, name, unit").eq("organization_id", ctx.org.id).eq("is_active", true).order("name"),
    supabase.from("branch_treatment_prices").select("treatment_id, price").eq("branch_id", branch.id),
  ]);
  // Los que creó la importación de la planilla («Control», «Otro») no se muestran: no se ofrecen en el turno
  const treatments = ((tData ?? []) as TreatmentRow[]).filter((t) => t.category !== "De la planilla");
  const supplies = (sData ?? []) as SupplyOption[];
  const branchPrice = new Map(((pData ?? []) as { treatment_id: string; price: number }[]).map((p) => [p.treatment_id, Number(p.price)]));
  const supplyName = new Map(supplies.map((s) => [s.id, s.name]));
  const categories = [...new Set(treatments.map((t) => t.category).filter(Boolean) as string[])];
  const active = treatments.filter((t) => t.is_active);
  const paused = treatments.filter((t) => !t.is_active);
  const canEdit = ctx.canEditCatalog;

  function Row({ t }: { t: TreatmentRow }) {
    const own = t.branch_id !== null;
    const editable = canEdit && (own || ctx.isNetwork);
    const local = branchPrice.get(t.id) ?? null;
    const shown = own ? t.default_price : (local ?? t.default_price);
    return (
      <li className="py-3">
        <div className="flex flex-wrap items-start justify-between gap-x-4 gap-y-2">
          <div className="min-w-0">
            <p className="font-semibold">
              {t.name}{" "}
              <span className={`badge ${own ? "badge-gray" : "badge-gold"} align-middle`}>{own ? branch.name : "Marca"}</span>
            </p>
            <p className="text-sm text-muted">
              {[t.category, t.supply_id ? `usa ${supplyName.get(t.supply_id) ?? "insumo"}` : "sin insumo", t.unit_label && `en ${t.unit_label}`]
                .filter(Boolean)
                .join(" · ")}
            </p>
          </div>
          <div className="text-right">
            <p className="num font-semibold">{shown != null ? fmtMoney(shown) : <span className="text-muted">Sin precio</span>}</p>
            {!own && local != null && t.default_price != null && (
              <p className="text-xs text-muted">La marca sugiere {fmtMoney(t.default_price)}</p>
            )}
          </div>
        </div>
        {canEdit && !own && (
          <div className="mt-2 flex flex-wrap items-center gap-2 text-sm">
            <span className="text-muted">Precio en {branch.name}:</span>
            <BranchPriceForm treatmentId={t.id} price={local} networkPrice={t.default_price} />
          </div>
        )}
        {editable && (
          <details className="mt-2">
            <summary className="cursor-pointer text-sm text-muted hover:text-ink">
              {own ? "Editar" : "Editar el tratamiento de la marca (toda la red)"}
            </summary>
            <div className="mt-3 rounded-xl border border-line p-4">
              <TreatmentForm t={t} supplies={supplies} categories={categories} scopeChoice={false} branchName={branch.name} />
            </div>
          </details>
        )}
      </li>
    );
  }

  return (
    <div className="space-y-6">
      <SectionTabs section="ajustes" />
      <div className="page-head">
        <div>
          <h1>Tratamientos</h1>
          <p className="page-sub">
            Lo que se ofrece al cargar un turno en {branch.name}. Los de la marca están en todas las sedes; los propios, solo acá.
            Las promos y combos van en la pestaña Promos.
          </p>
        </div>
      </div>

      {canEdit ? (
        <details className="card fold">
          <summary className="fold-summary">
            <div className="min-w-0">
              <h2>Nuevo tratamiento</h2>
              <p className="text-sm text-muted">
                {ctx.isNetwork ? "Para toda la red o solo para esta sede" : `Solo para ${branch.name}`}
              </p>
            </div>
          </summary>
          <div className="mt-4">
            <TreatmentForm supplies={supplies} categories={categories} scopeChoice={ctx.isNetwork} branchName={branch.name} />
          </div>
        </details>
      ) : (
        <p className="rounded-xl bg-subtle px-4 py-3 text-sm text-muted">
          Los tratamientos y sus precios los define la marca. Si necesitás uno nuevo, pedíselo.
        </p>
      )}

      <section className="card">
        <ul className="divide-y divide-line">
          {active.map((t) => (
            <Row key={t.id} t={t} />
          ))}
        </ul>
        {active.length === 0 && <p className="text-sm text-muted">Todavía no hay tratamientos.</p>}
      </section>

      {paused.length > 0 && (
        <details className="card">
          <summary className="cursor-pointer font-semibold">Pausados ({paused.length})</summary>
          <ul className="mt-2 divide-y divide-line">
            {paused.map((t) => (
              <Row key={t.id} t={t} />
            ))}
          </ul>
        </details>
      )}
    </div>
  );
}
