-- =============================================================================
-- CORRECCIÓN MANUAL — "Aprendizaje Digital" se parte en tres proyectos GENIA
-- =============================================================================
-- NO ES UNA MIGRACIÓN: corrige datos ya cargados por cargue_diciembre_2026.sql.
-- Se ejecuta UNA VEZ, a mano, por el SQL Editor.
--
-- QUÉ PIDIÓ EL USUARIO
--   Que en la sábana no aparezca "Aprendizaje Digital" sino cada producto con
--   su propio nombre. La carga lo había dejado como UN proyecto con tres
--   subproyectos; queda como TRES proyectos:
--     · GENIA Impulsa Saber 11°     (es el mismo proyecto, renombrado)
--     · GENIA Construye Saber 11°   (proyecto nuevo)
--     · GENIA Trasciende Saber 11°  (proyecto nuevo)
--
-- CÓMO (y por qué así)
--   Se MUEVE cada subproyecto al proyecto nuevo, en vez de crear celdas y
--   actividades nuevas: así se conservan intactas las celdas, actividades,
--   tarjetas (estado, comentarios, horas reales, revisión) y los registros
--   diarios que ya existan. Solo cambia a qué proyecto apuntan.
--     · El proyecto nuevo copia color y categoría del original y a su
--       gerente (Katherine Bustos).
--     · Las fases se recrean en el proyecto nuevo solo si sus actividades las
--       usan (Construye usa "Desarrollar"); Impulsa se queda con las que usa.
--     · Las tarjetas se mueven siguiendo a su actividad. Una tarjeta creada a
--       mano en "Aprendizaje Digital" (sin actividad) no tiene cómo saber de
--       qué producto es: se queda en Impulsa y se lista al final para que la
--       muevan desde la app si hace falta.
--
-- Si algo no cuadra, el script aborta y no queda nada escrito.
-- =============================================================================

begin;

do $$
declare
  v_old_id uuid;
  v_old record;
  v_new_id uuid;
  v_default_line uuid;
  v_line record;
  v_ids uuid[];
  v_count integer;
