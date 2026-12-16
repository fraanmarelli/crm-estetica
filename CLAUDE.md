# CLAUDE.md — reglas del proyecto

CRM multi-sucursal para clínicas de estética (primer cliente: red Dr Beauty, Argentina).
El dueño del proyecto no es desarrollador: explicá los pasos manuales (Supabase, Vercel) con claridad
y entregá archivos completos.

## Stack
- Next.js 16 (App Router, `src/`, server actions, `proxy.ts` en vez de middleware), React 19, Tailwind 4.
- Supabase: Postgres + Auth (email/contraseña) + Edge Functions (Deno) + pg_cron/pg_net + Vault.
- Deploy en Vercel. Zona horaria fija: America/Argentina/Buenos_Aires (-03:00, sin horario de verano).
- UI en español rioplatense (es-AR). Moneda ARS.

## Jugadores (usar estos nombres en la UI)
- **Marca** = dueño de la red (roles `network_owner`, `network_admin`). Ve todo, costos incluidos. Define el
  catálogo de tratamientos y los insumos con su costo para las franquicias. No paga.
- **Franquiciado** = dueño de una sucursal (`branch_admin`). Ve su sucursal: números, costos, marketing. Paga el abono.
- **Recepción / Profesional** = equipo de la sucursal. Operación diaria. Nunca ven costos ni márgenes.
- **Pacientes** = clientes de las clínicas. No entran al CRM.

## Modelo de datos (ver `supabase/migrations/`)
- `organizations` (red/cliente) → `branches` (sucursales) → `memberships` (usuario + rol + sucursal).
- Pacientes pertenecen a la organización; `home_branch_id` = sucursal de origen.
- `appointments` + `appointment_items` (un turno, varios tratamientos). `treatments.recall_days` define el recall.
- Precio de venta: lo carga recepción en cada ítem (promos/descuentos). Desde dic 2026 hay **precio sugerido** que
  se propone al elegir el tratamiento: `branch_treatment_prices` (el de la sede para un tratamiento de la marca) o
  `treatments.default_price`. Tratamientos propios de una sede: `treatments.branch_id` (null = de la red); cada sede
  ve los de la red y los suyos (RLS). Los crea/edita el franquiciado con el permiso `catalog` (Ajustes → Tratamientos).
- Costo: `supplies.unit_cost` (lo carga la marca) × `appointment_items.quantity`, congelado en
  `appointment_items.cost` por trigger. `cost` y `unit_cost` no tienen SELECT para `authenticated`: se leen con
  `branch_financials()` / `supply_list()` (marca y franquiciado). `integrations.secret` tampoco es legible.
- Cobro: `payment_accounts` (cuentas por sucursal, ARS o USD) y `appointment_payments` (partes del cobro).
  `appointments.amount_paid` (ARS) / `amount_usd` / `payment_method` los calcula un trigger desde las partes.
  Las partes en USD suman a `amount_paid` solo si tienen `exchange_rate`. La seña es una parte con
  `is_deposit = true` cargada con el turno agendado; al registrarlo realizado se cobra solo el resto.
- Comisión: `professionals.commission_pct` × `amount_paid` → `appointments.commission` (trigger), o manual con
  `set_commission()`. `commission_pct` y `commission` no son legibles por `authenticated`; se leen con
  `professional_list()` / `appointment_commission()` / `branch_financials()`. Ingreso neto = facturado − insumos − comisión.
- Guardar un turno = `save_appointment()` (security invoker, una sola transacción: todo o nada). Adentro se inserta
  como `scheduled`, después ítems y cobros, al final el estado y la comisión a mano, para que las integraciones
  reciban el turno completo una sola vez. Sacar de «atendido» un turno cobrado borra su cobro (queda la seña) y pide
  confirmación (`confirm_uncomplete`); desde la agenda (`setAppointmentStatus`) no se puede tocar un atendido.
- `appointment_event_payload()` incluye claves con los títulos de la planilla de Córdoba y una por cuenta de cobro.
- Promos: `promotions` (branch_id null = de la marca para toda la red; si no, de una sucursal) + `promotion_items`
  (uno = precio fijo, varios = combo). Al aplicarla en el turno el precio se reparte entre los ítems (editable) y
  cada ítem guarda `appointment_items.promotion_id` (columna «Promo» de la planilla). Crean/pausan: marca (red o
  sucursal) y franquiciado (la suya), con `can_manage_promotion()`.
