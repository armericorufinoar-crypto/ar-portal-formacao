-- Só leitura: mostra a ESTRUTURA do CRM de treino. Não altera nada e não lê contactos de formandos.
with t(nome) as (values ('av_sim_deals'),('av_sim_contacts'),('av_sim_tasks'),('av_sim_events'),('av_sim_notes')),
r as (select c.oid, c.relname from pg_class c join t on t.nome = c.relname where c.relnamespace = 'public'::regnamespace),
x(ordem, objecto, detalhe) as (
  select 1, table_name::text,
         column_name::text || ' | ' || data_type::text || ' | nulo=' || is_nullable::text || ' | defeito=' || coalesce(column_default::text,'')
    from information_schema.columns join t on t.nome = table_name::text
   where table_schema = 'public'
  union all
  select 2, r.relname::text, k.conname::text || ' | ' || pg_get_constraintdef(k.oid)
    from pg_constraint k join r on r.oid = k.conrelid
  union all
  select 3, p.tablename::text, p.policyname::text || ' | ' || p.cmd || ' | using=' || coalesce(p.qual,'') || ' | check=' || coalesce(p.with_check,'')
    from pg_policies p join t on t.nome = p.tablename::text
   where p.schemaname = 'public'
  union all
  select 4, r.relname::text, pg_get_triggerdef(g.oid)
    from pg_trigger g join r on r.oid = g.tgrelid
   where not g.tgisinternal
  union all
  select 5, f.proname::text, pg_get_functiondef(f.oid)
    from pg_proc f
   where f.pronamespace = 'public'::regnamespace and f.prokind = 'f' and f.proname ~ '^av_sim_(seed|reset)'
)
select string_agg(
         (array['COLUNA','REGRA','POLITICA','GATILHO','FUNCAO'])[ordem] || ' · ' || objecto || ' · ' || detalhe,
         E'\n' order by ordem, objecto, detalhe) as estrutura
  from x;
