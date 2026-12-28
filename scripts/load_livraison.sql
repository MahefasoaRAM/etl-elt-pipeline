ALTER TABLE preparation
  ADD COLUMN IF NOT EXISTS numero_bon     TEXT,
  ADD COLUMN IF NOT EXISTS date_livraison DATE,
  ADD COLUMN IF NOT EXISTS ref_magasin    TEXT,
  ADD COLUMN IF NOT EXISTS ref_produit    TEXT,
  ADD COLUMN IF NOT EXISTS quantite       INT;

CREATE OR REPLACE FUNCTION try_date(t TEXT) RETURNS DATE
LANGUAGE plpgsql AS $$
BEGIN
  RETURN t::DATE;
EXCEPTION WHEN others THEN
  RETURN NULL;
END $$;

CREATE OR REPLACE FUNCTION charger_produits() RETURNS INT
LANGUAGE plpgsql AS $$
DECLARE
  v_manquants TEXT;
  v_nb        INT;
BEGIN
  SELECT string_agg(DISTINCT COALESCE(NULLIF(TRIM(s.ref_fournisseur), ''), '(vide)'), ', ')
    INTO v_manquants
    FROM stg_produit s
   WHERE NOT EXISTS (SELECT 1 FROM fournisseur f
                      WHERE f.reference = UPPER(TRIM(s.ref_fournisseur)));
  IF v_manquants IS NOT NULL THEN
    RAISE EXCEPTION 'Produits non chargés, fournisseurs absents : %', v_manquants;
  END IF;

  INSERT INTO categorie (nom)
  SELECT DISTINCT TRIM(categorie)
    FROM stg_produit
   WHERE TRIM(COALESCE(categorie, '')) <> ''
  ON CONFLICT (nom) DO NOTHING;

  INSERT INTO produit (reference, nom, categorie_id, fournisseur_id)
  SELECT DISTINCT ON (UPPER(TRIM(s.ref_produit)))
         UPPER(TRIM(s.ref_produit)), TRIM(s.libelle_produit),
         c.categorie_id, f.fournisseur_id
    FROM stg_produit s
    JOIN categorie   c ON c.nom = TRIM(s.categorie)
    JOIN fournisseur f ON f.reference = UPPER(TRIM(s.ref_fournisseur))
   ORDER BY UPPER(TRIM(s.ref_produit))
  ON CONFLICT (reference) DO UPDATE
  SET nom = EXCLUDED.nom,
      categorie_id = EXCLUDED.categorie_id,
      fournisseur_id = EXCLUDED.fournisseur_id;
  GET DIAGNOSTICS v_nb = ROW_COUNT;

  RETURN v_nb;
END $$;

CREATE OR REPLACE FUNCTION charger_livraisons(
  p_nom TEXT, p_source TEXT, p_hash TEXT, p_json TEXT
) RETURNS TEXT
LANGUAGE plpgsql AS $$
DECLARE
  v_json   JSONB;
  v_id     BIGINT;
  v_statut TEXT;