- Facturación (monotributo): `account_holders` (titular, CUIT, `annual_limit` = tope de su categoría, `alert_pct`)
  por sucursal; `payment_accounts.holder_id` (sin titular = no suma, ej. efectivo). `holder_status()` da lo del mes
  y lo de los últimos 12 meses con `level` ok/warn/over; `billing_by_account()` lo de cada cuenta en un período.
  Solo franquiciado y marca; la agenda avisa con warn/over.
- Factura electrónica (ARCA, Factura C / Nota de Crédito C de monotributo): nada automático. Cada titular
  (`account_holders`) factura con su CUIT y su propio certificado: `arca_connections` (datos públicos, punto de venta
  Web Services, ambiente test/prod, `status` needs_cert/ready/error, `cert_expires_at`) + `arca_secrets` (clave privada,
  .csr, certificado y acceso de WSAA; solo service role). El CRM genera la clave y el .csr (`src/lib/arca/crypto.ts`), el
  titular lo sube en ARCA (prod: «Administración de Certificados Digitales» + «Administrador de Relaciones» → Facturación
  Electrónica; prueba: WSASS) y trae el .crt. `src/lib/arca/core.ts` (XML de WSAA/WSFEv1, validaciones, QR) es puro y
  tiene pruebas (`core.test.ts`); `arca.ts` (servidor) llama a ARCA con `https` (SECLEVEL=1, ARCA usa cifrado viejo).
  `invoices`: la escribe solo el servidor (`src/app/(app)/facturas/actions.ts`) después de verificar permisos: guarda
  «pending» con su número, pide el CAE y la completa; si se corta la red, `recoverInvoice` le pregunta a ARCA
  (FECompConsultar). Anular = Nota de Crédito C asociada (`cancels_invoice_id`). PDF con QR en `/facturas/[id]/pdf`.
  Facturan marca, franquiciado y recepción (`can_operate_branch`); conectan y anulan, franquiciado y marca.
  Lo facturado no cambia el control del monotributo (sigue siendo lo cobrado por cuenta).
- **Un turno cuenta en el día del turno** (`scheduled_at` en la hora de la organización), no en el día en que se
  marcó atendido: Ventas, Comisiones, Facturación, monotributo, Sucursales y el mail semanal usan la misma fecha.
- Verificación de transferencias MP: `mp_connections` (una cuenta de MP por `payment_accounts` y no repetida en la sucursal,
  con `mp_name`/`mp_email` para ver a quién quedó; si el navegador ya tenía otra cuenta de MP la conecta sin preguntar), OAuth solo lectura,
  rutas `/api/mp/connect` y `/api/mp/callback`) + `mp_connection_secrets` (tokens, solo service role).
  Un trigger en `appointment_payments` crea `transfer_checks` (clave turno+cuenta+monto+seña, sobrevive a la edición
  del turno); la función `mp-verify` (cron cada minuto) usa `match.ts` (monto exacto, DNI de la paciente vs CUIT,
  ventana ±72 h, una transferencia valida un solo cobro) y marca pending/verified/review/not_found. Solo el
  servidor escribe los chequeos. `cleanup_transfer_checks()` borra los de cobros que ya no existen.
  Los review/not_found de cualquier día van a «Pendientes» de Hoy hasta que el franquiciado/marca los marca
  «Ya lo revisé» (`dismiss_transfer_check()`, `dismissed_at`/`dismissed_by_name`); recepción los ve pero no los saca.
- `recall_queue` (vista) = último tratamiento realizado + recall_days, sin turno futuro, sin opt-out, con celular.
  Los días: `branch_recall_days` (lo que la sucursal cambió; `recall_days` null = sin recall ahí) o, si no hay fila,
  `treatments.recall_days` (catálogo de la marca). Mensaje: `branches.recall_message` → `organizations.settings.recall_message`
  → el de siempre. Se edita en Ajustes → Recall con `save_recall_settings()` (franquiciado y marca; recepción no).
  `branches.recall_from` (`set_recall_from()`): solo los que vencen desde esa fecha (para no mostrar el historial viejo).
- Ventas, Comisiones y Facturación: el franquiciado y su equipo ven hasta 90 días / 2 meses para atrás; la marca, todo.
  El control del monotributo sigue usando los últimos 12 meses.
- `loyalty_transactions` = libro mayor de millas (nunca se edita; se corrige con otro movimiento).
- Klaviyo oculto en la app desde nov 2026 (no se conectan cuentas nuevas; el handler sigue). El email marketing va a ser
  propio: handler de mail (Resend) en dispatch-events para recall y cumpleaños, con consentimiento.
