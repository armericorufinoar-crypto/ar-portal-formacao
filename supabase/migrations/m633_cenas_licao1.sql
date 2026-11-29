-- m633: acrescenta 2 cenas animadas de «Etapas» à lição «O caminho de uma venda: VENDAS e funil».
--  1) depois do cartão «O método tem 6 letras…»  -> Ver, Explicar, Negociar, Decidir, Acompanhar, Satisfazer
--  2) depois do cartão «Para não perderes ninguém…» -> Novo, Contactado, Qualificado, Proposta, Ganho
-- Seguro: não apaga nada. Idempotente (se a lição já tiver algum cartão Cena, não faz nada).
-- Deve devolver 1 linha com n_cartoes = 10. Se devolver 0, a lição já tem cenas ou o título é diferente.
with t as (
  select l.id, l.cards,
    (select min(e.n) from jsonb_array_elements(l.cards) with ordinality as e(elem, n)
      where e.elem->>'x' ilike 'O método tem 6 letras%') as p1,
    (select min(e.n) from jsonb_array_elements(l.cards) with ordinality as e(elem, n)
      where e.elem->>'x' ilike 'Para não perderes ninguém%') as p2
  from public.av_lessons l
  where l.title ilike '%caminho de uma venda%'
    and not exists (select 1 from jsonb_array_elements(l.cards) q where q->>'k' = 'Cena')
)
update public.av_lessons a
set cards = (
  select jsonb_agg(x.c order by x.o)
  from (
    select e.elem as c, e.n * 2 as o from jsonb_array_elements(t.cards) with ordinality as e(elem, n)
    union all
    select '{"k":"Cena","x":"São seis passos, sempre pela mesma ordem. E o último é o que faz o cliente voltar.","sc":{"t":"etapas","items":["Ver","Explicar","Negociar","Decidir","Acompanhar","Satisfazer"],"f":6}}'::jsonb, t.p1 * 2 + 1
    where t.p1 is not null
    union all
    select '{"k":"Cena","x":"Cada contacto avança etapa a etapa, até chegar a Ganho.","sc":{"t":"etapas","items":["Novo","Contactado","Qualificado","Proposta","Ganho"],"f":5}}'::jsonb, t.p2 * 2 + 1
    where t.p2 is not null
  ) x
)
from t
where a.id = t.id
returning a.id, a.ord, a.title, jsonb_array_length(a.cards) as n_cartoes;