begin
  -- -----------------------------------------------------------------------
  -- 0. El proyecto a partir: exactamente uno "Aprendizaje Digital" vivo
  -- -----------------------------------------------------------------------
  select array_agg(id) into v_ids
  from public.projects
  where name = 'Aprendizaje Digital' and status <> 'archivado';

  v_count := coalesce(array_length(v_ids, 1), 0);
  if v_count <> 1 then
    raise exception 'Esperaba 1 proyecto "Aprendizaje Digital" sin archivar y encontré %. No se tocó nada.', v_count;
  end if;
  v_old_id := v_ids[1];
  select * into v_old from public.projects where id = v_old_id;

  -- Foto de las horas por subproyecto ANTES, para comprobar al final que no
  -- se perdió ni se duplicó nada.
  create temporary table _antes on commit drop as
  select pl.name as line_name, a.person_id, a.month_id, sum(a.hours) as hours
  from public.allocations a
  join public.project_lines pl on pl.id = a.line_id
  where a.project_id = v_old_id
  group by pl.name, a.person_id, a.month_id;

  create temporary table _actividades_antes on commit drop as
  select count(*) as n
  from public.activities ac
  join public.allocations a on a.id = ac.allocation_id
  where a.project_id = v_old_id;

  -- -----------------------------------------------------------------------
  -- 1. Construye y Trasciende salen a su propio proyecto
  -- -----------------------------------------------------------------------
  for v_line in
    select pl.id, pl.name
    from public.project_lines pl
    where pl.project_id = v_old_id
      and pl.name in ('GENIA Construye Saber 11°', 'GENIA Trasciende Saber 11°')
    order by pl.position
  loop
    -- Proyecto nuevo. El trigger project_creates_default_line le crea un
    -- subproyecto con su nombre; se borra después de mover el verdadero.
    insert into public.projects (name, color, status, category)
    values (v_line.name, v_old.color, 'activo', v_old.category)
    returning id into v_new_id;

    select id into v_default_line
    from public.project_lines
    where project_id = v_new_id;

    -- El subproyecto (con todas sus celdas colgando) pasa al proyecto nuevo.
    update public.project_lines
    set project_id = v_new_id, position = 0
    where id = v_line.id;

    delete from public.project_lines where id = v_default_line;

    -- Celdas: proyecto y subproyecto ya coinciden (lo exige
    -- allocation_line_matches_project).
    update public.allocations
    set project_id = v_new_id
    where line_id = v_line.id;

    -- Fases: las que usan las actividades de este subproyecto se recrean en
    -- el proyecto nuevo con el mismo nombre y posición.
    insert into public.project_phases (project_id, name, phase_key, position)
    select distinct v_new_id, ph.name, ph.phase_key, ph.position
    from public.activities ac
    join public.allocations a on a.id = ac.allocation_id
    join public.project_phases ph on ph.id = ac.phase_id
    where a.line_id = v_line.id;

    -- Tarjetas de esas actividades: al proyecto nuevo, con su fase nueva.
    update public.tasks t
    set project_id = v_new_id,
        phase_id = (
          select ph_new.id
          from public.project_phases ph_old
          join public.project_phases ph_new
            on ph_new.project_id = v_new_id
           and ph_new.phase_key is not distinct from ph_old.phase_key
           and ph_new.name = ph_old.name
          where ph_old.id = t.phase_id
        )
    where t.id in (
      select ac.task_id
      from public.activities ac
      join public.allocations a on a.id = ac.allocation_id
      where a.line_id = v_line.id and ac.task_id is not null
    );

    -- Actividades a la fase nueva. Este update dispara activity_syncs_task,
    -- que vuelve a escribir la misma fase en la tarjeta: queda consistente.
    update public.activities ac
    set phase_id = (
      select ph_new.id
      from public.project_phases ph_old
      join public.project_phases ph_new
        on ph_new.project_id = v_new_id
       and ph_new.phase_key is not distinct from ph_old.phase_key
       and ph_new.name = ph_old.name
      where ph_old.id = ac.phase_id
    )
    where ac.phase_id is not null
      and ac.allocation_id in (select id from public.allocations where line_id = v_line.id);

    -- Registro diario y sugerencias del calendario que apunten a este
    -- subproyecto.
    update public.daily_time_logs
    set project_id = v_new_id
    where line_id = v_line.id;

    update public.calendar_events_cache
    set suggested_project_id = v_new_id
    where suggested_line_id = v_line.id;

    -- Mismo gerente que el original.
    insert into public.project_managers (project_id, person_id, is_primary)
    select v_new_id, pm.person_id, pm.is_primary
    from public.project_managers pm
    where pm.project_id = v_old_id;

    -- Equipo: quienes tienen horas en el subproyecto (lo que hace
    -- allocation_implies_membership al cargar horas; mover la celda no lo
    -- dispara).
    insert into public.project_members (project_id, person_id)
    select distinct v_new_id, a.person_id
    from public.allocations a
    where a.line_id = v_line.id and a.hours > 0
    on conflict (project_id, person_id) do nothing;

    raise notice 'Proyecto "%" creado y subproyecto movido.', v_line.name;
  end loop;

  select count(*) into v_count
  from public.projects
  where name in ('GENIA Construye Saber 11°', 'GENIA Trasciende Saber 11°')
    and status <> 'archivado';
  if v_count <> 2 then
    raise exception 'No encontré los subproyectos Construye y Trasciende dentro de "Aprendizaje Digital" (quedaron % proyectos). No se guardó nada.', v_count;
  end if;

  -- -----------------------------------------------------------------------
  -- 2. Lo que queda de "Aprendizaje Digital" es GENIA Impulsa
  -- -----------------------------------------------------------------------
  select count(*) into v_count from public.project_lines where project_id = v_old_id;
  if v_count <> 1 then
    raise exception '"Aprendizaje Digital" debía quedar con 1 subproyecto (Impulsa) y quedó con %. No se guardó nada.', v_count;
  end if;

  update public.projects set name = 'GENIA Impulsa Saber 11°' where id = v_old_id;
  update public.project_lines set name = 'GENIA Impulsa Saber 11°', position = 0
  where project_id = v_old_id;

  -- Fases de Impulsa que ya nadie usa (las que se fueron con Construye).
  delete from public.project_phases ph
  where ph.project_id = v_old_id
    and not exists (select 1 from public.activities ac where ac.phase_id = ph.id)
    and not exists (select 1 from public.tasks t where t.phase_id = ph.id)
    and not exists (select 1 from public.project_expenses e where e.phase_id = ph.id);

  -- Del equipo de Impulsa salen quienes solo tenían horas en los otros dos.
  delete from public.project_members m
  where m.project_id = v_old_id
    and not exists (
      select 1 from public.allocations a
      where a.project_id = v_old_id and a.person_id = m.person_id and a.hours > 0
    )
    and exists (
      select 1 from public.allocations a
      join public.projects p on p.id = a.project_id
      where p.name in ('GENIA Construye Saber 11°', 'GENIA Trasciende Saber 11°')
        and a.person_id = m.person_id and a.hours > 0
    );

  -- -----------------------------------------------------------------------
  -- 3. Autoverificación
  -- -----------------------------------------------------------------------
  -- Toda celda apunta a un subproyecto de su mismo proyecto.
  select count(*) into v_count
  from public.allocations a
  join public.project_lines pl on pl.id = a.line_id
  where pl.project_id <> a.project_id;
  if v_count > 0 then
    raise exception '% celdas quedaron con un subproyecto de otro proyecto. No se guardó nada.', v_count;
  end if;

  -- Toda fase usada pertenece al proyecto de su celda / tarjeta.
  select count(*) into v_count
  from public.activities ac
  join public.allocations a on a.id = ac.allocation_id
  join public.project_phases ph on ph.id = ac.phase_id
  where ph.project_id <> a.project_id;
  if v_count > 0 then
    raise exception '% actividades quedaron con una fase de otro proyecto. No se guardó nada.', v_count;
  end if;

  select count(*) into v_count
  from public.tasks t
  join public.project_phases ph on ph.id = t.phase_id
  where ph.project_id <> t.project_id;
  if v_count > 0 then
    raise exception '% tarjetas quedaron con una fase de otro proyecto. No se guardó nada.', v_count;
  end if;

  -- Tarjeta y actividad en el mismo proyecto.
  select count(*) into v_count
  from public.activities ac
  join public.allocations a on a.id = ac.allocation_id
  join public.tasks t on t.id = ac.task_id
  where t.project_id <> a.project_id;
  if v_count > 0 then
    raise exception '% tarjetas quedaron en un proyecto distinto al de su actividad. No se guardó nada.', v_count;
  end if;

  -- Las horas por subproyecto, persona y mes son exactamente las de antes.
  select count(*) into v_count
  from (
    select pl.name as line_name, a.person_id, a.month_id, sum(a.hours) as hours
    from public.allocations a
    join public.project_lines pl on pl.id = a.line_id
    join public.projects p on p.id = a.project_id
    where p.name in ('GENIA Impulsa Saber 11°', 'GENIA Construye Saber 11°', 'GENIA Trasciende Saber 11°')
      and p.status <> 'archivado'
    group by pl.name, a.person_id, a.month_id
  ) despues
  full join _antes using (line_name, person_id, month_id)
  where despues.hours is distinct from _antes.hours;
  if v_count > 0 then
    raise exception 'Las horas de % celdas no coinciden con las de antes. No se guardó nada.', v_count;
  end if;

  select count(*) into v_count
  from public.activities ac
  join public.allocations a on a.id = ac.allocation_id
  join public.projects p on p.id = a.project_id
  where p.name in ('GENIA Impulsa Saber 11°', 'GENIA Construye Saber 11°', 'GENIA Trasciende Saber 11°')
    and p.status <> 'archivado';
  if v_count <> (select n from _actividades_antes) then
    raise exception 'Había % actividades y quedaron %. No se guardó nada.',
      (select n from _actividades_antes), v_count;
  end if;

  raise notice 'Verificación OK: celdas, actividades, tarjetas y fases cuadran.';