- `event_outbox` + `integrations` = toda automatización saliente (tipos: `google_sheets`, `klaviyo`,
  `google_calendar`). Eventos: `appointment.saved` (cualquier cambio), `.completed`, `.updated` (cambio de un
  realizado), `.deleted`. `integration_refs` guarda el id externo (evento de Google) que devuelve el handler.
- `appointments.duration_minutes` define el largo del turno (calendario).
- Historia clínica: `clinical_notes` (varias por sesión, o sueltas sin turno; con `author_name`; no se editan; sucursal y
  paciente los pone un trigger desde el turno). La ven y escriben profesionales de la sucursal, franquiciado y marca
  (`can_view_clinical()`); recepción no. Se escriben desde la ficha («+ Nota»), no desde el cobro.
  `clinical_background` = antecedentes por paciente (alergias, medicación, condiciones, tratamientos previos),
  `can_view_clinical_patient()`. `patients.notes` = «Para tener en cuenta» (operativo, lo ve todo el equipo).
- Permisos de escritura: turnos, ítems, cobros y millas = `can_operate_branch()` (marca, franquiciado, recepción);
  pacientes = `can_edit_patients()`. Las profesionales solo ven (`ctx.isProfessionalOnly`, `ctx.professionalId`).
- Cambios para revisar: `change_alerts` (las crean triggers, no la app): cobro de un turno atendido editado por
  alguien que no es franquiciado/marca (antes/después agrupado por persona y turno en 3 min), turno atendido que
  pasa a otro estado, millas a mano. El franquiciado las ve en Números → Cambios y las marca como revisadas.
  `appointment_items.lot_code` (lote, en el cobro) + `lot_trace()` para buscar a quién se le aplicó un lote.
- Registro de pacientes: link fijo por sucursal `/registro/[branches.intake_token]` (público, sin sesión) que
  solo CREA pacientes (`patients.self_registered_at`). Recepción lo ve en `/pacientes/registro` (QR, link, se
  registraron hoy); el franquiciado lo cambia con `rotate_intake_token()`. El servidor valida el token y recién ahí
  usa `createAdminClient()`; tope de 10 registros por minuto por sucursal; si el celular o DNI ya existe no duplica
  ni modifica, y responde igual para no revelar quién es paciente.
- Ficha incompleta: carga rápida (nombre, celular, origen) para dar un turno sin tener a la paciente presente
  = `patients.consent_data_at is null`. Se completa en `/pacientes/[id]/completar`: a mano (el form pide el
  consentimiento) o con un link personal `/ficha/[patient_intakes.token]` (público, un uso, 7 días; el servidor
  valida el token y recién ahí usa `createAdminClient()`; solo completa campos, no borra). Agenda y cobro avisan.
- Equipo: `member_invites` (link personal `/invitacion/[token]`, 7 días, un uso; sin mail de Supabase: se manda
  por WhatsApp/mail desde el CRM). Al aceptar, el servidor valida el token y con service role crea el usuario
  (o suma el acceso si el mail ya tenía cuenta), la membresía y vincula `professionals.user_id`. `can_manage_role()`:
  marca invita marca/franquiciado/equipo; franquiciado, recepción y profesionales de su sucursal.
  `team_members()`, `branch_owners()`, `remove_membership()`. Sucursal nueva (marca, en /marca) arranca con cuentas
  de cobro genéricas por trigger (`seed_branch_accounts`).
- Contraseña olvidada: «Link para nueva contraseña» en Equipo (`createResetLink`: quien puede manejar ese rol genera
  con service role un link de recuperación con `generateLink`, sin mail) → `/auth/confirmar?token_hash=…&type=recovery`
  → `/nueva-contrasena`. `/recuperar` (por mail) depende del SMTP: el mail de Supabase sin SMTP propio solo llega a
  miembros del equipo de Supabase (2 por hora); para que llegue a todos, configurar SMTP propio (Resend).
- Leads de Meta (formularios instantáneos): `leads` (no son pacientes; status new/contacted/booked/lost;
  `prepare_lead()` normaliza el celular y vincula `patient_id` si ya existe). Pantalla en bloques: Sin contactar →
  «Escribirle» (`mark_lead_contacted()`: quién, cuándo, `contact_count`; «Deshacer» = `undo_lead_contacted()`) →
  Escritos · esperando respuesta (a los 2 días sin turno se marca para volver a escribir y avisa la agenda). `lead_pages` (página de Facebook por
  sucursal) + `lead_page_secrets` (token, solo service role). Webhook público `/api/meta/leads/webhook` (firma
  `X-Hub-Signature-256` con `META_APP_SECRET`) trae el lead con el token de la página. "Darle turno" crea la paciente
  desde la carga rápida con `lead_id` y lo marca booked. Al conectar se importan los últimos 30 días.
  Respaldo: `leads-sync` (cron cada 5 min) busca leads nuevos por página desde `lead_pages.last_synced_at`
  (Meta no entrega webhooks reales con la app sin publicar).
