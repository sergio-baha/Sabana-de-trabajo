# Arquitectura

Complementa a [`DOCUMENTACION.md`](DOCUMENTACION.md), que explica el porqué
de cada regla de negocio. Aquí: modelo de datos, permisos y piezas del
servidor.

## Decisión clave: qué es por mes y qué es durable

El **mes** es el periodo contra el que se reparten horas. Lo que pertenece a
un mes lleva `month_id`: el equipo (`people`), las celdas de horas
(`allocations`) y su desglose (`activities`), las tareas, las tarifas y los
snapshots. Así el histórico de cada mes queda congelado tal como se trabajó:
editar el equipo de diciembre nunca toca el de septiembre.

El **proyecto** es durable: una sola fila en `projects` que atraviesa los
meses, con sus subproyectos, fases, gerentes y miembros. Hasta agosto de 2026
los proyectos también se duplicaban por mes; `*_proyecto_durable.sql` los
unificó. Que un proyecto esté en la sábana de un mes es **derivado**: está si
tiene filas en `allocations` de ese mes.

## Modelo de datos (ERD)

Núcleo de planeación y ejecución. Quedan fuera del diagrama las tablas de
Gobernanza (`estratega_*`), del registro diario (`time_requests`,
`calendar_events_cache`) y de configuración (`settings`, `invitations`).

```mermaid
erDiagram
    profiles ||--o{ people : profile_id
    months ||--o{ people : month_id
    months ||--o{ allocations : month_id
    months ||--o{ tasks : month_id
    months ||--o{ month_snapshots : month_id
    months ||--o{ month_gestor_checks : month_id
    months }o--o| months : source_month_id

    projects ||--|{ project_lines : project_id
    projects ||--o{ project_phases : project_id
    projects ||--o{ project_managers : project_id
    projects ||--o{ project_members : project_id
    projects ||--o{ allocations : project_id
    projects ||--o{ tasks : project_id

    people ||--o{ allocations : person_id
    people ||--o{ project_managers : person_id
    people ||--o{ project_members : person_id
    people ||--o{ task_assignees : person_id
    people ||--o{ person_rates : person_id
    people ||--o{ daily_time_logs : person_id

    project_lines ||--o{ allocations : line_id
    allocations ||--o{ activities : allocation_id
    allocations ||--o{ comments : allocation_id
    project_phases ||--o{ activities : phase_id
    activities |o--o| tasks : task_id

    tasks ||--o{ task_assignees : task_id
    tasks ||--o{ task_comments : task_id
    tasks ||--o{ task_time_reports : task_id
    tasks }o--o| tasks : parent_task_id

    profiles {
        uuid id PK
        text email
        text full_name
        text job_title
        app_role role
        boolean is_active
    }
    months {
        uuid id PK
        text name
        month_status status
        smallint default_hours
        timestamptz released_at
        uuid source_month_id FK
    }
    people {
        uuid id PK
        uuid month_id FK
        uuid profile_id FK
        text name
        numeric available_hours
        person_status status
    }
    projects {
        uuid id PK
        text name
        text color
        project_status status
        project_category category
        numeric budget_amount
    }
    project_lines {
        uuid id PK
        uuid project_id FK
        text name
        int position
    }
    allocations {
        uuid id PK
        uuid month_id FK
        uuid person_id FK
        uuid project_id FK
        uuid line_id FK
        numeric hours
    }
    activities {
        uuid id PK
        uuid allocation_id FK
        uuid phase_id FK
        uuid task_id FK
        text description
        date activity_date
        numeric hours
    }
    tasks {
        uuid id PK
        uuid month_id FK
        uuid project_id FK
        text title
        task_status status
        numeric estimated_hours
        numeric completed_hours
        uuid current_reviewer_person_id
        int ticket_number
    }
```

Notas:

- `allocations` es la celda de la Sábana: (mes, persona, proyecto,
  subproyecto). `allocations.hours` es la suma de sus `activities` cuando las
  tiene (`sync_allocation_hours_from_activities`).
- Todo proyecto tiene al menos un `project_lines` (`project_creates_default_line`
  y `project_line_blocks_last_delete`).
- `project_managers` y `project_members` apuntan a una fila de `people`; como
  el proyecto es durable, la pertenencia se resuelve por la cuenta
  (`people.profile_id`), no por el mes.
- `daily_time_logs` y `task_time_reports` son horas **reales**; nunca
  escriben sobre `allocations`.
- `audit_logs.record_id` **no** es una foreign key a propósito — el historial
  debe sobrevivir al borrado de la fila original.

