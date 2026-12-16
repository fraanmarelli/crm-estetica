import { NextResponse, type NextRequest } from "next/server";
import type { EmailOtpType } from "@supabase/supabase-js";
import { createClient } from "@/lib/supabase/server";

// Link para elegir una contraseña nueva (el de «Link para nueva contraseña» en Equipo o el del mail de Supabase).
// Acepta las dos formas de link:
// - ?token_hash=...&type=recovery (sirve aunque se abra en otro dispositivo)
// - ?code=... (el link de siempre de Supabase; solo en el mismo navegador donde se pidió)
//
// El link sirve una sola vez. WhatsApp (al armar la vista previa), los lectores de mail y Chrome (al precargar lo que
// se pega en la barra) abren los links solos, sin que la persona toque nada. Por eso abrirlo (GET) no lo usa: lleva a
// una pantalla con un botón, y recién el botón (POST) valida el link y deja la sesión iniciada.
const ALLOWED_NEXT = new Set(["/nueva-contrasena", "/"]);

export async function GET(request: NextRequest) {
  const target = new URL("/auth/confirmar/continuar", request.url);
  for (const key of ["token_hash", "type", "code", "next"]) {
    const v = request.nextUrl.searchParams.get(key);
    if (v) target.searchParams.set(key, v);
  }
  return NextResponse.redirect(target);
}

export async function POST(request: NextRequest) {
  const form = await request.formData();
  const get = (k: string) => {
    const v = form.get(k);
    return typeof v === "string" && v ? v : null;
  };
  const nextParam = get("next") ?? "";
  const next = ALLOWED_NEXT.has(nextParam) ? nextParam : "/nueva-contrasena";
  const supabase = await createClient();

  const tokenHash = get("token_hash");
  const type = get("type") as EmailOtpType | null;
  const code = get("code");

  let ok = false;
  if (tokenHash && type) {
    const { error } = await supabase.auth.verifyOtp({ token_hash: tokenHash, type });
    ok = !error;
  } else if (code) {
    const { error } = await supabase.auth.exchangeCodeForSession(code);
    ok = !error;
  }

  // 303: después de un POST, el navegador sigue con un GET
  if (!ok) return NextResponse.redirect(new URL("/recuperar?vencido=1", request.url), 303);
  return NextResponse.redirect(new URL(next, request.url), 303);
}
