-- Vues d'exploitation de l'entrepôt.
-- Une vue normale est recalculée automatiquement lorsqu'elle est interrogée.

CREATE OR REPLACE VIEW v_livraisons AS
SELECT
    le.livraison_entete_id,
    d.annee,
    d.mois,
    loc.region,
    loc.ville,
    m.magasin_id,
    m.nom AS magasin,
    c.nom AS categorie,
    f.fournisseur_id,
    f.nom AS fournisseur,
    l.quantite
FROM livraison l
JOIN livraison_entete le USING (livraison_entete_id)
JOIN dim_date d USING (date_id)
JOIN magasin m USING (magasin_id)
JOIN localisation loc USING (localisation_id)
JOIN produit p USING (produit_id)
JOIN categorie c USING (categorie_id)
JOIN fournisseur f
    ON f.fournisseur_id = l.fournisseur_id;

-- Agrégation utilisée pour les analyses de performance (Q12).
-- La vue est rafraîchie par NiFi après chaque chargement valide.
CREATE MATERIALIZED VIEW IF NOT EXISTS mv_quantite_ville_categorie_mois AS
SELECT
    d.annee,
    d.mois,
    loc.region,
    loc.ville,
    c.nom AS categorie,
    SUM(l.quantite) AS quantite_livree
FROM livraison l
JOIN livraison_entete le USING (livraison_entete_id)
JOIN dim_date d USING (date_id)
JOIN magasin m USING (magasin_id)
JOIN localisation loc USING (localisation_id)
JOIN produit p USING (produit_id)
JOIN categorie c USING (categorie_id)
GROUP BY d.annee, d.mois, loc.region, loc.ville, c.nom;

CREATE INDEX IF NOT EXISTS ix_mv_quantite_ville_categorie_mois
    ON mv_quantite_ville_categorie_mois (annee, mois, region, ville, categorie);
