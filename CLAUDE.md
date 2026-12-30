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
  Tiptap, read-excel-file / write-excel-file / @react-pdf/renderer, date-fns,
  sonner (toasts), react-router. Alias `@/` → `src/`.
- Backend: Supabase (Postgres + RLS, Auth, Realtime, Storage, Edge Functions
  en Deno, pg_cron + Vault). Correo y calendario vía Microsoft Graph.
- Hosting: Cloudflare (`wrangler.jsonc`, assets de `./dist` con fallback SPA;
  **no** usar `public/_redirects`). Cada push a `master` se despliega solo.
  Sitio: `sabana-de-trabajo.sergiodbaf2.workers.dev`.

```bash
npm run dev       # servidor de desarrollo
npm run build     # tsc -b + vite build  ← verificación principal (no hay tests)
npm run lint      # oxlint
npx tsc -b        # chequeo de tipos rápido sin build
```

- No hay suite de tests, ni formateador (no prettier/biome), ni Docker /
  `supabase start`. Verificar = `tsc -b` + `oxlint` limpios.
- En Windows, PowerShell puede bloquear `npm` por la política de ejecución:
  usar `npm.cmd …` o la terminal de Git Bash.
- Requiere `.env` con `VITE_SUPABASE_URL` y `VITE_SUPABASE_ANON_KEY`
  (nunca se commitea; `.gitignore` lo excluye).
- `BuildInfoBadge` (esquina inferior derecha) muestra commit y hora del build
  (`__APP_COMMIT__`, `__APP_BUILD_TIME__`, definidos en `vite.config.ts`):
  así se confirma que Cloudflare ya sirve el commit esperado (tarda ~1 min).

## Estructura

```
src/
  routes/router.tsx       rutas lazy (helper lazyPage) + RoleRoute por rol
  routes/HomeRedirect.tsx entrada según rol (homePathFor)
  lib/roles.ts            predicados de rol (espejo de funciones SQL)
  lib/navigation.ts       NAV_ITEMS / SETUP_ITEMS: fuente única del menú y del onboarding
  lib/supabaseClient.ts   cliente único de Supabase
  stores/                 sessionStore, activeMonthStore (mes activo persistido), onboardingStore
  types/database.types.ts tipos del esquema Supabase (actualizar a mano tras cada migración)
  components/ui/          primitivas shadcn
  components/shared/      AppShell, MonthSwitcher, ConfirmDialog, KpiCard, PageHeader,
                          EmptyState, NoActiveMonth, PersonMultiSelect, BuildInfoBadge…
  features/<módulo>/{api,hooks,components,lib,pages}
supabase/
  migrations/             esquema, RLS, triggers, vistas, RPCs (orden cronológico)
  functions/              Edge Functions (Deno)
  *.sql (raíz)            scripts manuales de una sola vez: cargues, diagnósticos, correcciones
docs/                     DOCUMENTACION, ARQUITECTURA, INSTALACION, MICROSOFT_365,
                          PLAN_BOT_TIEMPOS, POWER_AUTOMATE_RECORDATORIO, diagrams/
Experia-Design-System.md  sistema de diseño compartido con Experia
```

Módulos (`src/features/`): `grid` (Sábana, ruta `/distribucion`), `tasks`
(`/tareas`), `schedule` (Cronograma), `dashboard`, `projects` (proyectos,
subproyectos `project_lines`, fases, presupuesto/gastos/tarifas), `months`,
`snapshots` (fotos de un mes), `reports`, `history` (auditoría), `settings`
(usuarios, invitaciones, outbox, recordatorio de tiempos), `tickets` (mesa de
ayuda), `estratega` (Gobernanza: ejecución por gestor, pipeline Doble
Diamante, cronograma), `timelog` (registro diario público por token,
`/registro/:token`), `notifications`, `onboarding`, `comments`, `activities`,
`people`, `auth`.

