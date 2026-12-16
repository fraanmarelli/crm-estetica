import { cache } from "react";
import { cookies } from "next/headers";
import { redirect } from "next/navigation";
import { createClient } from "@/lib/supabase/server";
import type { Branch, Membership, Organization, Role } from "@/lib/types";

export const BRANCH_COOKIE = "crm_branch_id";
// «Ver como» (solo la marca): muestra la app como la ve otro rol, sin cambiar de usuario
export const VIEW_AS_COOKIE = "crm_view_as";
// «Mostrar lo que viene» (solo la marca, para mostrar el producto): las funciones planeadas aparecen en gris
export const ROADMAP_COOKIE = "crm_roadmap";
export type ViewAs = { role: "branch_admin" | "reception" | "professional"; professionalId: string | null };

import { FEATURE_KEYS, featuresFrom, type FeatureKey, type Features } from "@/lib/feature-labels";
export { FEATURE_KEYS, FEATURE_LABEL, featuresFrom, type FeatureKey, type Features } from "@/lib/feature-labels";

function parseViewAs(raw: string | undefined): ViewAs | null {
  if (!raw) return null;
  if (raw === "branch_admin" || raw === "reception") return { role: raw, professionalId: null };
  const m = /^professional:([0-9a-f-]{36})$/.exec(raw);
  return m ? { role: "professional", professionalId: m[1] } : null;
}

export type AppContext = {
  userId: string;
  email: string;
  org: Organization;
  memberships: Membership[];
  isNetwork: boolean;
  roles: Role[];
  branches: Branch[];
  currentBranch: Branch | null;
  // Marca o franquiciado de la sucursal activa: ve marketing y configura
  canManageCurrentBranch: boolean;
  // Marca, franquiciado o recepción: trabaja Contactar (leads y recall). Profesionales no.
  canContactCurrentBranch: boolean;
  // Profesional de la sucursal, franquiciado o marca: ve y escribe la historia clínica. Recepción no.
  canViewClinical: boolean;
  // Solo profesional en esta sucursal (no opera): ve sus turnos y la historia clínica, no cobra ni edita
  isProfessionalOnly: boolean;
  // Su ficha de profesional (o la elegida en «Ver como»)
  professionalId: string | null;
  // La marca está mirando la app como otro rol (los permisos de la pantalla son los de ese rol)
  viewAs: ViewAs | null;
  realIsNetwork: boolean;
  // La marca prendió «Mostrar lo que viene»
  showRoadmap: boolean;
  // Funciones prendidas en la sucursal activa (la marca las apaga por sede)
  features: Features;
  canEditBranchCosts: boolean;
  canEditCatalog: boolean;
};

export function canManageBranch(ctx: Pick<AppContext, "isNetwork" | "memberships">, branchId: string): boolean {
  return (
    ctx.isNetwork ||
    ctx.memberships.some((m) => m.branch_id === branchId && m.role === "branch_admin")
  );
}

