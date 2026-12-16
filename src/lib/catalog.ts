import { createClient } from "@/lib/supabase/server";
import { todayISO } from "@/lib/format";
import type { PaymentAccount, Professional, Promotion, Treatment } from "@/lib/types";

// Catálogo de la marca (con el insumo que usa cada tratamiento), profesionales, cuentas de cobro
// y promos vigentes (de la red y de la sucursal) para cargar un turno.
// branchPromos = false: la marca apagó «Promos propias» en la sede (solo se ofrecen las de la red)
export async function loadCatalog(orgId: string, branchId: string, branchPromos = true) {
  const supabase = await createClient();
  const today = todayISO();
  const [{ data: treatments }, { data: professionals }, { data: accounts }, { data: promotions }, { data: lots }, { data: prices }] =
    await Promise.all([
    supabase
      .from("treatments")
      .select("id, name, category, recall_days, unit_label, default_price, supply:supplies(name, unit)")
      .eq("organization_id", orgId)
      .eq("is_active", true)
      .or(`branch_id.is.null,branch_id.eq.${branchId}`)
      .order("sort_order")
      .order("name"),
    supabase
      .from("professionals")
      .select("id, full_name, branch_id")
      .eq("organization_id", orgId)
      .eq("is_active", true)
      .or(`branch_id.is.null,branch_id.eq.${branchId}`)
      .order("full_name"),
    supabase
      .from("payment_accounts")
      .select("id, name, currency")
      .eq("branch_id", branchId)
      .eq("is_active", true)
      .order("sort_order")
      .order("name"),
    supabase
      .from("promotions")
      .select("id, name, price, branch_id, valid_until, is_active, items:promotion_items(treatment_id, zone, sort_order)")
      .eq("organization_id", orgId)
      .eq("is_active", true)
      .or(branchPromos ? `branch_id.is.null,branch_id.eq.${branchId}` : "branch_id.is.null")
      .order("name"),
    // Últimos lotes usados en la sucursal: se propone el más reciente de cada tratamiento
    supabase
      .from("appointment_items")
      .select("treatment_id, lot_code, appointment:appointments!inner(branch_id)")
      .eq("appointment.branch_id", branchId)
      .not("lot_code", "is", null)
      .order("created_at", { ascending: false })
      .limit(300),
    // Precio de la sede para los tratamientos de la marca (Ajustes → Tratamientos)
    supabase.from("branch_treatment_prices").select("treatment_id, price").eq("branch_id", branchId),
  ]);
  const branchPrice = new Map(((prices ?? []) as { treatment_id: string; price: number }[]).map((p) => [p.treatment_id, Number(p.price)]));
  const lastLots: Record<string, string> = {};
  for (const l of (lots ?? []) as { treatment_id: string; lot_code: string }[]) {
    if (!lastLots[l.treatment_id]) lastLots[l.treatment_id] = l.lot_code;
  }
  return {
    // price = precio sugerido: el de la sede o, si no puso uno, el de la marca
    treatments: ((treatments ?? []) as unknown as (Treatment & { default_price: number | null })[]).map((t) => ({
      ...t,
      price: branchPrice.get(t.id) ?? (t.default_price != null ? Number(t.default_price) : null),
    })) as Treatment[],
    professionals: (professionals ?? []) as Professional[],
    accounts: (accounts ?? []) as PaymentAccount[],
    // Vigentes: sin vencimiento o que vencen hoy o después; un combo sin tratamientos no se ofrece
    promotions: ((promotions ?? []) as Promotion[]).filter(
      (p) => p.items.length > 0 && (!p.valid_until || p.valid_until >= today),
    ),
    lastLots,
  };
}
