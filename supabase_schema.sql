-- ====================================================================
-- EDIFIQUE UNS AOS OUTROS - PERSISTÊNCIA E SORTEIO SEGURO NO SUPABASE
-- Execute este script no SQL Editor do seu projeto Supabase:
-- https://supabase.com/dashboard/project/hbfhjifpkpnvaalknkog/sql/new
-- ====================================================================

-- 1. Criação da tabela de participantes
CREATE TABLE IF NOT EXISTS public.sorteio_participantes (
  id serial PRIMARY KEY,
  nome text UNIQUE NOT NULL,
  codigo text NOT NULL,
  amigo_secreto text,
  visualizou boolean DEFAULT false,
  visualizado_em timestamptz
);

-- 2. Habilitação de RLS (Row Level Security)
-- Segurança: impede que participantes abram o DevTools/Network para ver o sorteio dos outros
ALTER TABLE public.sorteio_participantes ENABLE ROW LEVEL SECURITY;

-- 3. Inserção inicial dos participantes e códigos individuais
INSERT INTO public.sorteio_participantes (nome, codigo)
VALUES
  ('Isterlaine', '1001'),
  ('Lorran', '1002'),
  ('Sônia', '1003'),
  ('Fábio', '1004'),
  ('Patrícia', '1005'),
  ('Vinícius', '1006'),
  ('Thifany', '1007'),
  ('Arthur', '1008'),
  ('Fernanda', '1009'),
  ('Pedro', '1010'),
  ('Lucas', '1011'),
  ('Jamile', '1012'),
  ('Kelly', '1013'),
  ('Lorena', '1014'),
  ('Mikayo', '1015')
ON CONFLICT (nome) DO UPDATE
SET codigo = EXCLUDED.codigo;

-- 4. Função pública para listar os nomes no select
CREATE OR REPLACE FUNCTION public.listar_nomes_participantes()
RETURNS TABLE (nome text)
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT nome FROM public.sorteio_participantes ORDER BY nome;
$$;

GRANT EXECUTE ON FUNCTION public.listar_nomes_participantes() TO anon, authenticated, service_role;

-- 5. Função pública para obter o contador de visualizações
CREATE OR REPLACE FUNCTION public.obter_status_sorteio()
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_total int;
  v_visualizados int;
  v_gerado boolean;
BEGIN
  SELECT count(*) INTO v_total FROM public.sorteio_participantes;
  SELECT count(*) INTO v_visualizados FROM public.sorteio_participantes WHERE visualizou = true;
  SELECT (count(*) > 0 AND count(amigo_secreto) = count(*)) INTO v_gerado FROM public.sorteio_participantes;

  RETURN json_build_object(
    'total', v_total,
    'visualizados', v_visualizados,
    'gerado', coalesce(v_gerado, false)
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.obter_status_sorteio() TO anon, authenticated, service_role;

-- 6. Função para abrir o envelope com validação de código
CREATE OR REPLACE FUNCTION public.abrir_envelope(p_nome text, p_codigo text)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_correto boolean;
  v_amigo text;
BEGIN
  SELECT (codigo = trim(p_codigo)), amigo_secreto
  INTO v_correto, v_amigo
  FROM public.sorteio_participantes
  WHERE nome = trim(p_nome);

  IF v_correto IS NULL THEN
    RETURN json_build_object('success', false, 'error', 'Participante não encontrado.');
  ELSIF NOT v_correto THEN
    RETURN json_build_object('success', false, 'error', 'Código individual incorreto.');
  ELSIF v_amigo IS NULL THEN
    RETURN json_build_object('success', false, 'error', 'O sorteio ainda não foi gerado pelo organizador.');
  END IF;

  -- Registra a visualização
  UPDATE public.sorteio_participantes
  SET visualizou = true,
      visualizado_em = coalesce(visualizado_em, now())
  WHERE nome = trim(p_nome);

  RETURN json_build_object(
    'success', true,
    'amigo_secreto', v_amigo
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.abrir_envelope(text, text) TO anon, authenticated, service_role;

-- 7. Função administrativa para gerar ou resetar o sorteio
CREATE OR REPLACE FUNCTION public.admin_gerar_sorteio(p_usuario text, p_senha text)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_nomes text[];
  v_embaralhado text[];
  v_n int;
  v_valido boolean;
  v_tentativas int := 0;
  i int;
BEGIN
  IF p_usuario <> 'organizador' OR p_senha <> 'Edifique2026' THEN
    RETURN json_build_object('success', false, 'error', 'Credenciais administrativas inválidas.');
  END IF;

  SELECT array_agg(nome ORDER BY id) INTO v_nomes FROM public.sorteio_participantes;
  v_n := coalesce(array_length(v_nomes, 1), 0);

  IF v_n < 2 THEN
    RETURN json_build_object('success', false, 'error', 'Número insuficiente de participantes.');
  END IF;

  -- Algoritmo de desarranjo garantido (ninguém tira a si mesmo)
  LOOP
    v_tentativas := v_tentativas + 1;
    IF v_tentativas > 1000 THEN
      RETURN json_build_object('success', false, 'error', 'Não foi possível encontrar uma combinação após 1000 tentativas.');
    END IF;

    SELECT array_agg(nome ORDER BY random()) INTO v_embaralhado FROM public.sorteio_participantes;

    v_valido := true;
    FOR i IN 1..v_n LOOP
      IF v_nomes[i] = v_embaralhado[i] THEN
        v_valido := false;
        EXIT;
      END IF;
    END LOOP;

    IF v_valido THEN
      EXIT;
    END IF;
  END LOOP;

  -- Grava o sorteio gerado e reseta as visualizações
  FOR i IN 1..v_n LOOP
    UPDATE public.sorteio_participantes
    SET amigo_secreto = v_embaralhado[i],
        visualizou = false,
        visualizado_em = NULL
    WHERE nome = v_nomes[i];
  END LOOP;

  RETURN json_build_object(
    'success', true,
    'message', 'Sorteio gerado com sucesso para ' || v_n || ' participantes.'
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_gerar_sorteio(text, text) TO anon, authenticated, service_role;

-- 8. Função administrativa para listar status detalhado
CREATE OR REPLACE FUNCTION public.admin_listar_status(p_usuario text, p_senha text)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF p_usuario <> 'organizador' OR p_senha <> 'Edifique2026' THEN
    RETURN json_build_object('success', false, 'error', 'Credenciais administrativas inválidas.');
  END IF;

  RETURN json_build_object(
    'success', true,
    'participantes', (
      SELECT json_agg(json_build_object(
        'nome', nome,
        'visualizou', visualizou,
        'visualizado_em', visualizado_em
      ) ORDER BY nome)
      FROM public.sorteio_participantes
    )
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_listar_status(text, text) TO anon, authenticated, service_role;

-- 9. Gera o primeiro sorteio automaticamente
SELECT public.admin_gerar_sorteio('organizador', 'Edifique2026');
