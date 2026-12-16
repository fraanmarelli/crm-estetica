"use client";

import { useActionState, useEffect, useRef } from "react";
import { saveBranchPrice, saveTreatment } from "./actions";
import { SubmitButton } from "@/components/submit-button";
import { groupThousands, moneyInputValue } from "@/lib/format";
import type { ActionState } from "@/lib/types";

export type SupplyOption = { id: string; name: string; unit: string };
export type TreatmentRow = {
  id: string;
  name: string;
  category: string | null;
  supply_id: string | null;
  unit_label: string | null;
  default_price: number | null;
  is_active: boolean;
  branch_id: string | null;
};

// Formulario de un tratamiento (nuevo o existente)
export function TreatmentForm({
  t,
  supplies,
  categories,
  scopeChoice,
  branchName,
}: {
  t?: TreatmentRow;
  supplies: SupplyOption[];
  categories: string[];
  scopeChoice: boolean; // la marca elige «toda la red» o «solo esta sede»
  branchName: string;
}) {
  const [state, action] = useActionState<ActionState, FormData>(saveTreatment, null);
  const formRef = useRef<HTMLFormElement>(null);
  const v = state?.values;
  useEffect(() => {
    if (state?.ok && !t) formRef.current?.reset();
  }, [state, t]);
  const key = t?.id ?? "nuevo";

  return (
    <form ref={formRef} action={action} className="space-y-3">
      {t && <input type="hidden" name="id" value={t.id} />}
      <div className="grid gap-3 sm:grid-cols-2">
        <div className="space-y-1.5">
          <label className="label" htmlFor={`name-${key}`}>Nombre</label>
          <input id={`name-${key}`} name="name" defaultValue={v?.name ?? t?.name ?? ""} required maxLength={80} className="input" />
        </div>
        <div className="space-y-1.5">
          <label className="label" htmlFor={`cat-${key}`}>Categoría</label>
          <input
            id={`cat-${key}`}
            name="category"
            list="treatment-categories"
            defaultValue={v?.category ?? t?.category ?? ""}
            placeholder="Ej. Inyectables"
            className="input"
          />
        </div>
        <div className="space-y-1.5">
          <label className="label" htmlFor={`sup-${key}`}>Insumo que usa</label>
          <select id={`sup-${key}`} name="supply_id" defaultValue={v?.supply_id ?? t?.supply_id ?? ""} className="input">
            <option value="">Ninguno (no suma costo)</option>
            {supplies.map((s) => (
              <option key={s.id} value={s.id}>
                {s.name} (por {s.unit})
              </option>
            ))}
          </select>
        </div>
        <div className="space-y-1.5">
          <label className="label" htmlFor={`unit-${key}`}>Se cuenta en</label>
          <input
            id={`unit-${key}`}
            name="unit_label"
            defaultValue={v?.unit_label ?? t?.unit_label ?? ""}
            placeholder="Ej. unidades, ml, jeringas, sesión"
            className="input"
          />
        </div>
        <div className="space-y-1.5">
          <label className="label" htmlFor={`price-${key}`}>Precio sugerido</label>
          <PriceInput id={`price-${key}`} name="default_price" initial={v?.default_price ?? moneyInputValue(t?.default_price)} />
          <p className="text-xs text-muted">Se propone al cargar el turno; recepción lo puede cambiar.</p>
        </div>
        {scopeChoice && !t && (
          <div className="space-y-1.5">
            <label className="label" htmlFor="scope">Para</label>
            <select id="scope" name="scope" defaultValue={v?.scope ?? "red"} className="input">
              <option value="red">Toda la red</option>
              <option value="sede">Solo {branchName}</option>
            </select>
          </div>
        )}
        {t && (
          <label className="flex items-center gap-2 self-end pb-2.5 text-sm">
            <input type="checkbox" name="is_active" defaultChecked={t.is_active} />
            Activo (aparece al cargar un turno)
          </label>
        )}
      </div>
      <datalist id="treatment-categories">
        {categories.map((c) => (
          <option key={c} value={c} />
        ))}
      </datalist>
      {state?.error && <p className="alert-error">{state.error}</p>}
      {state?.ok && <p className="alert-ok">{state.ok}</p>}
      <SubmitButton pendingText="Guardando...">{t ? "Guardar" : "Crear tratamiento"}</SubmitButton>
    </form>
  );
}

// Precio de la sede para un tratamiento de la marca
export function BranchPriceForm({
  treatmentId,
  price,
  networkPrice,
}: {
  treatmentId: string;
  price: number | null;
  networkPrice: number | null;
}) {
  const [state, action] = useActionState<ActionState, FormData>(saveBranchPrice, null);
  return (
    <form action={action} className="flex flex-wrap items-start gap-2">
      <input type="hidden" name="treatment_id" value={treatmentId} />
      <div className="w-36">
        <PriceInput
          name="price"
          initial={moneyInputValue(price)}
          placeholder={networkPrice != null ? `$ ${moneyInputValue(networkPrice)}` : "$"}
          ariaLabel="Precio en esta sede"
        />
      </div>
      <SubmitButton className="btn btn-sm" pendingText="..." doneText="Guardado">
        Guardar
      </SubmitButton>
      {state?.error && <p className="w-full text-xs text-bad">{state.error}</p>}
    </form>
  );
}

function PriceInput({
  id,
  name,
  initial,
  placeholder = "$",
  ariaLabel,
}: {
  id?: string;
  name: string;
  initial: string;
  placeholder?: string;
  ariaLabel?: string;
}) {
  return (
    <input
      id={id}
      name={name}
      defaultValue={initial}
      inputMode="decimal"
      placeholder={placeholder}
      aria-label={ariaLabel}
      onInput={(e) => {
        const el = e.currentTarget;
        el.value = groupThousands(el.value);
      }}
      className="input num"
    />
  );
}