Rutas y quién las ve (`router.tsx`):
- Todos los roles autenticados: `/tareas`, `/cronograma`, `/perfil`.
- `TICKET_ROLES` (admin, coordinador): `/tickets`.
- `GOBERNANZA_ROLES` (estratega, admin): `/gobernanza`.
- `TEAM_WIDE_ROLES` (admin, gestor, coordinador, analista): `/dashboard`,
  `/distribucion`, `/proyectos`, `/proyectos/:projectId`, `/reportes`.
- Solo administrador: `/meses`, `/historial`, `/configuracion`.
- Públicas: `/login`, `/forgot-password`, `/reset-password`, `/registro/:token`.

### Edge Functions

| Función | Qué hace |
|---|---|
| `invite-user` | Crea la cuenta (auth + profile) al invitar. Tiene **su propia lista de roles asignables**: cambiarla exige redesplegar. |
| `email-to-task` | Webhook de correo entrante → ticket de la mesa de ayuda. |
| `outbox-worker` | Envía `public.outbox` por Graph. Lo dispara pg_cron. |
| `daily-time-request` | Latido del recordatorio diario de tiempos (pg_cron cada 15 min); toda la lógica vive en la BD. |
| `graph-calendar-sync` | Cache de reuniones de Outlook (`calendar_events_cache`) para sugerir en el registro diario. |
| `time-log` | Backend del formulario público de registro por token. |

Secretos de las funciones: `SUPABASE_URL`, `SUPABASE_ANON_KEY`,
`SUPABASE_SERVICE_ROLE_KEY`, `GRAPH_TENANT_ID`, `GRAPH_CLIENT_ID`,
`GRAPH_CLIENT_SECRET`, `SUPPORT_FROM_EMAIL`, `ALLOWED_SENDER_DOMAIN`,
`INBOUND_WEBHOOK_SECRET`, `TIME_REQUEST_SECRET`, `APP_BASE_URL`. Los jobs de
pg_cron leen de Vault `functions_base_url` y `time_request_secret` (el cartero
se identifica con el secreto, no con la anon key). Puesta en marcha en
`docs/POWER_AUTOMATE_RECORDATORIO.md` y `docs/MICROSOFT_365.md`.

## Roles (5)

`administrador`, `gestor`, `coordinador`, `estratega`, `analista`. Ver
`src/lib/roles.ts` (cada predicado documenta su espejo SQL) y las listas
`TEAM_WIDE_ROLES`, `TICKET_ROLES`, `GOBERNANZA_ROLES`, `ASSIGNABLE_ROLES`.
- Admin: todo; único que administra meses, usuarios, historial, tarifas.
- Gestor: escribe horas dentro de meses abiertos; ve tareas de proyectos que gerencia.
- Coordinador: supervisa tableros y reparte los tickets de la mesa de ayuda.
  Ve los módulos de planeación pero **no** escribe horas ni toca meses.
- Estratega: solo Gobernanza (su entrada es `/gobernanza`, no `/dashboard`;
  por eso `homePathFor` es por rol, si no rebotaría en bucle).
- Analista: ve la planeación del equipo; solo gestiona sus propias tareas; no ve costos.

El rol `analista_tecnologia` se retiró en noviembre de 2026
(`*_quitar_analista_tecnologia.sql`): sigue en el enum de Postgres (no se
puede quitar un valor) pero un CHECK lo prohíbe, `is_analista_tecnologia()`
devuelve false y el frontend ya no lo conoce. No reintroducirlo.

Los roles se declaran en positivo: al agregar un rol hay que decidir
explícitamente qué módulos ve (router + `navigation.ts` + RLS + lista de
`invite-user`).

## Reglas de dominio clave

- **El mes es la unidad de trabajo.** `people`, `allocations`, `activities`,
  `tasks` son por mes. Los **proyectos son durables** (no por mes): un
  proyecto está en la sábana de un mes si tiene `allocations` en ese mes. Se
  quita de un mes sin eliminarlo. Renombrar un proyecto lo renombra en todos
  los meses; **archivarlo lo esconde también de los meses pasados** (no
  archivar para "sacarlo" de un mes).