// Se calcula una vez por request aunque lo pidan el layout y la página.
// Todo en una sola vuelta a la base: permisos + organización y sucursales en paralelo.
export const getContext = cache(async (): Promise<AppContext | null> => {
  const supabase = await createClient();
  const { data: auth } = await supabase.auth.getClaims();
  const claims = auth?.claims;
  if (!claims?.sub) redirect("/login");
  const userId = claims.sub;

  const [{ data: memberships }, { data: allBranches }, cookieStore] = await Promise.all([
    supabase
      .from("memberships")
      .select(
        "organization_id, branch_id, role, organization:organizations(id, name, slug, timezone, currency, loyalty_points_per_1000, settings)",
      )
      .eq("user_id", userId),
    // RLS devuelve solo las sucursales de las organizaciones del usuario
    supabase.from("branches").select("id, name, organization_id, disabled_features, franchisee_can").eq("is_active", true).order("name"),
    cookies(),
  ]);

  if (!memberships || memberships.length === 0) return null;

  // v1: una organización por usuario. Multi-organización = elegir org por cookie.
  const first = memberships[0] as unknown as Membership & { organization: Organization | null };
  const org = first.organization;
  if (!org) return null;

  const own = (memberships as unknown as Membership[])
    .filter((m) => m.organization_id === org.id)
    .map(({ organization_id, branch_id, role }) => ({ organization_id, branch_id, role }));
  const isNetwork = own.some((m) => m.role === "network_owner" || m.role === "network_admin");
  const allowed = new Set(own.map((m) => m.branch_id).filter(Boolean));

  const rawBranches = ((allBranches ?? []) as (Branch & { organization_id: string; disabled_features: string[] | null; franchisee_can?: string[] | null })[])
    .filter((b) => b.organization_id === org.id && (isNetwork || allowed.has(b.id)));
  const list = rawBranches.map(({ id, name }) => ({ id, name }));

  const wanted = cookieStore.get(BRANCH_COOKIE)?.value;
  const currentBranch = list.find((b) => b.id === wanted) ?? list[0] ?? null;

  // Solo la marca puede «ver como»: la app se arma como si tuviera ese rol en la sucursal elegida
  const viewAs = isNetwork && currentBranch ? parseViewAs(cookieStore.get(VIEW_AS_COOKIE)?.value) : null;
  const effective: Membership[] = viewAs
    ? [{ organization_id: org.id, branch_id: currentBranch!.id, role: viewAs.role }]
    : own;
  const effectiveNetwork = viewAs ? false : isNetwork;

  const canManageCurrentBranch = currentBranch
    ? canManageBranch({ isNetwork: effectiveNetwork, memberships: effective }, currentBranch.id)
    : false;

  const canContactCurrentBranch =
    canManageCurrentBranch ||
    (!!currentBranch && effective.some((m) => m.branch_id === currentBranch.id && m.role === "reception"));
  const isProfessionalOnly =
    !canContactCurrentBranch &&
    !!currentBranch &&
    effective.some((m) => m.branch_id === currentBranch.id && m.role === "professional");
  let professionalId: string | null = viewAs?.role === "professional" ? viewAs.professionalId : null;
  if (isProfessionalOnly && !viewAs) {
    const { data: pros } = await supabase
      .from("professionals")
      .select("id, branch_id")
      .eq("user_id", userId)
      .eq("is_active", true);
    professionalId =
      ((pros ?? []) as { id: string; branch_id: string | null }[]).find(
        (p) => !p.branch_id || p.branch_id === currentBranch!.id,
      )?.id ?? null;
  }

  return {
    userId,
    email: typeof claims.email === "string" ? claims.email : "",
    org,
    memberships: effective,
    isNetwork: effectiveNetwork,
    roles: effective.map((m) => m.role),
    branches: list,
    currentBranch,
    canManageCurrentBranch,
    canContactCurrentBranch,
    canViewClinical:
      canManageCurrentBranch ||
      (!!currentBranch && effective.some((m) => m.branch_id === currentBranch.id && m.role === "professional")),
    isProfessionalOnly,
    professionalId,
    viewAs,
    realIsNetwork: isNetwork,
    showRoadmap: isNetwork && cookieStore.get(ROADMAP_COOKIE)?.value === "1",
    features: featuresFrom(rawBranches.find((b) => b.id === currentBranch?.id)?.disabled_features),
    // Lo que la marca le permite al franquiciado de esta sede (la marca puede todo)
    canEditCatalog:
      canManageCurrentBranch &&
      (effectiveNetwork || (rawBranches.find((b) => b.id === currentBranch?.id)?.franchisee_can ?? []).includes("catalog")),
    canEditBranchCosts:
      canManageCurrentBranch &&
      (effectiveNetwork || (rawBranches.find((b) => b.id === currentBranch?.id)?.franchisee_can ?? []).includes("supply_costs")),
  };
});

// Para páginas que necesitan sí o sí una sucursal elegida.
export async function requireBranchContext(): Promise<AppContext & { currentBranch: Branch }> {
  const ctx = await getContext();
  if (!ctx) redirect("/");
  if (!ctx.currentBranch) redirect("/");
  return ctx as AppContext & { currentBranch: Branch };
}

export async function requireManagerContext(): Promise<AppContext & { currentBranch: Branch }> {
  const ctx = await requireBranchContext();
  if (!ctx.canManageCurrentBranch) redirect("/");
  return ctx;
}

// Contactar (leads y recall): marca, franquiciado y recepción
export async function requireContactContext(): Promise<AppContext & { currentBranch: Branch }> {
  const ctx = await requireBranchContext();
  if (!ctx.canContactCurrentBranch) redirect("/");
  return ctx;
}

// ¿Está prendida la función en esa sucursal? (para rutas que reciben la sucursal por parámetro)
export async function branchFeatureOn(branchId: string, key: FeatureKey): Promise<boolean> {
  const supabase = await createClient();
  const { data } = await supabase.rpc("branch_feature_on", { p_branch: branchId, p_key: key });
  return data !== false;
}

// Pantallas de una función que la marca puede apagar por sede: apagada, se vuelve a Hoy
export async function requireFeature(key: FeatureKey): Promise<AppContext & { currentBranch: Branch }> {
  const ctx = await requireBranchContext();
  if (!ctx.features[key]) redirect("/");
  return ctx;
}

export async function requireNetworkContext(): Promise<AppContext> {
  const ctx = await getContext();
  if (!ctx || !ctx.isNetwork) redirect("/");
  return ctx;
}
