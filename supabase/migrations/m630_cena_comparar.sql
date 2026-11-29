-- m630: acrescenta a cena animada «Comparar» à lição «Preço I: markup e margem».
-- Seguro: não apaga nada. Só altera av_lessons.cards dessa lição.
-- Idempotente: se a lição já tiver um cartão do tipo Cena, não faz nada.
-- Procura a lição pelo título com «markup» (a ordem no servidor pode diferir do ficheiro). Coloca a cena a seguir ao
-- cartão «Markup compara…»; se não o encontrar, põe-na antes do primeiro cartão Verificar.
-- Corra no SQL Editor do Supabase. Deve devolver 1 linha (id + título da lição).
-- Se devolver 0 linhas, a lição já tem a cena ou não foi encontrada: veja a consulta de diagnóstico no fim.

with t as (
  select l.id, l.cards,
         coalesce(
           (select min(e.n) from jsonb_array_elements(l.cards) with ordinality as e(elem, n)
             where e.elem->>'x' ilike '%markup compara%'),
           (select min(e.n) - 1 from jsonb_array_elements(l.cards) with ordinality as e(elem, n)
             where e.elem->>'k' = 'Verificar'),
           jsonb_array_length(l.cards)
         ) as pos
  from public.av_lessons l
  where l.title ilike '%markup%'
    and not exists (select 1 from jsonb_array_elements(l.cards) q where q->>'k' = 'Cena')
)
update public.av_lessons a
set cards = (
  select jsonb_agg(x.c order by x.o)
  from (
    select e.elem as c, e.n * 2 as o
    from jsonb_array_elements(t.cards) with ordinality as e(elem, n)
    union all
    select '{"k":"Cena","x":"O lucro é o mesmo nas duas barras. Muda só aquilo com que o comparas: o custo ou o preço todo.","sc":{"t":"comparar","seg":[{"n":"Custo","w":60},{"n":"Lucro","w":40}],"f":2,"a":{"n":"Markup","l":"compara o lucro com o custo","b":[1]},"b":{"n":"Margem","l":"compara o lucro com o preço todo","b":[1,2]}}}'::jsonb,
           t.pos * 2 + 1
  ) x
)
from t
where a.id = t.id
returning a.id, a.ord, a.title, jsonb_array_length(a.cards) as n_cartoes;

-- Diagnóstico (opcional): que lições existem e quais já têm a cena.
-- select id, ord, title, active, jsonb_array_length(cards) as n,
--        exists (select 1 from jsonb_array_elements(cards) q where q->>'k' = 'Cena') as tem_cena
-- from public.av_lessons order by ord;
