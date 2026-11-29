-- m632: corrige o m630 anterior, que pôs a cena também na lição «O caminho de uma venda: VENDAS e funil».
-- Remove os cartões do tipo Cena SÓ dessa lição. Não toca na lição «Preço I: markup e margem».
-- Deve devolver 1 linha com n_cartoes = 8.
update public.av_lessons a
set cards = coalesce(
  (select jsonb_agg(e.elem order by e.n)
     from jsonb_array_elements(a.cards) with ordinality as e(elem, n)
    where e.elem->>'k' <> 'Cena'),
  '[]'::jsonb)
where a.id = '4e6a41e0-5171-4724-843a-4e9a83bf3c13'
returning a.id, a.ord, a.title, jsonb_array_length(a.cards) as n_cartoes;

-- Confirmar: só a lição do markup deve ter a cena.
-- select ord, title, jsonb_array_length(cards) as n,
--        exists (select 1 from jsonb_array_elements(cards) q where q->>'k' = 'Cena') as tem_cena
-- from public.av_lessons order by ord;
