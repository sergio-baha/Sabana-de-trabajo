-- El rol Analista de Tecnología sale de la plataforma.
--
-- La única cuenta que lo tenía era la de Deicy, que tampoco sigue: se pasa a
-- Analista y se desactiva en el mismo acto. Desactivar (y no borrar) es a
-- propósito: `profile_syncs_person` la marca `inactivo` en los meses abiertos
-- y su historial —tareas, horas, auditoría— se conserva. Borrar la cuenta se
-- llevaría en cascada sus tareas asignadas.
--
-- POR QUÉ EL VALOR SIGUE EN EL ENUM: Postgres no sabe quitarle un valor a un
-- enum. La única forma es recrear el tipo `app_role` y migrar cada columna,
-- función y política que lo usa — una cirugía grande para un valor que basta
-- con prohibir. Se prohíbe con un CHECK en `profiles` e `invitations`, y el
-- frontend deja de conocerlo (`database.types.ts`).
--
-- POR QUÉ `is_analista_tecnologia()` SIGUE EXISTIENDO: la llaman una docena de
-- políticas RLS (people, allocations, activities, comments, task_assignees,
-- daily_time_logs, time_requests…) como una rama más de un OR. Ahora devuelve
-- siempre false, así que esas ramas quedan muertas sin tener que reescribir
-- cada política a ciegas. Lo mismo `is_analista_role()`: deja de incluir al
-- rol desaparecido y queda en solo 'analista'.
--
-- LA MESA DE AYUDA queda para Coordinador y Administrador. Tres cosas
-- dependían del rol que se va:
--   · A quién avisa un ticket nuevo: antes a todo Analista de Tecnología;
--     ahora a Coordinadores y Administradores activos, que son quienes lo
--     reparten.
--   · En qué mes aterriza (`resolve_ticket_target`): exigía que en ese mes
--     hubiera un Analista de Tecnología. Sin el rol, NINGÚN ticket tendría
--     destino. Ahora basta con que el mes tenga a alguien activo con cuenta,
--     que es a quien se le puede asignar.
--   · Quién VE la bandeja: la rama `can_assign_tickets() and ticket_number is
--     not null` de `tasks_select_scoped` y `tasks_update_write` se perdió al
--     reescribir esas políticas (*_tareas_solo_asignadas.sql en adelante), y
--     el Coordinador dejó de ver los tickets sin dueño. Se repone.

-- ---------------------------------------------------------------------------
-- 1. La cuenta de Deicy
-- ---------------------------------------------------------------------------
-- Se confirmó con el usuario que Deicy es la única cuenta con el rol. Si en
-- producción hubiera otra, la migración se detiene en vez de desactivar a
-- alguien que sí sigue en el equipo.
do $$
declare
  v_otras integer;
begin
  select count(*) into v_otras
  from public.profiles
  where role = 'analista_tecnologia'
    and full_name not ilike '%deicy%'
    and full_name not ilike '%deisy%';

  if v_otras > 0 then
    raise exception 'Hay % cuenta(s) de Analista de Tecnología que no son de Deicy. Decide su nuevo rol antes de aplicar esta migración.', v_otras;
  end if;
end;
$$;

update public.profiles
set role = 'analista',
    is_active = false
where role = 'analista_tecnologia';

update public.invitations
set role = 'analista'
where role = 'analista_tecnologia';

alter table public.profiles
  add constraint profiles_role_sin_analista_tecnologia
  check (role <> 'analista_tecnologia');

alter table public.invitations
  add constraint invitations_role_sin_analista_tecnologia
  check (role <> 'analista_tecnologia');

-- ---------------------------------------------------------------------------
-- 2. Los predicados de rol
-- ---------------------------------------------------------------------------
create or replace function public.is_analista_tecnologia()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select false;
$$;

create or replace function public.is_analista_role()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.profiles
    where id = auth.uid()
      and role = 'analista'
      and is_active
  );
$$;

-- ---------------------------------------------------------------------------
-- 3. Mesa de ayuda: aviso, destino y visibilidad
-- ---------------------------------------------------------------------------
create or replace function public.tg_ticket_avisa_soporte()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.ticket_number is null then
    return null;
  end if;

  insert into public.notifications (recipient_id, kind, task_id, title, body)
  select p.id,
         'ticket_nuevo',
         new.id,
         'Ticket #' || new.ticket_number || ': ' || new.title,
         'Sin asignar. Llegó de ' || coalesce(new.requester_email, 'un solicitante') || '.'
  from public.profiles p
  where p.role in ('coordinador', 'administrador') and p.is_active;

  return null;
end;
$$;

create or replace function public.resolve_ticket_target()
returns table (month_id uuid, project_id uuid)
language sql
stable
security definer
set search_path = public
as $$
  select m.id, s.support_project_id
  from public.months m
  cross join public.settings s
  where s.id = 1
    and s.support_project_id is not null
    -- Que haya a quién asignárselo en ese mes.
    and exists (
      select 1
      from public.people pe
      join public.profiles pr on pr.id = pe.profile_id
      where pe.month_id = m.id
        and pe.status = 'activo'
        and pr.is_active
    )
  order by (m.status = 'abierto') desc, m.created_at desc
  limit 1;
$$;

revoke all on function public.resolve_ticket_target() from public;
grant execute on function public.resolve_ticket_target() to service_role;

-- Mismas vías que *_ver_lo_que_uno_acaba_de_revisar.sql, más la bandeja de
-- tickets para quien los reparte.
drop policy if exists "tasks_select_scoped" on public.tasks;

create policy "tasks_select_scoped" on public.tasks
  for select to authenticated
  using (
    public.is_admin()
    or (public.can_assign_tickets() and ticket_number is not null)
    or (
      not public.is_analista_role()
      and (
        public.is_project_manager(project_id)
        or created_by = auth.uid()
        or public.is_task_assignee(id)
        or public.is_own_person(current_reviewer_person_id)
        or reviewed_by = auth.uid()
      )
    )
    or (
      public.is_analista_role()
      and public.is_month_released(month_id)
      and (
        public.is_task_assignee(id)
        or created_by = auth.uid()
        or public.is_own_person(current_reviewer_person_id)
        or reviewed_by = auth.uid()
      )
    )
  );

-- Mismas vías que *_revisor_cualquier_rol_puede_escribir.sql, más los
-- tickets para quien los reparte (cerrarlos, cambiarles el estado).
drop policy if exists "tasks_update_write" on public.tasks;

create policy "tasks_update_write" on public.tasks
  for update to authenticated
  using (
    public.can_write_month(month_id)
    or (public.can_assign_tickets() and ticket_number is not null)
    or (
      public.is_analista_role()
      and not public.is_month_locked(month_id)
      and (
        public.is_task_assignee(id)
        or created_by = auth.uid()
        or public.is_own_person(current_reviewer_person_id)
      )
    )
    or (
      not public.is_month_locked(month_id)
      and public.is_own_person(current_reviewer_person_id)
    )
  )
  with check (
    public.can_write_month(month_id)
    or (public.can_assign_tickets() and ticket_number is not null)
    or (
      public.is_analista_role()
      and not public.is_month_locked(month_id)
      and (
        public.is_task_assignee(id)
        or created_by = auth.uid()
        or public.is_own_person(current_reviewer_person_id)
        or reviewed_by = auth.uid()
      )
    )
    or (
      not public.is_month_locked(month_id)
      and (public.is_own_person(current_reviewer_person_id) or reviewed_by = auth.uid())
    )
  );