BEGIN
  IF EXISTS (SELECT 1 FROM fichier WHERE hash_sha256 = p_hash) THEN
    RETURN 'DEJA_TRAITE';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM produit) OR NOT EXISTS (SELECT 1 FROM magasin) THEN
    RAISE EXCEPTION 'Référentiels non chargés (produit ou magasin vide)';
  END IF;

  v_json := p_json::JSONB;
  IF jsonb_typeof(v_json) <> 'array' THEN
    RAISE EXCEPTION 'Structure inattendue : un tableau JSON de bons est attendu';
  END IF;

  INSERT INTO fichier (nom_fichier, emplacement_source, hash_sha256, statut, commence_le)
  VALUES (p_nom, p_source, p_hash, 'EN_COURS', now())
  RETURNING fichier_id INTO v_id;

  INSERT INTO preparation (
    fichier_id, index_bon, index_ligne,
    numero_bon_brut, date_livraison_brute, reference_magasin_brute,
    reference_produit_brute, quantite_brute, donnees_brutes,
    numero_bon, date_livraison, ref_magasin, ref_produit, quantite)
  SELECT
    v_id, b.i::INT, COALESCE(l.j, 0)::INT,
    b.bon->>'num_bon', b.bon->>'date_livraison', b.bon->>'ref_magasin',
    l.ligne->>'ref_produit', l.ligne->>'quantite',
    (CASE WHEN jsonb_typeof(b.bon) = 'object' THEN b.bon - 'lignes'
          ELSE jsonb_build_object('valeur', b.bon) END)
      || jsonb_build_object('ligne', l.ligne),
    NULLIF(BTRIM(b.bon->>'num_bon'), ''),
    CASE WHEN BTRIM(b.bon->>'date_livraison') ~ '^\d{4}-\d{2}-\d{2}$'
         THEN try_date(BTRIM(b.bon->>'date_livraison')) END,
    NULLIF(UPPER(REGEXP_REPLACE(b.bon->>'ref_magasin', '\s', '', 'g')), ''),
    NULLIF(UPPER(REGEXP_REPLACE(l.ligne->>'ref_produit', '\s', '', 'g')), ''),
    CASE WHEN BTRIM(l.ligne->>'quantite') ~ '^-?[0-9]{1,9}$'
         THEN BTRIM(l.ligne->>'quantite')::INT END
  FROM jsonb_array_elements(v_json) WITH ORDINALITY AS b(bon, i)
  LEFT JOIN LATERAL jsonb_array_elements(
      CASE WHEN jsonb_typeof(b.bon->'lignes') = 'array'
           THEN b.bon->'lignes' ELSE '[]'::JSONB END
    ) WITH ORDINALITY AS l(ligne, j) ON TRUE;

  UPDATE preparation p
     SET statut = 'REJETE', motif_rejet = c.motif
    FROM (
      SELECT x.preparation_id,
        CASE
          WHEN x.index_ligne = 0                                   THEN 'bon_sans_ligne'
          WHEN x.numero_bon IS NULL                                THEN 'numero_bon_manquant'
          WHEN BTRIM(COALESCE(x.date_livraison_brute, '')) = ''    THEN 'date_manquante'
          WHEN x.date_livraison IS NULL                            THEN 'date_invalide'
          WHEN EXTRACT(ISODOW FROM x.date_livraison) = 7           THEN 'livraison_un_dimanche'
          WHEN NOT EXISTS (SELECT 1 FROM dim_date d
                            WHERE d.date_complete = x.date_livraison) THEN 'date_hors_calendrier'
          WHEN x.ref_magasin IS NULL                               THEN 'magasin_manquant'
          WHEN NOT EXISTS (SELECT 1 FROM magasin m
                            WHERE UPPER(m.reference) = x.ref_magasin) THEN 'magasin_inconnu'
          WHEN x.ref_produit IS NULL                               THEN 'produit_manquant'
          WHEN NOT EXISTS (SELECT 1 FROM produit pr
                            WHERE UPPER(pr.reference) = x.ref_produit) THEN 'produit_inconnu'
          WHEN BTRIM(COALESCE(x.quantite_brute, '')) = ''          THEN 'quantite_manquante'
          WHEN x.quantite IS NULL                                  THEN 'quantite_invalide'
          WHEN x.quantite <= 0                                     THEN 'quantite_nulle_ou_negative'
        END AS motif
      FROM preparation x
      WHERE x.fichier_id = v_id
    ) c
   WHERE p.preparation_id = c.preparation_id
     AND c.motif IS NOT NULL;

  UPDATE preparation p
     SET statut = 'REJETE', motif_rejet = 'bon_deja_charge'
   WHERE p.fichier_id = v_id AND p.statut = 'A_CONTROLER'
     AND EXISTS (SELECT 1 FROM livraison_entete e WHERE e.numero_bon = p.numero_bon);

  UPDATE preparation p
     SET statut = 'REJETE', motif_rejet = 'bon_en_double_dans_fichier'
   WHERE p.fichier_id = v_id AND p.statut = 'A_CONTROLER'
     AND p.index_bon > (SELECT MIN(q.index_bon) FROM preparation q
                         WHERE q.fichier_id = v_id AND q.statut = 'A_CONTROLER'
                           AND q.numero_bon = p.numero_bon);

  UPDATE preparation p
     SET statut = 'REJETE', motif_rejet = 'livraison_jour_magasin_deja_existante'
   WHERE p.fichier_id = v_id AND p.statut = 'A_CONTROLER'
     AND EXISTS (SELECT 1
                   FROM livraison_entete e
                   JOIN dim_date d ON d.date_id = e.date_id
                   JOIN magasin  m ON m.magasin_id = e.magasin_id
                  WHERE d.date_complete = p.date_livraison
                    AND UPPER(m.reference) = p.ref_magasin);

  UPDATE preparation p
     SET statut = 'REJETE', motif_rejet = 'livraison_jour_magasin_en_double_dans_fichier'
   WHERE p.fichier_id = v_id AND p.statut = 'A_CONTROLER'
     AND p.index_bon > (SELECT MIN(q.index_bon) FROM preparation q
                         WHERE q.fichier_id = v_id AND q.statut = 'A_CONTROLER'
                           AND q.date_livraison = p.date_livraison
                           AND q.ref_magasin    = p.ref_magasin);

  UPDATE preparation SET statut = 'VALIDE'
   WHERE fichier_id = v_id AND statut = 'A_CONTROLER';

  INSERT INTO livraison_entete (date_id, magasin_id, numero_bon, fichier_id, index_bon)
  SELECT DISTINCT ON (p.index_bon)
         d.date_id, m.magasin_id, p.numero_bon, v_id, p.index_bon
    FROM preparation p
    JOIN dim_date d ON d.date_complete = p.date_livraison
    JOIN magasin  m ON UPPER(m.reference) = p.ref_magasin
   WHERE p.fichier_id = v_id AND p.statut = 'VALIDE'
   ORDER BY p.index_bon;

  INSERT INTO livraison (livraison_entete_id, produit_id, fournisseur_id,
                         quantite, index_ligne, fichier_id)
  SELECT e.livraison_entete_id, pr.produit_id, pr.fournisseur_id,
         p.quantite, p.index_ligne, v_id
    FROM preparation p
    JOIN livraison_entete e ON e.fichier_id = v_id AND e.index_bon = p.index_bon
    JOIN produit pr         ON UPPER(pr.reference) = p.ref_produit
   WHERE p.fichier_id = v_id AND p.statut = 'VALIDE';

  UPDATE preparation SET statut = 'CHARGE'
   WHERE fichier_id = v_id AND statut = 'VALIDE';

  INSERT INTO rejet (fichier_id, preparation_id, index_bon, index_ligne,
                     numero_bon, motif, donnees_brutes)
  SELECT fichier_id, preparation_id, index_bon, index_ligne,
         numero_bon_brut, motif_rejet, donnees_brutes
    FROM preparation
   WHERE fichier_id = v_id AND statut = 'REJETE';

  UPDATE fichier f
     SET lignes_recues   = s.recues,
         lignes_chargees = s.chargees,
         lignes_rejetees = s.rejetees,
         statut = CASE WHEN s.rejetees = 0 THEN 'TRAITE'
                       WHEN s.chargees = 0 THEN 'REJETE'
                       ELSE 'TRAITE_AVEC_REJETS' END,
         termine_le = now()
    FROM (SELECT count(*)                                  AS recues,
                 count(*) FILTER (WHERE statut = 'CHARGE') AS chargees,
                 count(*) FILTER (WHERE statut = 'REJETE') AS rejetees
            FROM preparation WHERE fichier_id = v_id) s
   WHERE f.fichier_id = v_id
  RETURNING f.statut INTO v_statut;

  RETURN v_statut;
END $$;

CREATE OR REPLACE FUNCTION journaliser_fichier_rejete(
  p_nom TEXT, p_source TEXT, p_hash TEXT, p_message TEXT
) RETURNS TEXT
LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO fichier (nom_fichier, emplacement_source, hash_sha256,
                       statut, message_erreur, termine_le)
  VALUES (p_nom, p_source, p_hash, 'REJETE', p_message, now())
  ON CONFLICT DO NOTHING;
  RETURN 'REJETE';
END $$;