## Roles y RLS

Cinco roles en `app_role`: `administrador`, `gestor`, `coordinador`,
`estratega`, `analista`. (`analista_tecnologia` sigue en el enum porque
Postgres no permite quitar un valor, pero un CHECK en `profiles` e
`invitations` impide usarlo; ver `*_quitar_analista_tecnologia.sql`.)

La seguridad real vive en las políticas de `supabase/migrations/`. El
frontend (`RoleRoute`, `lib/roles.ts`) solo oculta acciones que el backend
rechazaría de todos modos. Las funciones auxiliares están listadas en
[`DOCUMENTACION.md` §8.2](DOCUMENTACION.md#82-dónde-vive-la-seguridad).

| Tabla | Lectura | Escritura |
|---|---|---|
| `profiles` | cualquier autenticado | propio perfil o admin; `role`/`is_active` solo admin (trigger `guard_profile_privileged_columns`) |
| `months` | autenticado; el Analista no ve meses sin liberar | **solo admin** — crear, editar, duplicar, cambiar de estado, liberar, eliminar. La casilla "planeación lista" del Gestor va por `set_gestor_check` |
| `people` | autenticado | `can_write_month()`; altas y bajas las hace el trigger `profile_syncs_person` |
| `projects` | autenticado | crear: gestor/admin o analista (desde el diálogo de tarea); editar: gestor/admin o su equipo; **eliminar: solo gestor/admin** |
| `project_lines`, `project_phases`, `project_managers`, `project_members` | autenticado | quien gestiona el proyecto (`can_manage_project`: gestor/admin o su equipo); los analistas pueden sumar miembros al crear tareas |
| `allocations`, `activities` | autenticado; el Analista solo con el mes liberado | `can_write_month()`. Excepción: insertar una celda con `hours = 0` lo puede cualquiera, para anclar un comentario |
| `tasks` | ver [DOCUMENTACION §6.2.4](DOCUMENTACION.md#624-quién-ve-qué-tarea); Coordinador y Administrador además todos los tickets | `can_write_month()`, `can_write_own_work()` del Analista sobre lo suyo, el revisor actual sobre lo que revisa, y Coordinador/Administrador sobre tickets. Entregar y devolver van por RPC |
| `task_assignees` | según la tarea | quien escribe la tarea; el Analista solo se asigna a sí mismo; tickets: Coordinador y Administrador |
| `comments`, `task_comments` | autenticado (según la tarea en `task_comments`) | insertar: cualquiera (autor = self); editar/borrar: autor o admin |
| `person_rates` | solo admin | solo admin |
| `daily_time_logs` | autenticado | solo vía `log_daily_time` (Edge Function `time-log`) |
| `settings` / `invitations` | `settings`: cualquiera / `invitations`: admin | solo admin |
| `estratega_*` | `sees_gobernanza()` | `sees_gobernanza()` |
| `audit_logs`, `month_snapshots`, `outbox`, `notifications` | admin (`notifications`: solo su destinatario, que puede marcarla leída o borrarla) | ninguna política de insert — escriben triggers y RPC `security definer` |

## RPCs (`security definer`)

- **`create_month_from_previous(source_month_id, new_name)`** — remapea IDs
  del equipo de forma atómica (tablas temporales) y copia equipo, tarifas y
  reparto de horas. No copia tareas, comentarios ni auditoría.
- **`seed_month_people(month_id)`** — arma el equipo de un mes vacío desde el
  mes más reciente más las cuentas activas. Lo dispara el alta de un mes sin
  origen; exige sesión de Administrador o Gestor, así que **un mes no se
  puede crear desde el SQL Editor** sin quedar vacío.
- **`create_month_snapshot`** / **`restore_month_snapshot`** — checkpoint
  jsonb de equipo, tarifas y celdas. Restaurar no borra filas: las celdas
  sobrantes quedan en 0.
- **`submit_task_for_review`** (tarea, horas, nota, revisor) /
  **`return_task_for_rework`** — el trigger `task_review_flow` rechaza el
  cambio de estado directo cuando falta el reporte o el motivo.
- **`log_daily_time`**, **`time_request_targets`**, **`time_request_due`**,
  **`resolve_ticket_target`** — usados por las Edge Functions con
  `service_role`.

## Triggers que conviene conocer

| Trigger | Qué hace |
|---|---|
| `audit_row_change` | Auditoría genérica: una fila por campo cambiado |
| `activity_syncs_task` / `activity_deletes_task` | Cada actividad genera y mantiene su tarea; borrarla borra la tarea solo si nadie la trabajó |
| `sync_allocation_hours_from_activities` | La celda = suma de sus actividades |
| `allocation_implies_membership` | Repartir horas > 0 suma a la persona al equipo del proyecto |
| `project_creates_default_line` | Todo proyecto nace con un subproyecto de su mismo nombre |
| `profile_syncs_person` | Activar/desactivar una cuenta la suma/da de baja en los meses abiertos |
| `month_seed_people` | Un mes nuevo sin origen arma su equipo |
| `month_seal_release`, `month_release_notifies_email` | Sella quién liberó el mes y encola el correo al equipo |
| `month_delete_guard` | Frena el borrado de un mes con tarjetas |
| `tasks_track_status_timestamps`, `task_review_flow` | Marcas de flujo y circuito de revisión |
| `ticket_avisa_soporte` | Un ticket nuevo notifica a Coordinadores y Administradores |

## Servidor fuera de Postgres

- **Edge Functions** (`supabase/functions/`, Deno): `invite-user`,
  `email-to-task`, `outbox-worker`, `daily-time-request`,
  `graph-calendar-sync`, `time-log`.
- **pg_cron** dispara `outbox-worker` cada minuto y `daily-time-request`
  cada 15 minutos; los secretos viven en Vault, no en el repositorio.
- **Microsoft Graph**: `Mail.Send` para todo el correo y `Calendars.Read`
  para sugerir reuniones (ver [`MICROSOFT_365.md`](MICROSOFT_365.md)).

## Frontend

```
src/
  routes/            ProtectedRoute, RoleRoute, router.tsx
  app/providers.tsx  QueryClientProvider, TooltipProvider, Toaster
  components/ui/     primitivas shadcn
  components/shared/ AppShell, MonthSwitcher, ConfirmDialog, NoActiveMonth
  stores/            sessionStore, activeMonthStore (persistido), onboardingStore
  lib/               roles.ts, navigation.ts, supabaseClient, theme
  features/<módulo>/
    api/      llamadas a Supabase
    hooks/    TanStack Query (queries + mutaciones optimistas)
    components/
    pages/
```

El **mes activo** vive en `activeMonthStore` (zustand + `persist` en
localStorage), no en la URL.

### Sábana (react-data-grid)

Las filas de `DistribucionPage` se derivan del cache de TanStack Query
(proyectos × subproyectos con celdas en el mes, más los agregados a mano en
la sesión), no de un estado local paralelo. Al confirmar una celda, la
mutación optimista actualiza el cache y la grilla recalcula
Total/Diferencia/estado en el siguiente render. Las filas se ordenan con los
proyectos activos primero y luego por nombre. Copiar/pegar multi-celda
(bloques TSV desde Excel) usa un handler propio.

### Tablero de tareas

`board_order` es `numeric`: soltar una tarjeta entre otras dos calcula el
punto medio, así que reordenar es un solo UPDATE. El arrastre usa la API
nativa de HTML5. `started_at`/`completed_at` los sella el servidor. La
columna en que se pinta una tarea en revisión depende de quién mira
(`awaitingMyReview`).

### Cronograma

No tiene tablas propias: el Gantt lee `tasks` y el calendario lee
`activities`. El eje temporal se deriva de los datos porque `months` guarda
un nombre y no un rango de fechas.

### Tema

Esta app comparte sistema de diseño con **Experia** (la otra plataforma de
CEINFES). La referencia completa está en
[`Experia-Design-System.md`](../Experia-Design-System.md), y `src/index.css`
implementa sus tokens con los nombres que consume shadcn: naranja `#EC671A`
como primario, morado `#5E4F9C` como acento, superficies `#F9FAFB`/`#FFFFFF`
en claro y `#15141D`/`#1C1B28` en oscuro, radios 8–24 px, sombras de dos
capas con tinte `#1A1A2E`, paleta de gráficas `--viz-1..8` y anillo de foco
naranja de doble contorno.

Dos reglas del sistema:

1. **Ningún hex en un componente.** Todo color que cambie con el tema va como
   `var(--token)`.
2. **Acentos planos.** Las variables `--gradient-*` existen por compatibilidad
   pero resuelven a color sólido.

Los colores de estado (`success`/`warning`/`danger`) son un set aparte de los
tonos de marca. El tema claro/oscuro se marca en `<html>` con la clase
`.dark` **y** el atributo `data-theme`, y se aplica antes del primer paint
con el script de `index.html`. La grilla mapea sus variables `--rdg-*` a las
mismas variables de tema.
