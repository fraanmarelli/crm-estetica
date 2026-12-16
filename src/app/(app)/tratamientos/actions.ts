"use server";

import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";
import { requireManagerContext } from "@/lib/context";
import type { ActionState } from "@/lib/types";

// Precio en formato es-AR («70.000» o «70.000,50»). Vacío = sin precio.
function parsePrice(v: FormDataEntryValue | null): number | null | "invalid" {
  const s = String(v ?? "").replace(/\$/g, "").replace(/\./g, "").replace(",", ".").trim();
  if (s === "") return null;
  const n = Number(s);
  return Number.isFinite(n) && n >= 0 ? Math.round(n * 100) / 100 : "invalid";
}

function done() {
  revalidatePath("/tratamientos");
  revalidatePath("/turnos/nuevo");
}

// Crear o editar un tratamiento. La base verifica el permiso (RLS): la marca, cualquiera; el franquiciado, solo
// los de su sede y si la marca le dio «Crear tratamientos y poner precios».
export async function saveTreatment(_prev: ActionState, formData: FormData): Promise<ActionState> {
  const ctx = await requireManagerContext();
  if (!ctx.canEditCatalog) return { error: "La marca no habilitó que esta sede cree tratamientos." };
  const values = Object.fromEntries([...formData.entries()].map(([k, v]) => [k, String(v)]));
  const id = String(formData.get("id") ?? "");
  const name = String(formData.get("name") ?? "").trim().slice(0, 80);
  const category = String(formData.get("category") ?? "").trim().slice(0, 60) || null;
  const supplyId = String(formData.get("supply_id") ?? "") || null;
  const unitLabel = String(formData.get("unit_label") ?? "").trim().slice(0, 30) || null;
  const price = parsePrice(formData.get("default_price"));
  if (!name) return { error: "Poné el nombre del tratamiento.", values };
  if (price === "invalid") return { error: "El precio no es un número válido.", values };

  const supabase = await createClient();
  const row = { name, category, supply_id: supplyId, unit_label: unitLabel, default_price: price };

  if (id) {
    const isActive = formData.get("is_active") === "on";
    const { data, error } = await supabase
      .from("treatments")
      .update({ ...row, is_active: isActive })
      .eq("id", id)
      .eq("organization_id", ctx.org.id)
      .select("id");
    if (error) {
      if (error.code === "23505") return { error: `Ya hay un tratamiento llamado «${name}».`, values };
      return { error: `No se pudo guardar: ${error.message}`, values };
    }
    if (!data?.length) return { error: "No podés editar ese tratamiento (es de la marca).", values };
    done();
    return { ok: isActive ? "Guardado." : "Guardado. Quedó pausado: no aparece al cargar un turno." };
  }

  // Nuevo: la marca elige si es para toda la red; el franquiciado, siempre para su sede
  const forNetwork = ctx.isNetwork && formData.get("scope") === "red";
  const { error } = await supabase.from("treatments").insert({
    ...row,
    organization_id: ctx.org.id,
    branch_id: forNetwork ? null : ctx.currentBranch.id,
    is_active: true,
    sort_order: 500,
  });
  if (error) {
    if (error.code === "23505") return { error: `Ya hay un tratamiento llamado «${name}».`, values };
    return { error: `No se pudo crear: ${error.message}`, values };
  }
  done();
  return { ok: `«${name}» creado${forNetwork ? " para toda la red" : ` para ${ctx.currentBranch.name}`}. Ya aparece al cargar un turno.` };
}

// Precio de esta sede para un tratamiento de la marca (vacío = el de la marca)
export async function saveBranchPrice(_prev: ActionState, formData: FormData): Promise<ActionState> {
  const ctx = await requireManagerContext();
  if (!ctx.canEditCatalog) return { error: "La marca no habilitó que esta sede ponga precios." };
  const treatmentId = String(formData.get("treatment_id") ?? "");
  const price = parsePrice(formData.get("price"));
  if (price === "invalid") return { error: "El precio no es un número válido." };
  const supabase = await createClient();
  const { error } =
    price === null
      ? await supabase.from("branch_treatment_prices").delete().eq("branch_id", ctx.currentBranch.id).eq("treatment_id", treatmentId)
      : await supabase.from("branch_treatment_prices").upsert({
          organization_id: ctx.org.id,
          branch_id: ctx.currentBranch.id,
          treatment_id: treatmentId,
          price,
          updated_at: new Date().toISOString(),
        });
  if (error) return { error: `No se pudo guardar: ${error.message}` };
  done();
  return { ok: price === null ? "Listo: usa el precio de la marca." : "Precio guardado." };
}