- Importar historial: `src/lib/sheet-import.ts` (lee el CSV en el navegador: tratamientos del texto libre → catálogo,
  «Control» y «Otro (de la planilla)» inactivos; cobro por columna de cuenta; ref estable por fila) →
  `importSheetChunk` (tandas de 250) → `import_sheet_rows()` (security definer, franquiciado/marca). Lo importado
  (`external_ref`) no se sincroniza, no da millas, no crea chequeos de MP, usa comisión e insumo de la planilla
  (`crm.import_cost`) y `completed_at` = día de la planilla. Las pacientes quedan con ficha incompleta y sin consentimiento.
  Córdoba importada el 19/11/2026 (3.790 visitas, 1.265 pacientes). Quedaron como «Otro (de la planilla)», con el texto
  original en `appointment_items.zone`, porque no se sabe qué son: «dermo 1-2/3-4/7-8/9-10», «peptona 1 a 5», «sexy lips»,
  «neauvia», «hydroxifill». Si algún día se aclara, reasignar con un update por `zone`. Celulares (solo 70) e insumos
  (vacíos desde dic 2025) faltan en la planilla: se completan cuando Córdoba use la app.
- Búsqueda de pacientes: `applyPatientSearch()` (cada palabra en nombre, apellido, celular o DNI) + `LiveSearch`
  (filtra mientras se escribe actualizando `?q=`).
- Marketing: `ad_connections` (una cuenta de Meta por sucursal), `ad_connection_secrets` (tokens, solo
  service role), `ad_insights_daily` (gasto/resultados por campaña y día), `marketing_summary()` cruza con pacientes.
- Historial de costos de insumos: `supply_cost_history` (triggers en `supplies` y `branch_supply_costs`; solo la marca
  lo lee). Se ve en Números → Insumos.
- Permisos del franquiciado por sede: `branches.franchisee_can` (`supply_costs`, `catalog`), los da la marca en la ventana del
  franquiciado. Costos de insumos de la sede: `branch_supply_costs` (no legible directo) + `branch_supply_list()` /
  `save_branch_supply_costs()`; `fill_item_cost()` usa el de la sede del turno y si no hay, `supplies.unit_cost`.
  En la app: `ctx.canEditBranchCosts`.
- Funciones por sede: `branches.disabled_features` (`ads`, `mp`, `promos`, `integrations`, `arca`; vacío = todo prendido),
  solo la marca la escribe (en Sucursales, ventana del franquiciado, `setBranchFeatures`). `branch_feature_on()`;
  la base deja de hacer lo apagado con triggers (leads, transfer_checks, event_outbox), `ad_connections_to_sync()`
  y `can_manage_promotion()`. En la app: `ctx.features`, `requireFeature()`, `branchFeatureOn()` en rutas con
  sucursal por parámetro, pestañas ocultas por `HiddenTabsProvider`. `franchisee_overview()` = info de la ventana.
- Tareas programadas (pg_cron): `dispatch-events` y `mp-verify` cada minuto, `leads-sync` cada 5 min, `meta-sync` diario.
  `weekly-report` (mail de los lunes) apagado desde nov 2026: volver a programarlo con 2+ sucursales y Resend.

## Pruebas
- `npm test`: plata en la app (`src/lib/money.test.ts`: montos es-AR, reparto de promos, cobro en pantalla) y
  el cruce de Mercado Pago. La lógica de plata del formulario vive en `src/lib/money.ts` y `src/lib/appointment-rows.ts`.
- `npm run test:db`: crea una base vacía, aplica todas las migraciones y corre `supabase/tests/*.test.sql`
  (`plata.test.sql`: cobros ARS/USD/seña, insumos, comisión, neto, monotributo, millas, avisos y quién ve qué).
- GitHub las corre en cada cambio (`.github/workflows/pruebas.yml`) y avisa por mail si fallan.
- Todo cambio en un cálculo de plata (trigger o función) lleva su caso en `plata.test.sql`.