end $$;

-- -----------------------------------------------------------------------
-- Resultado
-- -----------------------------------------------------------------------

-- a) Los tres proyectos en la sábana de diciembre, con gerente, fases y horas.
--    Según la hoja: Impulsa 29 h, Construye 48 h, Trasciende 110 h (187 h en
--    total, lo mismo que tenía "Aprendizaje Digital"). Si alguien editó horas
--    en la app después de la carga, puede variar; lo que el script garantiza
--    es que no cambian respecto a lo que había justo antes de correrlo.
select p.name,
       pl.name as subproyecto,
       (select string_agg(pe.name, ', ') from public.project_managers pm
          join public.people pe on pe.id = pm.person_id
         where pm.project_id = p.id) as gerente,
       (select string_agg(ph.name, ', ' order by ph.position) from public.project_phases ph
         where ph.project_id = p.id) as fases,
       sum(a.hours) as horas
from public.allocations a
join public.projects p on p.id = a.project_id
join public.project_lines pl on pl.id = a.line_id
where a.month_id = (select id from public.months where name = 'Diciembre 1 - 31')
  and p.name like 'GENIA %'
group by p.id, p.name, pl.name
order by p.name;

-- b) Tarjetas que quedaron en Impulsa SIN actividad (creadas a mano en la
--    app). Si alguna es de Construye o Trasciende, se cambia de proyecto
--    desde el tablero. Lo normal es que esta consulta salga vacía.
select t.title, t.status, t.created_at
from public.tasks t
join public.projects p on p.id = t.project_id
where p.name = 'GENIA Impulsa Saber 11°'
  and not exists (select 1 from public.activities ac where ac.task_id = t.id);

-- Si algo no cuadra, ejecuta ROLLBACK en vez de COMMIT y no queda nada hecho.
commit;   -- o rollback;
