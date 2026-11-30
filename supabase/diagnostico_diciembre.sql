-- Solo lectura. Corre esto en el SQL Editor antes de cargar Diciembre 2026,
-- quitar el rol Analista de Tecnología y dar de baja la cuenta de Deicy.
-- No modifica nada: cada bloque es un SELECT y se puede correr las veces
-- que haga falta. Pega el resultado de cada uno en la conversación.

-- 1) Los meses que existen (¿ya hay un Diciembre?) y cómo se llaman.
select name, status, released_at, default_hours, created_at
from public.months
order by created_at desc;

-- 2) Las cuentas: rol, estado y si son de Analista de Tecnología o de Deicy.
select full_name, email, role, is_active
from public.profiles
order by role, full_name;

-- 3) El roster del mes más reciente: a quién apuntan los nombres de pila de
--    la hoja (Edicson, Fernando, Paola, Sebastián, Mafe, Sergio, Natalia).
select pe.name, pe.status, pe.available_hours, pr.full_name as cuenta, pr.role
from public.people pe
left join public.profiles pr on pr.id = pe.profile_id
where pe.month_id = (select id from public.months order by created_at desc limit 1)
order by pe.name;

-- 4) Los proyectos que ya existen, para ver cuáles chocan de nombre con los
--    de la hoja de Diciembre.
select name, category, status, created_at
from public.projects
order by name;

-- 5) Lo que cuelga de Deicy (tareas asignadas, horas, tickets), para decidir
--    si se desactiva o se borra.
select
  pr.full_name,
  pr.role,
  pr.is_active,
  (select count(*) from public.people pe where pe.profile_id = pr.id) as filas_de_roster,
  (select count(*) from public.task_assignees ta
     join public.people pe on pe.id = ta.person_id
    where pe.profile_id = pr.id) as tareas_asignadas,
  (select count(*) from public.tasks t where t.created_by = pr.id) as tareas_creadas
from public.profiles pr
where pr.full_name ilike '%deicy%' or pr.full_name ilike '%deisy%'
   or pr.email ilike '%deicy%' or pr.email ilike '%deisy%';
