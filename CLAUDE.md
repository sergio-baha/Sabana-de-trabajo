# CLAUDE.md

Guía para trabajar en este repositorio. Todo el proyecto (código, comentarios,
commits, UI, docs) está **en español**; mantenerlo así.

## Qué es

"Sábana de trabajo" / Distribución de Trabajo (CEINFES): reemplaza la sábana
de Excel con la que se repartían las horas del equipo por proyecto, mes a mes.
Alrededor de la grilla hay tablero de tareas con circuito de revisión,
cronograma, registro diario de horas reales, mesa de ayuda (tickets por
correo), gobernanza del portafolio, reportes, auditoría y avisos por correo.

## Stack y comandos

- Frontend: React 19 + TypeScript + Vite, Tailwind v4 + shadcn/ui (Radix),
  react-data-grid, TanStack Query, Zustand, react-hook-form + zod, Recharts,
  Tiptap, write-excel-file / @react-pdf/renderer. Alias `@/` → `src/`.
- Backend: Supabase (Postgres + RLS, Auth, Realtime, Storage, Edge Functions
  en Deno, pg_cron). Correo y calendario vía Microsoft Graph.
- Hosting: Cloudflare Pages (`wrangler.jsonc`, SPA fallback; **no** usar
  `public/_redirects`).

```bash
npm run dev       # servidor de desarrollo
npm run build     # tsc -b + vite build  ← verificación principal (no hay tests)
npm run lint      # oxlint
```

No hay suite de tests ni Docker/`supabase start`: las migraciones se escriben a
mano y se aplican con `supabase db push` (o pegándolas en el SQL Editor).
Requiere `.env` con `VITE_SUPABASE_URL` y `VITE_SUPABASE_ANON_KEY`.

## Estructura

```
src/
  routes/router.tsx       rutas lazy (helper lazyPage) + RoleRoute por rol
  lib/roles.ts            predicados de rol (espejo de funciones SQL)
  lib/navigation.ts       NAV_ITEMS / SETUP_ITEMS: fuente única del menú y del onboarding
  stores/                 sessionStore, activeMonthStore (mes activo persistido), onboardingStore
  types/database.types.ts tipos del esquema Supabase (actualizar a mano tras cada migración)
  components/ui/          primitivas shadcn
  components/shared/      AppShell, MonthSwitcher, ConfirmDialog, KpiCard…
  features/<módulo>/{api,hooks,components,lib,pages}
supabase/
  migrations/             esquema, RLS, triggers, vistas, RPCs (orden cronológico)
  functions/              Edge Functions (Deno)
  *.sql (raíz)            scripts manuales de una sola vez: diagnósticos, correcciones de datos
docs/                     DOCUMENTACION, ARQUITECTURA, INSTALACION, MICROSOFT_365, PLAN_BOT_TIEMPOS…
Experia-Design-System.md  sistema de diseño compartido con Experia
```

Módulos (`src/features/`): `grid` (Sábana, ruta `/distribucion`), `tasks`,
`schedule` (Cronograma), `dashboard`, `projects` (proyectos, subproyectos
`project_lines`, fases, presupuesto/gastos/tarifas), `months` (+ `snapshots`),
`reports`, `history` (auditoría), `settings` (usuarios, invitaciones, outbox,
recordatorio), `tickets` (mesa de ayuda), `estratega` (Gobernanza: ejecución
por gestor, pipeline Doble Diamante, cronograma), `timelog` (registro diario
público por token, `/registro/:token`), `notifications`, `onboarding`,
`comments`, `activities`, `people`, `auth`.

Edge Functions: `invite-user` (lista de roles asignables propia: cambiarla exige redesplegar), `email-to-task` (webhook inbound → ticket),
`outbox-worker` (envía `public.outbox` por Graph, lo dispara pg_cron),
`daily-time-request` (latido del recordatorio diario), `graph-calendar-sync`
(cache de reuniones de Outlook), `time-log` (formulario de registro por token).

## Roles (5)

`administrador`, `gestor`, `coordinador`, `estratega`, `analista`. Ver
`src/lib/roles.ts` (cada predicado documenta su espejo SQL) y las listas
`TEAM_WIDE_ROLES`, `TICKET_ROLES`, `GOBERNANZA_ROLES`.
- Admin: todo; único que administra meses, usuarios, historial, tarifas.
- Gestor: escribe dentro de meses abiertos; ve tareas de proyectos que gerencia.
- Coordinador: supervisa tableros y reparte los tickets de la mesa de ayuda; no toca horas ni meses.
- Estratega: solo Gobernanza.
- Analista: ve la planeación del equipo; solo gestiona sus propias tareas; no ve costos.