## Reglas del producto
- **Ninguna función nueva se programa sin un lugar aprobado en `docs/MAPA.md`** (menú, pestaña, sección, qué va
  a la vista y qué plegado). Si un pedido no encaja en el mapa, avisar antes de programarlo y proponer dónde
  iría (o qué cambiar del mapa) para que se apruebe primero. Al terminar, actualizar el mapa (🆕 → ✅).
- Menú: máximo 5 ítems (6 para la marca); lo secundario va en pestañas (`SectionTabs`). Cada rol ve solo lo suyo.
- Funciona sin configurar; lo que se configura una vez va plegado. Los avisos van en «Pendientes» de Hoy.
- Seguir `docs/ESTILO.md` (movimiento, textos). Todo botón que envía a una acción del servidor es `SubmitButton`.

## Reglas que no se rompen
1. **Toda tabla nueva** lleva `organization_id`, y `branch_id` si es de una sucursal, con FK compuesta
   `(branch_id, organization_id) → branches(id, organization_id)`.
2. **Toda tabla nueva tiene RLS** usando los helpers: `is_org_member`, `has_network_access`,
   `can_access_branch`, `is_branch_admin`, `can_access_patient`. Nada de filtrar permisos solo en la UI.
3. **Migraciones:** nunca editar una ya aplicada. Archivo nuevo `supabase/migrations/AAAAMMDDHHMMSS_nombre.sql`.
   Probar antes en una base descartable.
4. **Automatizaciones:** no llamar APIs externas desde la app. Un trigger encola en `event_outbox`;
   `supabase/functions/dispatch-events` lo envía. Para un canal nuevo: nuevo `integrations.type` +
   handler en `HANDLERS` + (si hace falta) nuevo tipo de evento en el trigger y en `claim_outbox_events`.
5. **Escrituras** en server actions (`src/app/(app)/actions.ts`; partir por dominio cuando crezca),
   siempre validando del lado del servidor. Lecturas en Server Components.
6. **Datos de salud:** nunca loguear datos de pacientes. Respetar `consent_marketing_at` y
   `marketing_opt_out_at` en cualquier envío. Teléfonos se guardan normalizados (`normalize_phone`, 549...).
7. Funciones `security definer` siempre con `set search_path = public`; las internas, sin `execute` para
   `anon`/`authenticated`.
8. `createAdminClient()` (service role) solo en el servidor y solo después de verificar permisos en código.
   Los tokens de terceros nunca van al navegador ni a tablas legibles por usuarios.

## Próximos pasos previstos
- **Consentimiento informado** en la ficha de ingreso: cláusulas por tratamiento + firma digital (dibujada en
  pantalla), guardado con fecha, versión del texto y paciente. Pedido explícito del dueño del proyecto.
- **Fotos antes/después** en la historia clínica (Storage privado, achicadas antes de subir).
- **"Conectar con Google"** (OAuth) para Calendar y Sheets en vez de Apps Script: un botón, el CRM crea el
  calendario de la sucursal solo. Requiere proyecto en Google Cloud y verificación de la app por Google.
- **Exportar a Excel** los turnos/cobros por período, para sucursales que no necesitan sincronizar una planilla.
- **«Buscar CUIT» desde el DNI** en la factura: el CUIT de persona física es prefijo (20/27/23/24) + DNI + dígito
  verificador; se calculan los candidatos y se confirma cuál existe (y el nombre) en el padrón de ARCA
  (ws_sr_constancia_inscripcion) con el mismo certificado (hay que habilitar ese servicio también).
- Recordatorio previo al vencimiento del token de Meta (mail al franquiciado).
- Handler `whatsapp_cloud` en dispatch-events (recall automático con plantillas aprobadas por Meta).
- Página pública para que la paciente vea sus Beauty Millas.
- Tipos generados: `npx supabase gen types typescript --project-id <ref> > src/lib/database.types.ts`.
- Auditoría (nov 2026), para cuando se sumen sucursales (hoy solo Córdoba; turnos por WhatsApp con recepción, sin
  paquetes ni gift cards, sin superposición de boxes): Supabase Pro + mudar a São Paulo (una sola migración);
  registro de quién vio/cambió una ficha; aviso de errores en producción (las pruebas de plata ya están); confirmación de turnos
  por WhatsApp y reserva online opcional; ficha clínica (evolución, mapa facial con unidades, fotos antes/después);
  paquetes y gift cards; stock de insumos con alertas; agenda por box/equipo y lista de espera; encuesta y reseña
  en Google; reportes de ausencias, retención, ticket promedio, ocupación y valor por paciente; mail semanal (Resend).
