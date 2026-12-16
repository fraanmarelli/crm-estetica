"use client";

import { useActionState, useState } from "react";
import { saveBranchSupplyCosts } from "./actions";
import { SubmitButton } from "@/components/submit-button";
import { groupThousands, moneyInputValue } from "@/lib/format";
import type { ActionState } from "@/lib/types";

export type BranchSupply = {
  id: string;
  name: string;
  unit: string;
  network_cost: number | null;
  branch_cost: number | null;
};

const money = (v: number) => v.toLocaleString("es-AR", { style: "currency", currency: "ARS", maximumFractionDigits: 0 });

// Costo de cada insumo en esta sede. Vacío = el de la marca (si la marca cargó uno).
export function BranchCostsForm({ supplies, branchName }: { supplies: BranchSupply[]; branchName: string }) {
  const [state, action] = useActionState<ActionState, FormData>(saveBranchSupplyCosts, null);
  const [values, setValues] = useState(() =>
    Object.fromEntries(supplies.map((s) => [s.id, moneyInputValue(s.branch_cost)])),
  );
  const rows = JSON.stringify(Object.entries(values).map(([id, cost]) => ({ id, cost })));
  const missing = supplies.filter((s) => !values[s.id]?.trim() && s.network_cost === null).length;

  return (
    <form action={action} className="space-y-3">
      <input type="hidden" name="rows" value={rows} />
      {missing > 0 && (
        <p className="text-sm text-warn">
          {missing} {missing === 1 ? "insumo" : "insumos"} sin costo: los turnos que los usen no van a calcular cuánto dejan.
        </p>
      )}
      <div className="card overflow-x-auto p-0">
        <table className="table">
          <thead>
            <tr>
              <th>Insumo</th>
              <th className="w-48">Costo en {branchName}</th>
              <th className="hidden sm:table-cell">De la marca</th>
            </tr>
          </thead>
          <tbody>
            {supplies.map((s) => (
              <tr key={s.id}>
                <td>
                  <span className="font-medium">{s.name}</span>
                  <span className="block text-xs text-muted">por {s.unit}</span>
                </td>
                <td>
                  <input
                    inputMode="numeric"
                    value={values[s.id]}
                    onChange={(e) => setValues((v) => ({ ...v, [s.id]: groupThousands(e.target.value) }))}
                    placeholder={s.network_cost !== null ? money(s.network_cost) : `$ por ${s.unit}`}
                    aria-label={`Costo de ${s.name} en ${branchName}`}
                    className="input num"
                  />
                </td>
                <td className="hidden text-sm text-muted sm:table-cell">
                  {s.network_cost !== null ? money(s.network_cost) : "Sin cargar"}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      {state?.error && <p className="alert-error">{state.error}</p>}
      {state?.ok && <p className="alert-ok">{state.ok}</p>}
      <div className="flex flex-wrap items-center justify-between gap-3">
        <p className="text-xs text-muted">Vacío = se usa el costo de la marca. Lo ya atendido no cambia.</p>
        <SubmitButton>Guardar costos</SubmitButton>
      </div>
    </form>
  );
}