El rol `analista_tecnologia` se retiró en noviembre de 2026
(`*_quitar_analista_tecnologia.sql`): sigue en el enum de Postgres (no se
puede quitar un valor) pero un CHECK lo prohíbe, `is_analista_tecnologia()`
devuelve false y el frontend ya no lo conoce. No reintroducirlo.

Los roles se declaran en positivo: al agregar un rol hay que decidir
explícitamente qué módulos ve (router + `navigation.ts` + RLS).

## Reglas de dominio clave

- **El mes es la unidad de trabajo.** `people`, `allocations`, `activities`,
  `tasks` son por mes. Los **proyectos son durables** (no por mes) y se
  marcan/quitan de la sábana de cada mes. Duplicar un mes copia roster y
  horas, no tareas.
- Mes: `abierto → cerrado → archivado`; además `released_at` (liberación):
  un mes en preparación no lo ven los analistas.
- `profiles` (cuentas) ≠ `people` (roster del mes); puente `people.profile_id`.
  Activar/desactivar una cuenta sincroniza el roster de meses abiertos
  (trigger). No existe módulo `/personas`.
- Horas: `allocations.hours` (oficial) = suma de `activities` si las hay
  (trigger). Las horas de tareas (`estimated_hours`/`completed_hours`) **no**
  alteran la sábana. Cada fila de la grilla es proyecto + subproyecto
  (`project_lines`, todo proyecto tiene al menos uno, lo crea un trigger).
- Crear una actividad en la sábana genera su tarea (`activity_syncs_task`).
- Circuito de revisión: entregar/devolver van por RPC
  (`submit_task_for_review`, `return_task_for_rework`); un trigger rechaza el
  cambio de estado directo. Entrega exige horas reales (`task_time_reports`),
  devolución exige motivo.
- Correos: siempre encolar en `public.outbox`, nunca enviar desde un trigger.
- Auditoría genérica `audit_row_change()`; `audit_logs.record_id` no es FK a propósito.
- Borrar un mes borra sus tareas (cascade): operación más destructiva.

## Convenciones

1. **La seguridad vive en RLS**, no en la UI. `lib/roles.ts` y `RoleRoute`
   solo ocultan lo que el backend rechazaría. Todo cambio de permisos se hace
   primero en una migración, y luego se refleja el espejo en `roles.ts`.
2. **Cambio de esquema = migración nueva** en `supabase/migrations/` con
   nombre `YYYYMMDDHHMMSS_descripcion_en_espanol.sql`. Nunca editar una
   migración aplicada. Luego actualizar `src/types/database.types.ts`.
   Ojo con `create or replace function` al cambiar la firma: crea una
   sobrecarga; hay que `drop` la vieja.
3. Tabla nueva: `enable row level security`, `revoke all … from anon`,
   políticas explícitas, trigger de auditoría si importa el historial.
4. Capas por módulo: `api/` (Supabase puro, sin React, lanza `error`),
   `hooks/` (TanStack Query, `xxxKeys`, `toast` de sonner en éxito/error,
   mutaciones optimistas donde aplica), páginas nunca llaman a Supabase.
   Si un trigger crea/borra filas relacionadas, invalidar también esas queries.
5. Ruta nueva: `lazyPage` en `router.tsx` + entrada en `lib/navigation.ts`
   (con `description` y `tips` para el onboarding).
6. Estilos: tokens CSS de `src/index.css` (sistema Experia). **Ningún hex en
   componentes**; usar `var(--token)`. Marca (naranja `#EC671A` primario,
   morado acento) y estados (`success`/`warning`/`danger`) no se mezclan.
   Gráficas con `--viz-1..8`.
7. Comentarios largos que explican el **porqué** (estilo del repo). Commits en
   español, título como frase que describe el comportamiento resultante
   ("Un proyecto creado desde la sábana aparece en la sábana") y cuerpo que
   explica la causa y la decisión.
8. Scripts SQL de una sola vez (diagnósticos, correcciones de datos de un mes
   concreto) van en la raíz de `supabase/`, no en `migrations/`.

## Documentación

`docs/DOCUMENTACION.md` (reglas de negocio, módulos, convenciones) y
`docs/ARQUITECTURA.md` (ERD, RLS, RPCs, triggers) están al día a noviembre de
2026. Ante una contradicción, mandan las migraciones más recientes y el
código; si cambias una regla de negocio, actualiza también esos documentos.

## Operación de datos

- Un mes **no se puede crear desde el SQL Editor**: `seed_month_people` exige
  sesión de Administrador/Gestor. Se crea desde la app (Meses › Nuevo mes) y
  luego se cargan datos con un script.
- Las cargas de sábana desde Excel (`supabase/cargue_*.sql`) se generan
  leyendo el .xlsx con Python, cuadran horas por persona contra la hoja, se
  detienen ante nombres ambiguos y terminan con verificación + COMMIT/ROLLBACK.
