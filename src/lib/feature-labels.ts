// Funciones que la marca puede apagar por sede (branches.disabled_features; ver docs/MAPA.md → Sucursales)
export const FEATURE_KEYS = ["ads", "mp", "promos", "integrations", "arca"] as const;
export type FeatureKey = (typeof FEATURE_KEYS)[number];
export type Features = Record<FeatureKey, boolean>;
export const FEATURE_LABEL: Record<FeatureKey, { title: string; detail: string }> = {
  ads: { title: "Anuncios y leads", detail: "Números → Anuncios, Contactar → Leads y la conexión con Facebook" },
  mp: { title: "Verificar transferencias de Mercado Pago", detail: "Chequeo de cada cobro y el aviso de las que no llegaron" },
  promos: { title: "Promos propias", detail: "Que la sede cree sus promos. Las de la red siguen apareciendo" },
  integrations: { title: "Planilla y calendario", detail: "Envíos automáticos a Google Sheets y Google Calendar" },
  arca: { title: "Factura electrónica (ARCA)", detail: "Conectar ARCA, «Facturar» en el turno y «Nueva factura»" },
};

// Permisos que la marca le da al franquiciado de una sede (branches.franchisee_can)
export const FRANCHISEE_KEYS = ["supply_costs", "catalog"] as const;
export type FranchiseeKey = (typeof FRANCHISEE_KEYS)[number];
export const FRANCHISEE_LABEL: Record<FranchiseeKey, { title: string; detail: string }> = {
  supply_costs: {
    title: "Cargar el costo de sus insumos",
    detail: "El franquiciado pone lo que le cuesta cada insumo en su sede (no cambia el de la marca ni el de otras sedes)",
  },
  catalog: {
    title: "Crear tratamientos y poner precios",
    detail: "Tratamientos propios de la sede y el precio sugerido de cada uno (las promos y combos ya los crea)",
  },
};
export function featuresFrom(disabled: string[] | null | undefined): Features {
  const off = new Set(disabled ?? []);
  return Object.fromEntries(FEATURE_KEYS.map((k) => [k, !off.has(k)])) as Features;
}