- Duplicar un mes copia roster, líneas y horas, no tareas.
- Mes: `abierto → cerrado → archivado`; además `released_at` (liberación,
  manda correo): un mes en preparación no lo ven los analistas.
- `profiles` (cuentas) ≠ `people` (roster del mes); puente `people.profile_id`.
  `sync_person_from_profile`: activar/desactivar una cuenta marca a la persona
  activa/inactiva en **todos los meses abiertos**. No existe módulo `/personas`.
- Horas: `allocations.hours` (oficial) = suma de `activities` si las hay
  (trigger `sync_allocation_hours_from_activities`). Las horas de tareas
  (`estimated_hours`/`completed_hours`) **no** alteran la sábana.
- Cada fila de la grilla es proyecto + subproyecto (`project_lines`). Todo
  proyecto tiene al menos uno: `project_creates_default_line` lo crea con el
  nombre del proyecto y `project_line_blocks_last_delete` impide borrar el
  último. `allocation_line_matches_project` exige que la línea sea del
  proyecto. `allocations` es única por (mes, persona, proyecto, línea).
- Crear una actividad en la sábana genera su tarea (`activity_syncs_task`);
  al editarla sincroniza título, descripción, horas estimadas, fechas y fase.
  `tasks` tiene `project_id` y `phase_id`, pero no `line_id`.
- `allocation_implies_membership` agrega `project_members` al insertar (o al
  cambiar horas) una celda.
- Fases (`project_phases`, por proyecto): `activity_phase` = `descubrir`,
  `definir`, `desarrollar`, `producto`, `entregar` (Doble Diamante). Ya no hay
  trigger que las siembre: se crean las que se usan.
- Categoría de proyecto (`project_category`): `proyecto` | `institucional`.
- `project_managers.person_id` apunta a una `people` (de un mes concreto), no
  a un profile.
- Circuito de revisión: entregar/devolver van por RPC
  (`submit_task_for_review`, `return_task_for_rework`); un trigger
  (`tg_task_review_flow`) rechaza el cambio de estado directo. Entrega exige
  horas reales (`task_time_reports`), devolución exige motivo. El trigger solo
  actúa con `auth.uid()` no nulo (el SQL Editor no pasa por él).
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
   - Trampa: `index.css` tiene reglas globales **sin capa** (`*
     { scrollbar-width: thin }`, `::-webkit-scrollbar`) que ganan a las
     utilidades de Tailwind (que van en `@layer`). Para esconder una barra usar
     la clase propia `.scrollbar-none`, no `[scrollbar-width:none]`.
   - El tablero de Tareas (`TaskBoard.tsx`) usa columnas a altura completa y
     una barra horizontal espejo `sticky` (`useStickyHorizontalScroll`); el
     tablero en sí oculta su barra para que no salgan dos.
7. Comentarios largos que explican el **porqué** (estilo del repo). Commits en
   español, título como frase que describe el comportamiento resultante
   ("Un proyecto creado desde la sábana aparece en la sábana") y cuerpo que
   explica la causa y la decisión.
8. Scripts SQL de una sola vez (cargues, diagnósticos, correcciones de datos
   de un mes concreto) van en la raíz de `supabase/`, no en `migrations/`.
9. Git: se trabaja directo sobre `master` (origin en GitHub). Commit y push
   solo cuando el usuario lo pide; el push publica en producción.

## Documentación

`docs/DOCUMENTACION.md` (reglas de negocio, módulos, convenciones) y
`docs/ARQUITECTURA.md` (ERD, RLS, RPCs, triggers) están al día a noviembre de
2026. Ante una contradicción, mandan las migraciones más recientes y el
código; si cambias una regla de negocio, actualiza también esos documentos.

## Operación de datos

