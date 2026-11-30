-- ============================================================================
-- 0015 — Los respaldos de la cuenta del negocio dejan de ser legibles con la
-- llave pública.
--
-- El hueco (encontrado el 30 nov 2026): las políticas de 0001 dan a `anon`
-- select/insert/update sobre TODO el bucket `backups`. La llave anon va dentro
-- de la app y de la tienda web (es pública), así que con ella cualquiera podía
-- listar y DESCARGAR `u/<uid>/boutique.sqlite` —la base completa del negocio:
-- clientes, teléfonos, ventas— y también sobrescribirla.
--
-- Arreglo: `anon` conserva el respaldo global de siempre (raíz del bucket, para
-- un equipo viejo sin cuenta), pero ya NO toca nada bajo `u/`. Esa carpeta es
-- solo del usuario autenticado dueño de ella (políticas de 0013).
--
-- Idempotente: se puede correr más de una vez.
--
-- OJO (verificado al aplicarla el 30 nov 2026): en el proyecto `shelbys` las
-- políticas de 0001 se crearon con el prefijo "shelby" en vez de "boutique".
-- Las políticas de RLS se combinan con OR, así que mientras existan esas, las
-- restringidas de abajo no sirven de nada. Se quitan aquí.
-- ============================================================================

drop policy if exists "shelby anon backups select" on storage.objects;
drop policy if exists "shelby anon backups insert" on storage.objects;
drop policy if exists "shelby anon backups update" on storage.objects;

drop policy if exists "boutique anon backups select" on storage.objects;
create policy "boutique anon backups select"
  on storage.objects for select to anon
  using (
    bucket_id = 'backups'
    and coalesce((storage.foldername(name))[1], '') <> 'u'
  );

drop policy if exists "boutique anon backups insert" on storage.objects;
create policy "boutique anon backups insert"
  on storage.objects for insert to anon
  with check (
    bucket_id = 'backups'
    and coalesce((storage.foldername(name))[1], '') <> 'u'
  );

drop policy if exists "boutique anon backups update" on storage.objects;
create policy "boutique anon backups update"
  on storage.objects for update to anon
  using (
    bucket_id = 'backups'
    and coalesce((storage.foldername(name))[1], '') <> 'u'
  )
  with check (
    bucket_id = 'backups'
    and coalesce((storage.foldername(name))[1], '') <> 'u'
  );
