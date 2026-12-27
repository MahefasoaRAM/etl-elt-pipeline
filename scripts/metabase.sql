-- Requêtes à créer comme questions SQL natives dans Metabase.
-- La création du rôle PostgreSQL est réalisée séparément par metabase_init.sql.
-- Ces requêtes ne sont pas exécutées automatiquement par initialiser_projet.sh.

-- Une "question" Metabase (requête SQL native) par indicateur

-- 1. Quantité livrée par jour de livraison, par mois
SELECT make_date(d.annee, d.mois, 1) AS mois,
       ROUND(SUM(l.quantite)::numeric / COUNT(DISTINCT d.date_id), 1) AS quantite_par_jour
FROM livraison l
JOIN livraison_entete le USING (livraison_entete_id)
JOIN dim_date d USING (date_id)
GROUP BY d.annee, d.mois
ORDER BY mois;

-- 2. Quantité moyenne par livraison, par ville
SELECT region,
       ville,
       ROUND(SUM(quantite)::numeric / COUNT(DISTINCT livraison_entete_id), 1) AS quantite_moyenne
FROM v_livraisons
GROUP BY region, ville
ORDER BY quantite_moyenne DESC;

-- 3. Répartition des catégories par région (barres empilées à 100 %)
SELECT region,
       categorie,
       SUM(quantite) AS quantite,
       ROUND(100.0 * SUM(quantite)
             / SUM(SUM(quantite)) OVER (PARTITION BY region), 2) AS part_pct
FROM v_livraisons
GROUP BY region, categorie
ORDER BY region, part_pct DESC;

-- 4. Taux de lignes rejetées par mois de réception (qualité des données)
SELECT date_trunc('month', recu_le)::date AS mois,
       ROUND(100.0 * SUM(lignes_rejetees) / NULLIF(SUM(lignes_recues), 0), 2) AS taux_rejet_pct
FROM fichier
GROUP BY 1
ORDER BY 1;