No hay acceso directo a la base de producción: **los scripts SQL los corre el
usuario a mano en el SQL Editor de Supabase** (que corre sin sesión, con
`auth.uid()` nulo). Por eso cada script debe:
- ir en una transacción (`begin; … commit;`) con un bloque `do $$` que
  **aborte con `raise exception`** ante cualquier cosa que no cuadre, con
  mensajes en español que digan qué hacer;
- tener guardas contra correrlo dos veces (p. ej. "el mes ya tiene horas");
- buscar por nombre exigiendo **exactamente una** coincidencia y, si falla,
  listar las parecidas para poder corregir (los nombres pueden haber cambiado
  desde la app: aceptar el nombre viejo o el nuevo cuando hay renombres);
- terminar con autoverificación (conteos, horas por persona contra la hoja) y
  `SELECT`s de resultado para que el usuario revise.

### Crear y cargar un mes

1. Si alguien **sale** del equipo: **cerrar primero el mes anterior** y luego
   desactivar su cuenta (Configuración › Usuarios). Con el mes anterior
   abierto, `sync_person_from_profile` la marcaría inactiva allí y sus horas
   desaparecerían de esa sábana.
2. Si alguien **entra**: invitarlo (Configuración › Usuarios › Invitar). La
   cuenta nace al invitar, sin esperar a que acepte, y entra a los meses
   abiertos.
3. Crear el mes **desde la app** (Meses › Nuevo mes): `seed_month_people`
   exige sesión de Administrador/Gestor, así que no se puede desde el SQL
   Editor. El equipo del mes se arma con las cuentas activas.
4. Cargar la sábana con un script `supabase/cargue_<mes>_<año>.sql`.
5. Revisar la sábana y liberar el mes desde la app (manda el correo).

### Cargues desde Excel (`supabase/cargue_*.sql`)

- Se generan leyendo el .xlsx con Python (scripts auxiliares en el scratchpad,
  no en el repo). Los .xlsx de origen (`Diciembre 2026.xlsx`,
  `Sabana Enero.xlsx`…) quedan **sin versionar** en la raíz a propósito.
- Cuadran horas por persona contra la fila de totales de la hoja; se detienen
  ante nombres ambiguos; terminan con verificación + COMMIT/ROLLBACK.
- Patrón: tablas temporales `_proyectos` (nombre, `old_name` si se renombra,
  `is_new`, categoría, patrón del gerente), `_personas` (prefijo del nombre →
  `people.id` del mes) y `_cargue` (proyecto, fase, persona, descripción,
  fecha, horas) → crea celdas (`allocations` en 0) + `activities` en la
  primera línea del proyecto; los triggers suman horas y crean las tarjetas.
  Los proyectos sin horas entran con celdas en 0 para que la fila exista.
- **Reglas que el usuario fijó para interpretar la hoja** (preguntar ante
  cualquier caso nuevo; "si tienes alguna duda dímela, no asumas nada"):
  - Desde enero 2027 se **reutilizan los proyectos existentes** con sus
    gerentes; solo se crean los nuevos (color `#3A5BA7` en el script de datos).
  - Una fecha entre paréntesis en el texto ("(13 enero)") pasa a
    `activity_date` y sale de la descripción; varias fechas en una celda →
    una actividad con la **última**.
  - Fase solo cuando la hoja la trae; si no, sin fase.
  - "Feedback X" no es un proyecto: es una actividad "Feedback" dentro de X.
  - Filas de 0 h no se crean como actividad.
  - Alias de personas en la hoja: Paola = Andrea Albornoz, Mafe = María
    Fernanda.
- Los productos GENIA son proyectos separados (GENIA Impulsa / Construye /
  Trasciende Saber 11°), no "Aprendizaje Digital"
  (`separar_genia_diciembre_2026.sql`). Para partir un proyecto en varios se
  mueven las líneas, `allocations`, fases, `tasks`/`activities`,
  `daily_time_logs`, `calendar_events_cache`, gerentes y miembros
  (ver `separar_genia_*` y `separar_uppie_en_3_proyectos.sql`).
