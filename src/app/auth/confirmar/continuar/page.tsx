import Link from "next/link";
import { SubmitButton } from "@/components/submit-button";

// Paso intermedio del link de contraseña: el link se usa recién al tocar el botón (ver ../route.ts).
export default async function ContinuePage({
  searchParams,
}: {
  searchParams: Promise<{ token_hash?: string; type?: string; code?: string; next?: string }>;
}) {
  const sp = await searchParams;
  const valid = Boolean((sp.token_hash && sp.type) || sp.code);

  return (
    <main className="flex min-h-screen flex-col items-center justify-center gap-4 p-4">
      <div className="card w-full max-w-sm space-y-4 p-6">
        {valid ? (
          <form action="/auth/confirmar" method="post" className="space-y-4">
            {sp.token_hash && <input type="hidden" name="token_hash" value={sp.token_hash} />}
            {sp.type && <input type="hidden" name="type" value={sp.type} />}
            {sp.code && <input type="hidden" name="code" value={sp.code} />}
            {sp.next && <input type="hidden" name="next" value={sp.next} />}
            <div>
              <h1>Nueva contraseña</h1>
              <p className="mt-1 text-sm text-muted">Tocá el botón para elegir tu contraseña nueva. El link sirve una sola vez.</p>
            </div>
            <SubmitButton className="btn btn-primary w-full" pendingText="Abriendo...">
              Elegir contraseña nueva
            </SubmitButton>
          </form>
        ) : (
          <>
            <h1>Link incompleto</h1>
            <p className="text-sm text-muted">Copiá el link entero o pedí uno nuevo.</p>
            <Link href="/recuperar" className="btn w-full">Pedir otro link</Link>
          </>
        )}
      </div>
    </main>
  );
}
